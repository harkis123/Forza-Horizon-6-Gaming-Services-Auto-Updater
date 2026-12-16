<#
.SYNOPSIS
    Check or update Microsoft Gaming Services for the current Windows user.
#>
[CmdletBinding()]
param(
    [Version]$MinimumVersion = '36.113.2002',
    [ValidatePattern('^[A-Za-z0-9]+$')][string]$ProductId = '9MWPM2CQNLHN',
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9.-]+$')][string]$PackageName = 'Microsoft.GamingServices',
    [ValidatePattern('^[^"\r\n]+[^"\\\r\n]$')][string]$LogPath = (Join-Path $env:TEMP 'GamingServicesUpdate.log'),
    [ValidateRange(0,3600)][int]$WaitSeconds = 60,
    [switch]$NoElevate,
    [switch]$NoPause,
    [switch]$CheckOnly,
    [switch]$Gui
)

$script:sourceFile = $PSCommandPath
$script:compiled = [string]::IsNullOrEmpty($script:sourceFile)

function Write-Status([string]$Message) {
    if (-not $script:compiled) { Write-Host $Message }
    if ($CheckOnly) { return }
    $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    try { Add-Content -LiteralPath $LogPath -Value $line -ErrorAction Stop }
    catch { if (-not $script:compiled) { Write-Warning "Cannot write to $LogPath" } }
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$id).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-InstalledVersion {
    # Query failure must never be treated as an absent package.
    $package = Get-AppxPackage -Name $PackageName -ErrorAction Stop |
        Sort-Object { [Version]$_.Version } -Descending | Select-Object -First 1
    if ($package) {
        if (-not $package.Version) { throw 'Windows returned no package version.' }
        return [Version]$package.Version
    }
}

function Test-VersionOk([Version]$Current) {
    return ($null -ne $Current -and $Current -ge $MinimumVersion)
}

function Find-Winget {
    # Resolve the installed App Installer package rather than searching PATH as admin.
    $app = Get-AppxPackage -Name Microsoft.DesktopAppInstaller -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($app.InstallLocation) {
        $path = Join-Path $app.InstallLocation 'winget.exe'
        if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    }
}

function Invoke-PackageUpdate([string]$Program, [string]$Action) {
    $options = @($Action, '--id', $ProductId, '--exact', '--source', 'msstore',
        '--accept-source-agreements', '--accept-package-agreements', '--silent', '--disable-interactivity')
    & $Program @options 2>&1 | ForEach-Object { Write-Status "WinGet  $_" }
    return $LASTEXITCODE
}

function Invoke-StoreUpdateScan {
    try {
        $class = 'MDM_EnterpriseModernAppManagement_AppManagement01'
        $object = Get-CimInstance -Namespace 'root\cimv2\mdm\dmmap' -ClassName $class -ErrorAction Stop
        $result = Invoke-CimMethod -InputObject $object -MethodName UpdateScanMethod -ErrorAction Stop
        Write-Status "Store scan returned $($result.ReturnValue)."
        return ($null -ne $result.ReturnValue -and $result.ReturnValue -eq 0)
    } catch {
        Write-Status "Store scan unavailable. $($_.Exception.Message)"
        return $false
    }
}

function Start-UpdateProcess {
    $start = @{ PassThru = $true; WindowStyle = 'Hidden'; ErrorAction = 'Stop' }
    $arguments = @()
    if ($script:compiled) {
        $start.FilePath = (Get-Process -Id $PID).Path
    } else {
        $start.FilePath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $arguments += @('-NoProfile','-NonInteractive','-File',('"{0}"' -f $script:sourceFile))
    }
    # The child never launches another child. Forward the settings as literal arguments.
    $fullLog = [IO.Path]::GetFullPath($LogPath)
    $arguments += @('-NoElevate','-NoPause','-MinimumVersion',"$MinimumVersion",
        '-ProductId',$ProductId,'-PackageName',$PackageName,
        '-WaitSeconds',"$WaitSeconds",'-LogPath',('"{0}"' -f $fullLog))
    $start.ArgumentList = $arguments
    if (-not (Test-Admin)) {
        if ($NoElevate) { throw 'Administrator rights are required for updates.' }
        $start.Verb = 'RunAs'
    }
    return Start-Process @start
}

