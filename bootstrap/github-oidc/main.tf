data "aws_caller_identity" "current" {}

locals {
  account_id      = data.aws_caller_identity.current.account_id
  github_oidc_url = "token.actions.githubusercontent.com"
  repo_name       = split("/", var.github_repository)[1]
  bucket_name     = "${local.repo_name}-evidence-${local.account_id}"

  # Every resource the build creates carries this tag (packer/golden.pkr.hcl).
  # Destructive actions are limited to resources that have it.
  managed_tag = "golden-image-factory"
}

# The account's GitHub OIDC provider already exists (created by the
# terraform-aws-platform bootstrap). AWS allows one per URL, so reuse it.
data "aws_iam_openid_connect_provider" "github" {
  url = "https://${local.github_oidc_url}"
}

# ---------------------------------------------------------------------------
# Build role: assumed by the image build workflow through GitHub OIDC.
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "build_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_url}:aud"
      values   = ["sts.amazonaws.com"]
    }

    # Only jobs in the build environment of this one repository.
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_url}:sub"
      values   = ["${var.github_oidc_subject_prefix}:environment:${var.build_environment}"]
    }
  }
}

resource "aws_iam_role" "build" {
  name                 = "${local.repo_name}-github-build"
  description          = "Assumed by the image build workflow of ${var.github_repository} to build AMIs with Packer."
  assume_role_policy   = data.aws_iam_policy_document.build_trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "build" {
  # Read-only lookups: base image, default VPC and subnets, build progress.
  statement {
    sid       = "Describe"
    actions   = ["ec2:Describe*"]
    resources = ["*"]
  }

  # What Packer needs to start a temporary server, its key pair and security
  # group, and to turn the server's disk into an image.
  statement {
    sid = "BuildImage"
    actions = [
      "ec2:RunInstances",
      "ec2:CreateTags",
      "ec2:CreateKeyPair",
      "ec2:ImportKeyPair",
      "ec2:DeleteKeyPair",
      "ec2:CreateSecurityGroup",
      "ec2:DeleteSecurityGroup",
      "ec2:AuthorizeSecurityGroupIngress",
      "ec2:CreateImage",
      "ec2:RegisterImage",
      "ec2:CreateSnapshot",
      "ec2:ModifyImageAttribute",
      "ec2:ModifySnapshotAttribute",
      "ec2:ModifyInstanceAttribute",
      "ec2:EnableImageDeprecation",
      "ec2:GetPasswordData",
    ]
    resources = ["*"]
  }

  # Stopping and deleting is limited to things the pipeline made.
  statement {
    sid = "RemoveOwnResources"
    actions = [
      "ec2:StopInstances",
      "ec2:TerminateInstances",
      "ec2:DeregisterImage",
      "ec2:DeleteSnapshot",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "ec2:ResourceTag/ManagedBy"
      values   = [local.managed_tag]
    }
  }

  # The root disk is encrypted with the account's default EBS key. Only
  # through EC2, never directly.
  statement {
    sid = "EncryptVolumes"
    actions = [
      "kms:CreateGrant",
      "kms:Decrypt",
      "kms:DescribeKey",
      "kms:Encrypt",
      "kms:GenerateDataKey*",
      "kms:ReEncrypt*",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["ec2.${var.region}.amazonaws.com"]
    }
  }

  # Upload evidence. No read, list or delete: the pipeline can add evidence
  # but never change history.
  statement {
    sid       = "WriteEvidence"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.evidence.arn}/*"]
  }
}

resource "aws_iam_role_policy" "build" {
  name   = "build-images"
  role   = aws_iam_role.build.id
  policy = data.aws_iam_policy_document.build.json
}

# ---------------------------------------------------------------------------
# Evidence bucket: SBOMs, scan reports, build records and signatures.
# ---------------------------------------------------------------------------

resource "aws_s3_bucket" "evidence" {
  bucket = local.bucket_name
}

resource "aws_s3_bucket_ownership_controls" "evidence" {
  bucket = aws_s3_bucket.evidence.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "evidence" {
  bucket = aws_s3_bucket.evidence.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "evidence" {
  bucket = aws_s3_bucket.evidence.id

  versioning_configuration {
    status = "Enabled"
  }
}

# Evidence is not secret (SBOMs and scan reports are meant to be shared), so
# the free S3-managed key is enough. A customer managed KMS key would add
# US$1 a month for no real gain here.
#trivy:ignore:AVD-AWS-0132
resource "aws_s3_bucket_server_side_encryption_configuration" "evidence" {
  bucket = aws_s3_bucket.evidence.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "evidence" {
  bucket = aws_s3_bucket.evidence.id

  rule {
    id     = "expire-evidence"
    status = "Enabled"

    filter {}

    expiration {
      days = var.evidence_retention_days
    }

    noncurrent_version_expiration {
      noncurrent_days = 30
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

data "aws_iam_policy_document" "evidence" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.evidence.arn, "${aws_s3_bucket.evidence.arn}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "evidence" {
  bucket = aws_s3_bucket.evidence.id
  policy = data.aws_iam_policy_document.evidence.json

  depends_on = [aws_s3_bucket_public_access_block.evidence]
}
