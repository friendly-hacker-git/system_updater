# Made with Open Code (AI) for the world
# ============================================================================
# Windows Updater - Setup (laeuft aus dem Install-SFX heraus)
# ============================================================================
# Installiert die App-EXE (C:\Program Files\WindowsUpdater) + Verknuepfung
# + Uninstaller-Registry-Eintrag. UAC fragt der SFX-Start selbst.
# ============================================================================

param([switch]$CurrentUser)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms

$AppName = 'Windows Updater'
$ExeName = 'Windows Updater.exe'
if ($CurrentUser) {
    $installDir = Join-Path $env:LOCALAPPDATA 'Programs\WindowsUpdater'
} else {
    $installDir = 'C:\Program Files\WindowsUpdater'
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
Set-ItemProperty $regKey -Name DisplayVersion -Value '1.1.0'
Set-ItemProperty $regKey -Name Publisher -Value 'Open Code (AI) with @FriendlyHacker'
Set-ItemProperty $regKey -Name NoModify -Value 1
Set-ItemProperty $regKey -Name NoRepair -Value 1
Set-ItemProperty $regKey -Name DisplayIcon -Value (Join-Path $installDir $ExeName)
if (Test-Path -LiteralPath $uninstallPs1) {
    Set-ItemProperty $regKey -Name UninstallString -Value ('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' + $uninstallPs1 + '"' + $(if ($CurrentUser) { ' -CurrentUser' } else { '' }))
}

[Windows.Forms.MessageBox]::Show(
    "The application has been installed.`nStart: Start menu > $AppName",
    $AppName,
    [Windows.Forms.MessageBoxButtons]::OK,
    [Windows.Forms.MessageBoxIcon]::Information) | Out-Null
