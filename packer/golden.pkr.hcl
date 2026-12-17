locals {
  version    = var.image_version != "" ? var.image_version : formatdate("YYYY.MM.DD-hhmm", timestamp())
  image_name = "golden-${var.app}-${local.version}"
  repo_root  = "${path.root}/.."
  output_dir = "${local.repo_root}/output/${var.app}/${local.version}"

  evidence_uri = var.evidence_bucket != "" ? "s3://${var.evidence_bucket}/${var.app}/${local.version}" : "local-build"

  tags = {
    App       = var.app
    Version   = local.version
    GitCommit = var.git_commit
    BuildUrl  = var.build_url
    Sbom      = "${local.evidence_uri}/sbom.cdx.json"
    ManagedBy = "golden-image-factory"
  }
}

# ---------------------------------------------------------------------------
# Source: a temporary server started from the latest official Ubuntu 24.04
# image. Packer creates a temporary key pair and a security group that only
# lets the build machine's own IP connect over SSH, and deletes both after.
# ---------------------------------------------------------------------------

source "amazon-ebs" "ubuntu" {
  region        = var.region
  instance_type = var.instance_type

  source_ami_filter {
    filters = {
      name                = "ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    owners      = ["099720109477"] # Canonical
    most_recent = true
  }

  ssh_username                              = "ubuntu"
  associate_public_ip_address               = true
  temporary_security_group_source_public_ip = true

  # IMDSv2 only, both while building and on every server started from the
  # image.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }
  imds_support = "v2.0"

  # An encrypted root disk gives an encrypted image (default EBS key, free).
  launch_block_device_mappings {
    device_name           = "/dev/sda1"
    volume_size           = var.volume_size_gb
    volume_type           = "gp3"
    encrypted             = true
    delete_on_termination = true
  }

  ami_name        = local.image_name
  ami_description = "Hardened Ubuntu 24.04 with ${var.app}, built by golden-image-factory (${var.git_commit})"
  deprecate_at    = timeadd(timestamp(), "${var.deprecate_after_days * 24}h")

  run_tags        = merge(local.tags, { Name = "packer-build-${local.image_name}" })
  run_volume_tags = local.tags
  snapshot_tags   = merge(local.tags, { Name = local.image_name })
  tags = merge(local.tags, {
    Name          = local.image_name
    SourceAMI     = "{{ .SourceAMI }}"
    SourceAMIName = "{{ .SourceAMIName }}"
  })
}

build {
  name    = "golden"
  sources = ["source.amazon-ebs.ubuntu"]

  # 1. Prepare: local folder for the evidence, and wait for cloud-init to
  #    finish on the server so apt is not locked.
  provisioner "shell-local" {
    inline = ["mkdir -p '${local.output_dir}'"]
  }

  provisioner "shell" {
    inline_shebang = "/bin/bash -e"
    inline = [
      "sudo cloud-init status --wait > /dev/null || [ $? -eq 2 ]", # 2 = finished with warnings
      "mkdir -p /tmp/goss",
    ]
  }

  # 2. Configure: the common hardening role plus the app's role.
  provisioner "ansible" {
    playbook_file = "${local.repo_root}/ansible/${var.app}.yml"
    user          = "ubuntu"
    use_proxy     = false

    ansible_env_vars = [
      "ANSIBLE_CONFIG=${local.repo_root}/ansible/ansible.cfg",
      "ANSIBLE_HOST_KEY_CHECKING=False",
    ]
    extra_arguments = [
      "--extra-vars",
      "common_image_app=${var.app} common_image_version=${local.version} common_image_git_commit=${var.git_commit} common_image_build_url=${var.build_url}",
    ]
  }

  # 3. Test: goss checks the server really is what we wanted.
  provisioner "file" {
    sources = [
      "${local.repo_root}/tests/goss/common.yaml",
      "${local.repo_root}/tests/goss/${var.app}.yaml",
    ]
    destination = "/tmp/goss/"
  }

  provisioner "shell" {
    script           = "${local.repo_root}/scripts/run-goss.sh"
    environment_vars = ["APP=${var.app}", "GOSS_VERSION=${var.goss_version}", "GOSS_SHA256=${var.goss_sha256}"]
    execute_command  = "chmod +x '{{ .Path }}'; {{ .Vars }} sudo -E '{{ .Path }}'"
  }

  # 4. SBOM: list every package on the finished server, then copy the list
  #    back to the build machine.
  provisioner "shell" {
    script           = "${local.repo_root}/scripts/generate-sbom.sh"
    environment_vars = ["TRIVY_VERSION=${var.trivy_version}", "TRIVY_SHA256=${var.trivy_sha256}"]
    execute_command  = "chmod +x '{{ .Path }}'; {{ .Vars }} sudo -E '{{ .Path }}'"
  }

  provisioner "file" {
    direction   = "download"
    source      = "/tmp/evidence/sbom.cdx.json"
    destination = "${local.output_dir}/sbom.cdx.json"
  }

  # 5. Gate: scan the SBOM on the build machine. A blocking vulnerability
  #    fails the build here, before any image exists.
  provisioner "shell-local" {
    command = "'${local.repo_root}/scripts/scan-sbom.sh' '${local.output_dir}'"
  }

  # 6. Clean: remove what must be unique per server (SSH host keys, machine
  #    ID) or must not ship (logs, history, build keys, tools). Always last.
  provisioner "shell" {
    script          = "${local.repo_root}/scripts/cleanup.sh"
    execute_command = "chmod +x '{{ .Path }}'; sudo -E '{{ .Path }}'"
  }

  post-processor "manifest" {
    output     = "${local.output_dir}/packer-manifest.json"
    strip_path = true
    custom_data = {
      app        = var.app
      version    = local.version
      git_commit = var.git_commit
      build_url  = var.build_url
      evidence   = local.evidence_uri
    }
  }
}
