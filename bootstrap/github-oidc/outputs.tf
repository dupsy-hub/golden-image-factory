output "build_role_arn" {
  description = "ARN of the build role. Store it as the AWS_BUILD_ROLE_ARN repository variable."
  value       = aws_iam_role.build.arn
}

output "evidence_bucket" {
  description = "Name of the evidence bucket. Store it as the EVIDENCE_BUCKET repository variable."
  value       = aws_s3_bucket.evidence.bucket
}