function Invoke-GamingServices {
    try {
        $current = Get-InstalledVersion
        $label = if ($current) { "$current" } else { 'not installed' }
        Write-Status "$PackageName is $label. Target $MinimumVersion."
        if (Test-VersionOk $current) { return 0 }
        if ($CheckOnly) { return 1 }
        if (-not (Test-Admin)) {
            if ($NoElevate) {
                Write-Status 'Update requires administrator rights. Elevation disabled.'
                return 2
            }
            try { $child = Start-UpdateProcess }
            catch { Write-Status "Elevation failed or cancelled. $($_.Exception.Message)"; return 2 }
            $child.WaitForExit()
            $code = $child.ExitCode
            $child.Dispose()
            if ($code -ne 0) { return $code }
            # UAC can run as another account. Verify again as the caller.
            if (Test-VersionOk (Get-InstalledVersion)) { return 0 }
            Write-Status 'The target version is still missing for this user.'
            return 1
        }

        try {
            $program = Find-Winget
            if ($program) {
                $action = if ($current) { 'upgrade' } else { 'install' }
                Write-Status "Trying WinGet $action via Microsoft Store."
                $result = Invoke-PackageUpdate $program $action
                Write-Status ('WinGet returned 0x{0:X8}.' -f $result)
                if ($result -eq -1978335189) { Write-Status 'WinGet found no applicable update.' }
            } else { Write-Status 'WinGet unavailable.' }
        } catch { Write-Status "WinGet failed. $($_.Exception.Message)" }

        $current = Get-InstalledVersion
        if (-not (Test-VersionOk $current)) {
            Write-Status 'Requesting a Microsoft Store update scan.'
            $accepted = Invoke-StoreUpdateScan
            $clock = [Diagnostics.Stopwatch]::StartNew()
            do {
                $current = Get-InstalledVersion
                if (Test-VersionOk $current) { break }
                $remaining = $WaitSeconds * 1000 - $clock.ElapsedMilliseconds
                if (-not $accepted -or $remaining -le 0) { break }
                Start-Sleep -Milliseconds ([Math]::Min(2000, [int]$remaining))
            } while ($true)
        }
        if (Test-VersionOk $current) {
            Write-Status "Verified version $current."
            return 0
        }
        Write-Status "Update incomplete. Open Microsoft Store, find $PackageName and select Update or Get."
        return 1
    } catch {
        Write-Status "Could not verify the package. $($_.Exception.Message)"
        return 3
    }
}

function New-UpdaterWindow {
    Add-Type -AssemblyName PresentationFramework
    [xml]$layout = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="Gaming Services   /   Forza Horizon 6" Width="560" SizeToContent="Height"
        ResizeMode="CanMinimize" WindowStartupLocation="CenterScreen"
        Background="#10141C" Foreground="#F6FAFF" FontFamily="Segoe UI" FontSize="14">
    <Window.Resources>
        <Style TargetType="Button">
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="Background" Value="#2B3547"/>
            <Setter Property="Padding" Value="16,11"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Name="Surface" Background="{TemplateBinding Background}"
                                Padding="{TemplateBinding Padding}" CornerRadius="7">
                            <ContentPresenter HorizontalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Surface" Property="Opacity" Value="0.8"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Surface" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <StackPanel Margin="30,26,30,30">
        <TextBlock Foreground="#ACED6D" FontWeight="Bold" FontSize="12">FORZA HORIZON 6     /     PC</TextBlock>
        <TextBlock Margin="0,6,0,20" FontWeight="SemiBold" FontSize="30">Gaming Services</TextBlock>
        <Border Background="#1B2230" CornerRadius="12" Padding="20">
            <StackPanel>
                <TextBlock Name="Status" FontWeight="SemiBold" FontSize="19">Checking your installation...</TextBlock>
                <TextBlock Name="Detail" Margin="0,5,0,16" Foreground="#BDCADC" TextWrapping="Wrap"/>
                <ProgressBar Height="4" Name="Progress" Background="#394358" BorderThickness="0" Foreground="#ACED6D"/>
                <UniformGrid Columns="2" Margin="0,18,0,0">
                    <StackPanel>
                        <TextBlock Foreground="#BDCADC">Installed</TextBlock>
                        <TextBlock Name="Installed" FontSize="19" FontWeight="SemiBold" TextWrapping="Wrap"/>
                    </StackPanel>
                    <StackPanel>
                        <TextBlock Foreground="#BDCADC">Minimum</TextBlock>
                        <TextBlock Name="Target" FontSize="19" FontWeight="SemiBold" TextWrapping="Wrap"/>
                    </StackPanel>
                </UniformGrid>
            </StackPanel>
        </Border>
        <TextBlock Name="Diagnostics" Margin="0,18,0,10" Foreground="#BDCADC" TextWrapping="Wrap"/>
        <TextBlock Name="Info" TextWrapping="Wrap" Foreground="#BDCADC" FontSize="13" Margin="0,0,0,22"/>
        <DockPanel>
            <Button Name="Check" Margin="0,0,8,0">Check only</Button>
            <Button Name="Store" Margin="0,0,8,0">Open Store</Button>
            <Button Name="Update" Background="#ACED6D" Foreground="#0E1710">Update now</Button>
        </DockPanel>
    </StackPanel>
</Window>
"@
    return [Windows.Markup.XamlReader]::Load([Xml.XmlNodeReader]::new($layout))
}

