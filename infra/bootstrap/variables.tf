variable "aws_region" {
  description = "AWS region for every AWS resource of the project."
  type        = string
  default     = "eu-north-1"
}

variable "azure_subscription_id" {
  description = "Azure subscription that hosts the project."
  type        = string
}

variable "azure_location" {
  description = "Azure region for every Azure resource of the project."
  type        = string
  # Azure for Students refuses new resources in West Europe ("location not
  # accepting new customers"); Sweden Central is allowed and sits next to the
  # AWS region (Stockholm), which keeps the API-to-AWS calls short.
  default = "swedencentral"
}

variable "github_owner" {
  description = "GitHub account that owns the repository."
  type        = string
}

variable "github_repo" {
  description = "Repository name (without the owner)."
  type        = string
  default     = "cloud-gallery"
}

variable "alert_email" {
  description = "Address that receives the budget alerts of both clouds."
  type        = string
}

variable "budget_usd" {
  description = "Monthly budget per cloud account, in USD."
  type        = number
  default     = 5
}

variable "enable_azure_budget" {
  description = "Set to false if the subscription type does not support Cost Management budgets."
  type        = bool
  default     = true
}

variable "ga_measurement_id" {
  description = "Google Analytics 4 measurement ID (G-XXXXXXXXXX). Empty disables analytics."
  type        = string
  default     = ""
}

locals {
  project     = "cloudgallery"
  github_repo = "${var.github_owner}/${var.github_repo}"

  # Only these two triggers may assume the cloud identities: a push to main
  # (deploy) and a pull request (plan).
  github_subjects = {
    main = "repo:${local.github_repo}:ref:refs/heads/main"
    pr   = "repo:${local.github_repo}:pull_request"
  }

  tags = {
    project = local.project
    stack   = "bootstrap"
  }
}

resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}
