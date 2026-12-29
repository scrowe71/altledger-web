# Sends the made-up sample characters to the site running on this PC (npx wrangler dev).
# Run it from the website folder in a second PowerShell window while wrangler dev is running.
param([string]$Url = 'http://localhost:8787', [string]$Token = 'dev-token')
$body = [System.IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'sample-data.json'))
Invoke-RestMethod -Method Post -Uri "$Url/api/upload" -Headers @{ Authorization = "Bearer $Token" } `
  -ContentType 'application/json; charset=utf-8' -Body $body
