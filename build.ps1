# Run in Windows PowerShell 5.1. No permanent module or repository changes.
[CmdletBinding()]
param([Version]$Version = '2.0.0', [string]$ModulePath)

$ErrorActionPreference = 'Stop'
if (-not $ModulePath) {
    $cache = Join-Path $env:TEMP ('gs-build-' + [Guid]::NewGuid())
    [void][IO.Directory]::CreateDirectory($cache)
    $archive = Join-Path $cache 'ps2exe.zip'
    $uri = 'https://www.powershellgallery.com/api/v2/package/ps2exe/1.0.18'
    Invoke-WebRequest -UseBasicParsing -Uri $uri -OutFile $archive
    $hash = '692124163D0E71262D76E2F2B2588E1661DF28A8F0CF3B1725E47A957AFCE39F'
    if ((Get-FileHash -LiteralPath $archive).Hash -ne $hash) { throw 'Unexpected PS2EXE package hash.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($archive, $cache)
    $ModulePath = Join-Path $cache 'ps2exe.psd1'
}
Import-Module -Name $ModulePath -RequiredVersion '1.0.18' -Force
$params = @{
    InputFile = Join-Path $PSScriptRoot 'Update-GamingServices.ps1'
    OutputFile = Join-Path $PSScriptRoot 'Update-GamingServices.exe'
    Title = 'Forza Horizon 6 - Gaming Services Updater'
    Description = 'Check and update Microsoft Gaming Services'
    Product = 'Update-GamingServices'
    Version = "$Version"
    NoConsole = $true
    STA = $true
    DPIAware = $true
    x64 = $true
}
Invoke-PS2EXE @params
if (-not (Test-Path -LiteralPath $params.OutputFile)) { throw 'Build did not produce an executable.' }
