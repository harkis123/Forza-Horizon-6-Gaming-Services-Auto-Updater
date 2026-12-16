# Gaming Services Updater for Forza Horizon 6

[Download the Windows x64 release](https://github.com/harkis123/Forza-Horizon-6-Gaming-Services-Auto-Updater/releases/latest) · [Microsoft Store](https://apps.microsoft.com/detail/9mwpm2cqnlhn)

Double-click **Update-GamingServices.exe** to check Microsoft Gaming Services for the current Windows account. The window shows the installed version, minimum version, WinGet availability and permissions. Opening it does not install anything.

1. If your version meets the target, close the window.
2. Select **Update now** to request an update. Approve Windows elevation if prompted. Updating accepts the WinGet source and package agreements for the selected Store package.
3. If the version is still too old, use **Open Store**, select **Get** or **Update**, then **Check only** to verify the result.

The default target is **36.113.2002**, carried over from this project's earlier release. Set your own minimum if your game requests a different version. The check covers the package version only. The utility is independent of Microsoft and the Forza team.

## What happens during an update

The updater uses WinGet to upgrade an installed package or install a missing one from the Microsoft Store. If the measured version is still too low, it requests a **Store-wide** app update scan. This may update other Store apps. It checks every two seconds for up to a minute and stops as soon as the target is met. If Windows rejects the scan, it skips the wait. Store availability and management policies may limit these methods.

WinGet code `0x8A15002B` means [no applicable update](https://github.com/microsoft/winget-cli/blob/master/doc/windows/package-manager/winget/returnCodes.md). Even after a successful command, the updater rechecks the installed version. Failed queries are reported separately. Use the same Windows account for elevation when possible. The parent checks its own account again.

## Command line

Windows 10 or 11 x64 with Windows PowerShell 5.1 and Appx support. Use the player's account. A SYSTEM job checks a different account. The EXE is unsigned. Compare its SHA256 with the release checksum or build from source.

```powershell
# Read-only diagnostic with console output
.\Update-GamingServices.ps1 -CheckOnly

# Read-only executable for automation
$p = Start-Process .\Update-GamingServices.exe -ArgumentList '-CheckOnly','-NoPause' -Wait -PassThru
$p.ExitCode

# Unattended update in an already elevated session
.\Update-GamingServices.ps1 -NoPause -NoElevate -WaitSeconds 90
```

| Option | Behaviour |
| --- | --- |
| `-Gui` | Show the desktop window. Default for the EXE without automation flags. |
| `-CheckOnly` | No updates, elevation or file log. Add `-NoPause` for a headless EXE. |
| `-NoPause` | No prompts for input or Store windows. Combine with `-NoElevate` to suppress UAC. |
| `-NoElevate` | Return 2 when the update needs privileges. |
| `-MinimumVersion` | Version target, default `36.113.2002`. |
| `-WaitSeconds` | Store scan wait limit, 0 to 3600, default 60. |
| `-LogPath` | Update log, default `%TEMP%\GamingServicesUpdate.log`. |
| `-ProductId`, `-PackageName` | Matching Store ID and package, default `9MWPM2CQNLHN` and `Microsoft.GamingServices`. |

| Exit | Result |
| --- | --- |
| 0 | Version verified |
| 1 | Missing or below minimum |
| 2 | Elevation required, failed or cancelled |
| 3 | Package verification failed |

## Build and test

In Windows PowerShell 5.1, run the following from the project directory.

```powershell
.\tests\updater.tests.ps1
.\build.ps1
.\tests\smoke.ps1
```

The build downloads [PS2EXE 1.0.18](https://www.powershellgallery.com/packages/ps2exe/1.0.18), checks its SHA256 and imports it temporarily. To use a local copy, pass `-ModulePath` with the full module manifest path. Tests simulate updates and check the compiled EXE against a deliberately absent package. No real updates run in CI. The tag workflow publishes the tested EXE, script and checksums for `v*` tags.

## License

MIT
