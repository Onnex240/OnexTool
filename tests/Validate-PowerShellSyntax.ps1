#requires -Version 5.1

$scriptPath = Join-Path $PSScriptRoot '..\win.ps1'
$source = Get-Content -LiteralPath $scriptPath -Raw -Encoding UTF8
$tokens = $null
$errors = $null
[System.Management.Automation.Language.Parser]::ParseInput(
    $source,
    [ref]$tokens,
    [ref]$errors
) | Out-Null

if ($errors.Count -gt 0) {
    $errors | ForEach-Object {
        Write-Error ('Line {0}, column {1}: {2}' -f $_.Extent.StartLineNumber,$_.Extent.StartColumnNumber,$_.Message)
    }
    exit 1
}

Write-Output 'PowerShell syntax validation passed.'
