output "aws_region" {
  value = var.aws_region
}

output "tfstate_bucket" {
  value = aws_s3_bucket.tfstate.bucket
}

output "aws_role_arn" {
  value = aws_iam_role.github.arn
}

output "tfstate_resource_group" {
  value = azurerm_resource_group.tfstate.name
}

output "tfstate_storage" {
  value = azurerm_storage_account.tfstate.name
}

output "app_resource_group" {
  value = azurerm_resource_group.app.name
}

output "azure_location" {
  value = var.azure_location
}

output "azure_client_id" {
  value = azurerm_user_assigned_identity.github.client_id
}
