<#
Applies infra/bootstrap from a developer machine. This is the only Terraform
that cannot run in the pipeline, because it creates what the pipeline needs:
the remote state stores, the OIDC identities and the budget alerts.

Prerequisites: `az login`, `aws login`, `gh auth login`, and
infra/bootstrap/terraform.tfvars (copy terraform.tfvars.example).

  scripts/bootstrap.ps1 -PlanOnly   # show what would be created
  scripts/bootstrap.ps1             # create it (Terraform asks for confirmation)
  scripts/bootstrap.ps1 -AutoApprove  # create it without the prompt
#>
param([switch]$PlanOnly, [switch]$AutoApprove)

$ErrorActionPreference = 'Stop'
$stack = Join-Path (Split-Path $PSScriptRoot -Parent) 'infra\bootstrap'
$override = Join-Path $stack 'backend_override.tf'
$backendCache = Join-Path $stack '.terraform\terraform.tfstate'

function Invoke-Terraform {
    # Windows PowerShell turns a native command's stderr into terminating
    # errors under 'Stop' when output is redirected, which would abort
    # Terraform mid-apply and hide its error message.
    $ErrorActionPreference = 'Continue'
    & terraform "-chdir=$stack" @args
    if ($LASTEXITCODE -ne 0) { throw "terraform $($args[0]) failed" }
}

if (-not (Test-Path (Join-Path $stack 'terraform.tfvars'))) {
    throw 'Create infra/bootstrap/terraform.tfvars first (see terraform.tfvars.example).'
}

# Short-lived keys from the `aws login` session; exported because not every
# tool can read that session cache directly.
$credentials = aws configure export-credentials --format powershell
if ($LASTEXITCODE -ne 0) { throw 'No AWS session. Run: aws login' }
$credentials | Out-String | Invoke-Expression

$env:GITHUB_TOKEN = gh auth token
if ($LASTEXITCODE -ne 0) { throw 'No GitHub session. Run: gh auth login' }

$migrated = (Test-Path $backendCache) -and ((Get-Content $backendCache -Raw) -match '"type":\s*"s3"')

if ($migrated) {
    Invoke-Terraform init -input=false
}
else {
    # First run: the state bucket does not exist yet, so start on local state.
    Set-Content -Path $override -Encoding ascii -Value "terraform {`n  backend `"local`" {}`n}"
    Invoke-Terraform init -input=false -reconfigure
}

if ($PlanOnly) {
    Invoke-Terraform plan
    return
}

if ($AutoApprove) { Invoke-Terraform apply -auto-approve } else { Invoke-Terraform apply }

if (-not $migrated) {
    $bucket = & terraform "-chdir=$stack" output -raw tfstate_bucket
    $region = & terraform "-chdir=$stack" output -raw aws_region
    Remove-Item $override
    Invoke-Terraform init -input=false -migrate-state -force-copy "-backend-config=bucket=$bucket" "-backend-config=region=$region"
    Remove-Item (Join-Path $stack 'terraform.tfstate*')
    Write-Host "State moved to s3://$bucket/bootstrap.tfstate"
}
