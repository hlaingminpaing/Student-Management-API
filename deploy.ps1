# Build + deploy the SAM stack, then publish the frontend to S3.
# Usage: .\deploy.ps1            (dev, uses [default] in samconfig.toml)
#        .\deploy.ps1 -Env prod
param(
    [string]$Env = "default",
    [string]$Stack = "",
    [string]$Region = "ap-southeast-1"
)
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

if (-not $Stack) {
    $Stack = if ($Env -eq "default") { "student-management-dev" } else { "student-management-$Env" }
}

sam build
if ($LASTEXITCODE -ne 0) { throw "sam build failed" }
sam deploy --config-env $Env
if ($LASTEXITCODE -ne 0) { throw "sam deploy failed" }

function Get-Output($key) {
    aws cloudformation describe-stacks --stack-name $Stack --region $Region `
        --query "Stacks[0].Outputs[?OutputKey=='$key'].OutputValue" --output text
}

$api    = Get-Output "StudentsEndpoint"
$bucket = Get-Output "FrontendBucketName"
$url    = Get-Output "FrontendUrl"

"window.APP_CONFIG = { apiEndpoint: `"$api`" };" | Set-Content -Encoding utf8 frontend\config.js
aws s3 sync frontend/ "s3://$bucket/" --delete --region $Region
if ($LASTEXITCODE -ne 0) { throw "s3 sync failed" }

Write-Host ""
Write-Host "API endpoint : $api"
Write-Host "Frontend URL : $url"
