<#
Runs Terraform for one application stack from a developer machine, with the
same backend and variables the pipeline uses. Normal changes go through a pull
request; this is for inspecting state or for a local `destroy`.

  scripts/tf.ps1 aws plan
  scripts/tf.ps1 azure output
#>
param(
    [Parameter(Mandatory)][ValidateSet('aws', 'azure')][string]$Stack,
    [Parameter(ValueFromRemainingArguments)][string[]]$TerraformArgs
)

# 'Continue' on purpose: Windows PowerShell turns harmless stderr output of
# native tools (pip notices, Terraform warnings) into terminating errors under
# 'Stop'. Every native call checks $LASTEXITCODE instead.
$ErrorActionPreference = 'Continue'
$root = Split-Path $PSScriptRoot -Parent
$bootstrap = terraform "-chdir=$root\infra\bootstrap" output -json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'Run scripts/bootstrap.ps1 first.' }

$credentials = aws configure export-credentials --format powershell
if ($LASTEXITCODE -ne 0) { throw 'No AWS session. Run: aws login' }
$credentials | Out-String | Invoke-Expression

$env:TF_VAR_aws_region = $bootstrap.aws_region.value
$env:TF_VAR_aws_state_bucket = $bootstrap.tfstate_bucket.value
$env:TF_VAR_location = $bootstrap.azure_location.value
$env:TF_VAR_resource_group_name = $bootstrap.app_resource_group.value
$env:ARM_SUBSCRIPTION_ID = az account show --query id --output tsv

if ($Stack -eq 'aws') {
    python "$root\scripts\build_thumbnailer.py"
    if ($LASTEXITCODE -ne 0) { throw 'Packaging the thumbnail function failed' }
    $backend = "-backend-config=bucket=$($bootstrap.tfstate_bucket.value)", "-backend-config=region=$($bootstrap.aws_region.value)"
}
else {
    $backend = "-backend-config=resource_group_name=$($bootstrap.tfstate_resource_group.value)", "-backend-config=storage_account_name=$($bootstrap.tfstate_storage.value)"
}

terraform "-chdir=$root\infra\$Stack" init -input=false @backend
if ($LASTEXITCODE -ne 0) { throw 'terraform init failed' }
terraform "-chdir=$root\infra\$Stack" @TerraformArgs
