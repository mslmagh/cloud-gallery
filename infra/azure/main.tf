terraform {
  required_version = ">= 1.10"

  # resource group and storage account come from -backend-config
  backend "azurerm" {
    container_name   = "tfstate"
    key              = "azure.tfstate"
    use_azuread_auth = true
  }

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.12"
    }
  }
}

provider "azurerm" {
  features {
    key_vault {
      # Purging needs a subscription-level permission the pipeline identity
      # does not have; the vault name is random, so a leftover soft-deleted
      # vault never blocks a re-create.
      purge_soft_delete_on_destroy = false
    }
  }

  # The pipeline identity is scoped to one resource group and cannot register
  # resource providers; infra/bootstrap registers them once.
  resource_provider_registrations = "none"
}

provider "azuread" {}

variable "resource_group_name" {
  description = "Application resource group created by infra/bootstrap."
  type        = string
  default     = "rg-cloudgallery"
}

variable "location" {
  description = "Azure region for the API and the Key Vault."
  type        = string
  default     = "swedencentral"
}

variable "static_web_app_location" {
  description = "Static Web Apps is only offered in a few regions; content is served globally either way."
  type        = string
  # West Europe is blocked for the student subscription; this is the
  # management region only, pages are served from the global edge.
  default = "eastus2"
}

variable "aws_state_bucket" {
  description = "S3 bucket that holds the state of infra/aws."
  type        = string
}

variable "aws_region" {
  description = "Region of the AWS stack and of its state bucket."
  type        = string
  default     = "eu-north-1"
}

locals {
  project = "cloudgallery"

  tags = {
    project = local.project
    stack   = "azure"
  }
}

data "azurerm_resource_group" "app" {
  name = var.resource_group_name
}

data "azurerm_client_config" "current" {}
data "azuread_client_config" "current" {}

# The cross-cloud link at infrastructure level: names and the API credential
# produced by the AWS stack.
data "terraform_remote_state" "aws" {
  backend = "s3"

  config = {
    bucket = var.aws_state_bucket
    key    = "aws.tfstate"
    region = var.aws_region
  }
}

resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}

# -------------------------------------------------------------- front end ----

resource "azurerm_static_web_app" "web" {
  name                = "swa-${local.project}-${random_string.suffix.result}"
  resource_group_name = data.azurerm_resource_group.app.name
  location            = var.static_web_app_location
  sku_tier            = "Free"
  sku_size            = "Free"
  tags                = local.tags

  # Written by the deploy action on every upload, not managed here.
  lifecycle {
    ignore_changes = [repository_url, repository_branch]
  }
}

# --------------------------------------------------------- authentication ----

resource "random_uuid" "scope_id" {}

resource "azuread_application" "app" {
  display_name     = "Cloud Gallery"
  sign_in_audience = "AzureADMyOrg"
  owners           = [data.azuread_client_config.current.object_id]

  api {
    requested_access_token_version = 2

    oauth2_permission_scope {
      id                         = random_uuid.scope_id.result
      value                      = "access_as_user"
      type                       = "User"
      enabled                    = true
      admin_consent_display_name = "Access Cloud Gallery"
      admin_consent_description  = "Allows the web app to call the Cloud Gallery API as the signed-in user."
      user_consent_display_name  = "Access your gallery"
      user_consent_description   = "Allows the web app to read and change your gallery."
    }
  }

  single_page_application {
    redirect_uris = [
      "https://${azurerm_static_web_app.web.default_host_name}/",
      "http://localhost:5173/",
    ]
  }

  # identifier_uris: managed by azuread_application_identifier_uri below (it
  # needs the client ID, which only exists after creation).
  # owners: set once by whoever creates the app (the pipeline). A local run
  # must not replace them, or the pipeline loses its Graph permission
  # (Application.ReadWrite.OwnedBy) over this app.
  lifecycle {
    ignore_changes = [identifier_uris, owners]
  }
}

resource "azuread_application_identifier_uri" "app" {
  application_id = azuread_application.app.id
  identifier_uri = "api://${azuread_application.app.client_id}"
}

resource "azuread_service_principal" "app" {
  client_id = azuread_application.app.client_id
  owners    = [data.azuread_client_config.current.object_id]

  lifecycle {
    ignore_changes = [owners]
  }
}

# ---------------------------------------------------------------- secrets ----