function Show-Updater {
    $window = New-UpdaterWindow
    $ui = @{}
    foreach ($key in 'Status','Detail','Installed','Target','Progress','Diagnostics','Info','Check','Store','Update') {
        $ui[$key] = $window.FindName($key)
    }
    $state = @{ Child = $null; Code = 3 }
    $ui.Target.Text = "$MinimumVersion"
    $ui.Info.Text = 'Updating accepts WinGet and Store package agreements and may request a Store-wide update scan.'
    if ($CheckOnly) {
        $ui.Update.Visibility = 'Collapsed'
        $ui.Info.Text = 'Read-only mode. Check again after updating through the Store.'
    }
    $refresh = {
        $ui.Progress.IsIndeterminate = $false
        $ui.Progress.Value = 0
        $ui.Check.IsEnabled = $true
        $ui.Store.IsEnabled = $true
        $ui.Update.IsEnabled = $false
        try {
            $version = Get-InstalledVersion
            $ui.Installed.Text = if ($version) { "$version" } else { 'Not installed' }
            $tool = if (Find-Winget) { 'WinGet available' } else { 'WinGet unavailable' }
            $access = if (Test-Admin) { 'Administrator' } else { 'Standard user' }
            $ui.Diagnostics.Text = "$tool    /    $access"
            if (Test-VersionOk $version) {
                $ui.Status.Text = 'Version requirement met'
                $ui.Detail.Text = 'No update is needed for this version target.'
                $ui.Progress.Value = 100
                $state.Code = 0
            } else {
                $ui.Status.Text = 'Update needed'
                $ui.Detail.Text = 'Gaming Services is missing or below the selected minimum.'
                $ui.Update.IsEnabled = -not $CheckOnly
                $state.Code = 1
            }
        } catch {
            $ui.Status.Text = 'Check failed'
            $ui.Detail.Text = $_.Exception.Message
            $ui.Installed.Text = 'Unknown'
            $state.Code = 3
        }
    }
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(400)
    $timer.Add_Tick({
        if (-not $state.Child.HasExited) { return }
        $timer.Stop()
        $outcome = $state.Child.ExitCode
        $state.Child.Dispose()
        $state.Child = $null
        & $refresh
        if ($state.Code -eq 1) {
            if ($outcome -eq 2) {
                $ui.Detail.Text = 'Administrator permission is needed to update.'
                $state.Code = 2
            } else {
                $ui.Detail.Text = "Open the Store to finish, then check again. Update log at $LogPath"
            }
        }
    })
    $ui.Update.Add_Click({
        try {
            $state.Child = Start-UpdateProcess
            $ui.Check.IsEnabled = $ui.Update.IsEnabled = $ui.Store.IsEnabled = $false
            $ui.Status.Text = 'Updating Gaming Services...'
            $ui.Detail.Text = 'Waiting for Windows to install and verify the package.'
            $ui.Progress.IsIndeterminate = $true
            $timer.Start()
        } catch {
            $ui.Detail.Text = "Could not start the update. $($_.Exception.Message)"
            $state.Code = 2
        }
    })
    $ui.Check.Add_Click($refresh)
    $ui.Store.Add_Click({
        try { Start-Process -FilePath "ms-windows-store://pdp/?productid=$ProductId" -ErrorAction Stop }
        catch { $ui.Detail.Text = 'Cannot open Microsoft Store. Check your Store installation.' }
    })
    $window.Add_ContentRendered($refresh)
    $window.Add_Closed({ $timer.Stop(); if ($state.Child) { $state.Child.Dispose() } })
    [void]$window.ShowDialog()
    return $state.Code
}

if ($MyInvocation.InvocationName -eq '.') { return }
$ErrorActionPreference = 'Stop'
if ($Gui -or ($script:compiled -and -not $NoPause -and -not $NoElevate)) {
    $code = Show-Updater
} else {
    $code = Invoke-GamingServices
    if (-not $script:compiled -and -not $NoPause -and -not $CheckOnly -and [Environment]::UserInteractive) {
        try { [void](Read-Host 'Press Enter to close') } catch {}
    }
}
exit $code
