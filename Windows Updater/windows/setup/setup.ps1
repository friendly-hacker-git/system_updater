# Made with Open Code (AI) for the world
# ============================================================================
# Windows Updater - Setup (laeuft aus dem Install-SFX heraus)
# ============================================================================
# Installiert die App-EXE (C:\Program Files\WindowsUpdater) + Verknuepfung
# + Uninstaller-Registry-Eintrag. All-Users-Installation elevated sich
# selbst (UAC), -CurrentUser laeuft bewusst ohne Elevation im Userkontext.
# ============================================================================

param([switch]$CurrentUser)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms

# The ALL-USERS install (Program Files + HKLM + common Start menu) needs
# elevation and asks for it itself - the 7z SFX start does NOT elevate.
# A -CurrentUser install deliberately runs WITHOUT elevation.
if (-not $CurrentUser) {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Start-Process -FilePath 'powershell.exe' `
            -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
        exit 0
    }
}

$AppName = 'Windows Updater'
$ExeName = 'Windows Updater.exe'
if ($CurrentUser) {
    $installDir = Join-Path $env:LOCALAPPDATA 'Programs\WindowsUpdater'
} else {
    $installDir = Join-Path $env:ProgramFiles 'WindowsUpdater'
}
$startMenu = if ($CurrentUser) {
    Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
} else {
    Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'
}

$sourceExe = Join-Path $PSScriptRoot $ExeName
if (-not (Test-Path -LiteralPath $sourceExe)) {
    throw 'The program file is missing from the install package.'
}

New-Item -ItemType Directory -Path $installDir -Force | Out-Null
Copy-Item -LiteralPath $sourceExe -Destination (Join-Path $installDir $ExeName) -Force

# Install scope marker: Core.ps1 reads it at runtime to find the data dir
# (%ProgramData% vs %LOCALAPPDATA%). Without it a -CurrentUser install would
# silently behave like an all-users install.
$scopeMarker = Join-Path $installDir 'install-scope.txt'
if ($CurrentUser) {
    Set-Content -LiteralPath $scopeMarker -Value 'current-user' -Encoding ascii
} else {
    Set-Content -LiteralPath $scopeMarker -Value 'all-users' -Encoding ascii
}

# Uninstaller (uninstall.ps1) mitinstallieren + als UninstallString.
$sourceUninstall = Join-Path $PSScriptRoot 'uninstall.ps1'
$uninstallPs1 = Join-Path $installDir 'uninstall.ps1'
if (Test-Path -LiteralPath $sourceUninstall) {
    Copy-Item -LiteralPath $sourceUninstall -Destination $uninstallPs1 -Force
}

$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut((Join-Path $startMenu ($AppName + '.lnk')))
$shortcut.TargetPath = Join-Path $installDir $ExeName
$shortcut.WorkingDirectory = $installDir
$shortcut.Description = 'One update run: winget, choco, Windows updates'
$shortcut.Save()

$regKey = if ($CurrentUser) {
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\WindowsUpdater'
} else {
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\WindowsUpdater'
}
New-Item -Path $regKey -Force | Out-Null
Set-ItemProperty $regKey -Name DisplayName -Value $AppName
Set-ItemProperty $regKey -Name DisplayVersion -Value '1.2.1'
Set-ItemProperty $regKey -Name Publisher -Value 'Open Code (AI) with @FriendlyHacker'
New-ItemProperty -Path $regKey -Name NoModify -Value 1 -PropertyType DWord -Force | Out-Null
New-ItemProperty -Path $regKey -Name NoRepair -Value 1 -PropertyType DWord -Force | Out-Null
Set-ItemProperty $regKey -Name DisplayIcon -Value (Join-Path $installDir $ExeName)
if (Test-Path -LiteralPath $uninstallPs1) {
    # All-users uninstall: the script elevates itself when needed.
    # -CurrentUser uninstall: deliberately WITHOUT elevation (per-user
    # paths only - a RunAs elevation would clean the admin profile).
    Set-ItemProperty $regKey -Name UninstallString -Value ('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' + $uninstallPs1 + '"' + $(if ($CurrentUser) { ' -CurrentUser' } else { '' }))
}

[Windows.Forms.MessageBox]::Show(
    "The application has been installed.`nStart: Start menu > $AppName",
    $AppName,
    [Windows.Forms.MessageBoxButtons]::OK,
    [Windows.Forms.MessageBoxIcon]::Information) | Out-Null
