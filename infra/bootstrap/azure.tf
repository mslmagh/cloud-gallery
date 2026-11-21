data "azurerm_client_config" "current" {}
data "azurerm_subscription" "current" {}

# ---------------------------------------------------------------- budget ----

resource "azurerm_consumption_budget_subscription" "monthly" {
  count = var.enable_azure_budget ? 1 : 0

  name            = "${local.project}-monthly"
  subscription_id = data.azurerm_subscription.current.id
  amount          = var.budget_usd
  time_grain      = "Monthly"

  time_period {
    start_date = formatdate("YYYY-MM-01'T'00:00:00Z", timestamp())
  }

  notification {
    enabled        = true
    threshold      = 50
    operator       = "GreaterThan"
    threshold_type = "Actual"
    contact_emails = [var.alert_email]
  }

  notification {
    enabled        = true
    threshold      = 100
    operator       = "GreaterThan"
    threshold_type = "Forecasted"
    contact_emails = [var.alert_email]
  }

  # The start date is only meaningful at creation; without this every later
  # run in a new month would try to move it.
  lifecycle {
    ignore_changes = [time_period]
  }
}

# ---------------------------------------------------------- remote state ----

resource "azurerm_resource_group" "tfstate" {
  name     = "rg-${local.project}-tfstate"
  location = var.azure_location
  tags     = local.tags
}

resource "azurerm_storage_account" "tfstate" {
  name                            = "cgtfstate${random_string.suffix.result}"
  resource_group_name             = azurerm_resource_group.tfstate.name
  location                        = azurerm_resource_group.tfstate.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  tags                            = local.tags

  blob_properties {
    versioning_enabled = true
  }
}

resource "azurerm_storage_container" "tfstate" {
  name               = "tfstate"
  storage_account_id = azurerm_storage_account.tfstate.id
}

# The application resource group lives here (not in infra/azure) so that the
# pipeline identity can be scoped to it before the pipeline ever runs.
resource "azurerm_resource_group" "app" {
  name     = "rg-${local.project}"
  location = var.azure_location
  tags     = local.tags
}

# ---------------------------------------------- GitHub Actions via OIDC ----

resource "azurerm_user_assigned_identity" "github" {
  name                = "id-${local.project}-github"
  resource_group_name = azurerm_resource_group.tfstate.name
  location            = azurerm_resource_group.tfstate.location
  tags                = local.tags
}

resource "azurerm_federated_identity_credential" "github" {
  for_each = local.github_subjects

  name      = "github-${each.key}"
  parent_id = azurerm_user_assigned_identity.github.id
  issuer    = "https://token.actions.githubusercontent.com"
  audience  = ["api://AzureADTokenExchange"]
  subject   = each.value
}

# Owner (not Contributor) because infra/azure assigns the API's managed
# identity a role on the Key Vault; the scope is this one resource group only.
resource "azurerm_role_assignment" "github_app_owner" {
  scope                = azurerm_resource_group.app.id
  role_definition_name = "Owner"
  principal_id         = azurerm_user_assigned_identity.github.principal_id
}

resource "azurerm_role_assignment" "github_app_secrets" {
  scope                = azurerm_resource_group.app.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = azurerm_user_assigned_identity.github.principal_id
}

resource "azurerm_role_assignment" "github_tfstate" {
  scope                = azurerm_storage_account.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.github.principal_id
}

# Same data-plane roles for the person running Terraform locally.
resource "azurerm_role_assignment" "user_tfstate" {
  scope                = azurerm_storage_account.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = data.azurerm_client_config.current.object_id
}

resource "azurerm_role_assignment" "user_app_secrets" {
  scope                = azurerm_resource_group.app.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = data.azurerm_client_config.current.object_id
}

# infra/azure creates the Entra ID app registration; this Graph permission
# lets the pipeline manage only the applications it owns.
data "azuread_application_published_app_ids" "well_known" {}

data "azuread_service_principal" "msgraph" {
  client_id = data.azuread_application_published_app_ids.well_known.result["MicrosoftGraph"]
}

resource "azuread_app_role_assignment" "github_graph" {
  app_role_id         = data.azuread_service_principal.msgraph.app_role_ids["Application.ReadWrite.OwnedBy"]
  principal_object_id = azurerm_user_assigned_identity.github.principal_id
  resource_object_id  = data.azuread_service_principal.msgraph.object_id
}
