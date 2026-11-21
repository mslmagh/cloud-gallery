data "github_user" "owner" {
  username = var.github_owner
}

data "github_repository" "this" {
  name = var.github_repo
}

# Identifiers the workflows need. None of them is a secret: access is granted
# by the OIDC trust, not by knowing these values.
locals {
  github_variables = merge(
    {
      AWS_REGION             = var.aws_region
      AWS_ROLE_ARN           = aws_iam_role.github.arn
      TFSTATE_BUCKET         = aws_s3_bucket.tfstate.bucket
      AZURE_CLIENT_ID        = azurerm_user_assigned_identity.github.client_id
      AZURE_TENANT_ID        = data.azurerm_client_config.current.tenant_id
      AZURE_SUBSCRIPTION_ID  = data.azurerm_client_config.current.subscription_id
      AZURE_LOCATION         = var.azure_location
      APP_RESOURCE_GROUP     = azurerm_resource_group.app.name
      TFSTATE_RESOURCE_GROUP = azurerm_resource_group.tfstate.name
      TFSTATE_STORAGE        = azurerm_storage_account.tfstate.name
    },
    var.ga_measurement_id == "" ? {} : { GA_MEASUREMENT_ID = var.ga_measurement_id },
  )
}

resource "github_actions_variable" "this" {
  for_each = local.github_variables

  repository    = var.github_repo
  variable_name = each.key
  value         = each.value
}