resource "azurerm_key_vault" "main" {
  name                       = "kv-${local.project}-${random_string.suffix.result}"
  resource_group_name        = data.azurerm_resource_group.app.name
  location                   = var.location
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  soft_delete_retention_days = 7
  purge_protection_enabled   = false
  tags                       = local.tags
}

resource "azurerm_key_vault_secret" "aws_access_key_id" {
  name         = "aws-access-key-id"
  value        = data.terraform_remote_state.aws.outputs.api_access_key_id
  key_vault_id = azurerm_key_vault.main.id
}

resource "azurerm_key_vault_secret" "aws_secret_access_key" {
  name         = "aws-secret-access-key"
  value        = data.terraform_remote_state.aws.outputs.api_secret_access_key
  key_vault_id = azurerm_key_vault.main.id
}

# ---------------------------------------------------------------- backend ----

resource "azurerm_service_plan" "api" {
  name                = "asp-${local.project}"
  resource_group_name = data.azurerm_resource_group.app.name
  location            = var.location
  os_type             = "Linux"
  sku_name            = "F1"
  tags                = local.tags
}

resource "azurerm_linux_web_app" "api" {
  name                = "app-${local.project}-api-${random_string.suffix.result}"
  resource_group_name = data.azurerm_resource_group.app.name
  location            = var.location
  service_plan_id     = azurerm_service_plan.api.id
  https_only          = true
  tags                = local.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.api.id]
  }

  key_vault_reference_identity_id = azurerm_user_assigned_identity.api.id

  # The Key Vault references are resolved when the app starts and a failure
  # is cached, so the app must not exist before its vault access is live.
  depends_on = [time_sleep.api_vault_access]

  site_config {
    # The free plan does not support always-on.
    always_on           = false
    minimum_tls_version = "1.2"
    ftps_state          = "Disabled"

    application_stack {
      dotnet_version = "10.0"
    }
  }

  app_settings = {
    "AzureAd__TenantId" = data.azurerm_client_config.current.tenant_id
    "AzureAd__ClientId" = azuread_application.app.client_id
    "Aws__Region"       = data.terraform_remote_state.aws.outputs.aws_region
    "Aws__BucketName"   = data.terraform_remote_state.aws.outputs.media_bucket
    "Aws__TableName"    = data.terraform_remote_state.aws.outputs.photos_table
    "AllowedOrigins"    = "https://${azurerm_static_web_app.web.default_host_name}"

    # Key Vault references: the setting holds a pointer, App Service resolves
    # it with the app's managed identity. The AWS SDK reads these two names.
    "AWS_ACCESS_KEY_ID"     = "@Microsoft.KeyVault(SecretUri=${azurerm_key_vault_secret.aws_access_key_id.versionless_id})"
    "AWS_SECRET_ACCESS_KEY" = "@Microsoft.KeyVault(SecretUri=${azurerm_key_vault_secret.aws_secret_access_key.versionless_id})"
  }
}

# A user-assigned identity (instead of the app's system identity) can be
# granted vault access before the app is created.
resource "azurerm_user_assigned_identity" "api" {
  name                = "id-${local.project}-api"
  resource_group_name = data.azurerm_resource_group.app.name
  location            = var.location
  tags                = local.tags
}

resource "azurerm_role_assignment" "api_reads_secrets" {
  scope                = azurerm_key_vault.main.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.api.principal_id
}

# Azure RBAC assignments take a while to propagate.
resource "time_sleep" "api_vault_access" {
  create_duration = "120s"
  depends_on      = [azurerm_role_assignment.api_reads_secrets]
}

# ---------------------------------------------------------------- outputs ----

output "resource_group" {
  value = data.azurerm_resource_group.app.name
}

output "static_web_app_name" {
  value = azurerm_static_web_app.web.name
}

output "web_url" {
  value = "https://${azurerm_static_web_app.web.default_host_name}"
}

output "api_app_name" {
  value = azurerm_linux_web_app.api.name
}

output "api_url" {
  value = "https://${azurerm_linux_web_app.api.default_hostname}"
}

output "tenant_id" {
  value = data.azurerm_client_config.current.tenant_id
}

output "client_id" {
  value = azuread_application.app.client_id
}

output "key_vault_name" {
  value = azurerm_key_vault.main.name
}
