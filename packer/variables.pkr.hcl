variable "app" {
  description = "Which image to build. Each app has a playbook in ansible/ and tests in tests/goss/."
  type        = string

  validation {
    condition     = contains(["nginx", "postgresql", "docker"], var.app)
    error_message = "The app must be one of: nginx, postgresql, docker."
  }
}

variable "region" {
  description = "AWS region to build in. The image is stored here."
  type        = string
  default     = "us-east-1"
}

variable "instance_type" {
  description = "Size of the temporary build server."
  type        = string
  default     = "t3.small"
}

variable "volume_size_gb" {
  description = "Root disk size of the image, in GB."
  type        = number
  default     = 8
}

variable "image_version" {
  description = "Version stamped on the image, such as 2026.12.17.4. Left empty, a timestamp is used (handy for local builds)."
  type        = string
  default     = ""
}

variable "git_commit" {
  description = "Commit the image was built from. CI passes the real SHA."
  type        = string
  default     = "local"
}

variable "build_url" {
  description = "Link to the CI run that built the image."
  type        = string
  default     = "local"
}

variable "evidence_bucket" {
  description = "S3 bucket where CI stores the SBOM and scan report. Empty for local builds, which keep them in output/ only."
  type        = string
  default     = ""
}

variable "deprecate_after_days" {
  description = "Mark the image deprecated this many days after it is built, so stale images stop being picked by default."
  type        = number
  default     = 90
}

# Tools installed inside the build server and removed before the snapshot.
# Pinned and checksum-verified: a changed download fails the build.

variable "goss_version" {
  description = "goss release used to test the image."
  type        = string
  default     = "v0.4.10"
}

variable "goss_sha256" {
  description = "SHA-256 of goss_<version>_linux_x86_64.tar.gz."
  type        = string
  default     = "26e365428946294bcec0c61d867bb3c8349f39feb3d0e6f59084e98632785cc7"
}

variable "trivy_version" {
  description = "Trivy release used to write the SBOM."
  type        = string
  default     = "v0.77.0"
}

variable "trivy_sha256" {
  description = "SHA-256 of trivy_<version>_Linux-64bit.tar.gz."
  type        = string
  default     = "c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6"
}
