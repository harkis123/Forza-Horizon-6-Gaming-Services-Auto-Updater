# Windows PowerShell 5.1. No Store, package changes, real sleeps, UAC or external processes.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'Update-GamingServices.ps1') -NoPause

function Assert-Equal($Actual, $Expected, $Name) {
    if ($Actual -ne $Expected) { throw "$Name expected [$Expected], got [$Actual]" }
    Write-Host "PASS  $Name"
}

# Guard the side effects at the Windows API boundary.
function Write-Status($Message) {}
function Test-Admin { return $script:admin }
function Get-AppxPackage {
    [CmdletBinding()]param($Name)
    if ($Name -eq 'Microsoft.DesktopAppInstaller') { return }
    if ($script:failRead) { throw 'Access denied' }
    if ($script:installed) { [pscustomobject]@{Version=$script:installed} }
}
function Find-Winget { if (-not $script:missingTool) { return 'fake-winget' } }
function Invoke-PackageUpdate($Program, $Action) {
    $script:actions += $Action
    if ($script:upgrade) { $script:installed = $script:upgrade }
    return $script:wingetCode
}
function Get-CimInstance {
    [CmdletBinding()]param($Namespace, $ClassName)
    return 'mock'
}
function Invoke-CimMethod {
    [CmdletBinding()]param($InputObject, $MethodName)
    $script:scans++
    if ($script:failScan) { throw 'Scan unavailable' }
    return [pscustomobject]@{ReturnValue=$script:scanCode}
}
function Start-Sleep($Milliseconds) {
    $script:sleeps++
    if ($script:sleeps -gt 1) { throw 'Unexpected extra polling' }
    $script:installed = '37.0.0.1'
}
function Start-Process {
    [CmdletBinding()]param($FilePath, $ArgumentList, $Verb, $WindowStyle, [switch]$PassThru)
    $script:starts++
    $script:childArgs = $ArgumentList -join ' '
    $script:childVerb = $Verb
    if ($script:cancel) { throw 'cancelled' }
    $child = [pscustomobject]@{ExitCode=$script:childCode}
    $child | Add-Member ScriptMethod WaitForExit { $script:waited = $true }
    $child | Add-Member ScriptMethod Dispose {}
    return $child
}
function Reset-Scenario {
    $script:admin = $true
    $script:NoElevate = $script:CheckOnly = $false
    $script:installed = '36.1.0.0'
    $script:upgrade = $null
    $script:failRead = $script:failScan = $script:missingTool = $script:cancel = $false
    $script:waited = $false
    $script:actions = @()
    $script:wingetCode = $script:scans = $script:sleeps = $script:starts = 0
    $script:scanCode = 0
    $script:WaitSeconds = 10
}

Reset-Scenario
Assert-Equal (Test-VersionOk '36.113.2002') $true 'exact target'
Assert-Equal (Test-VersionOk '36.113.2002.0') $true 'four-part package version'
Assert-Equal (Test-VersionOk '36.99.9999') $false 'numeric comparison'
$admin = $false
$CheckOnly = $true
Assert-Equal (Invoke-GamingServices) 1 'check only, old version'
$installed = $null
Assert-Equal (Invoke-GamingServices) 1 'check only, missing'
$installed = '40.0.0.0'
Assert-Equal (Invoke-GamingServices) 0 'check only, current'
Assert-Equal ($starts + $actions.Count + $scans) 0 'check only has no side effects'
$CheckOnly = $false
$NoElevate = $true
Assert-Equal (Invoke-GamingServices) 0 'current version needs no admin rights'
$installed = '36.0'
Assert-Equal (Invoke-GamingServices) 2 'no elevation returns code 2'
Assert-Equal $starts 0 'no elevation starts no process'

Reset-Scenario
$failRead = $true
Assert-Equal (Invoke-GamingServices) 3 'query failure is distinct from absence'
Assert-Equal ($actions.Count + $scans) 0 'no blind install'
Reset-Scenario
$wingetCode = -1978335189
Assert-Equal (Invoke-GamingServices) 0 'Store eventually reaches target'
Assert-Equal $actions[0] 'upgrade' 'installed package uses upgrade'
Assert-Equal $scans 1 'no applicable update falls back to Store'
Assert-Equal $sleeps 1 'polling exits on observed target'
Reset-Scenario
$installed = $null
$upgrade = '36.113.2002.0'
Assert-Equal (Invoke-GamingServices) 0 'verified install'
Assert-Equal $actions[0] 'install' 'missing package uses install'
Assert-Equal $scans 0 'skip Store after verified install'
Reset-Scenario
$scanCode = 5
Assert-Equal (Invoke-GamingServices) 1 'WinGet 0 without version change is insufficient'
Assert-Equal $sleeps 0 'rejected scan skips wait'
Reset-Scenario
$missingTool = $true
$failScan = $true
Assert-Equal (Invoke-GamingServices) 1 'missing WinGet, failed scan'
Assert-Equal ($starts + $sleeps) 0 'no popup or delay on scan failure'
Reset-Scenario
$WaitSeconds = 0
Assert-Equal (Invoke-GamingServices) 1 'zero timeout'
Assert-Equal $sleeps 0 'zero timeout never sleeps'
Reset-Scenario
$admin = $false
$cancel = $true
Assert-Equal (Invoke-GamingServices) 2 'UAC cancelled'
$cancel = $false
$childCode = 3
$LogPath = 'C:\test folder\my log.txt'
$PackageName = 'Tests.Custom'
$MinimumVersion = [version]'55.1'
$ProductId = 'X9TEST'
Assert-Equal (Invoke-GamingServices) 3 'propagate child exit code'
Assert-Equal $waited $true 'wait for elevated child'
Assert-Equal $childVerb 'RunAs' 'request UAC'
Assert-Equal ($childArgs.EndsWith('-NoElevate -NoPause -MinimumVersion 55.1 -ProductId X9TEST -PackageName Tests.Custom -WaitSeconds 10 -LogPath "C:\test folder\my log.txt"')) $true 'forward settings and quoted path'
$childCode = 0
Assert-Equal (Invoke-GamingServices) 1 'verify again as original user'
$window = New-UpdaterWindow
foreach ($id in 'Status','Detail','Installed','Target','Progress','Diagnostics','Info','Check','Store','Update') {
    if (-not $window.FindName($id)) { throw "Missing UI element $id" }
}
$window.Close()
Write-Host 'PASS  WPF window and controls'

# Run the window's real event handlers with a hidden view and a mocked package.
$script:windowForTest = New-UpdaterWindow
$windowForTest.ShowInTaskbar = $false
$windowForTest.ShowActivated = $false
$windowForTest.Opacity = 0
function New-UpdaterWindow { return $script:windowForTest }
$script:uiTestError = ''
$script:installed = '33.0'
$script:CheckOnly = $true
$probe = [Windows.Threading.DispatcherTimer]::new()
$probe.Interval = [TimeSpan]::FromMilliseconds(300)
$probe.Add_Tick({
    $probe.Stop()
    try {
        $script:windowForTest.FindName('Check').RaiseEvent(
            [Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
        if ($script:windowForTest.FindName('Installed').Text -ne '33.0') { throw 'Incorrect installed version' }
        if ($script:windowForTest.FindName('Update').IsEnabled) { throw 'Update enabled in read-only mode' }
    } catch { $script:uiTestError = $_.Exception.Message }
    finally { $script:windowForTest.Close() }
})
$probe.Start()
Assert-Equal (Show-Updater) 1 'WPF check only result'
Assert-Equal $script:uiTestError '' 'WPF read-only view'
