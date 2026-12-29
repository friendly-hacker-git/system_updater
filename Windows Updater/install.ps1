# Made with Open Code (AI) for the world
# ============================================================================
# Windows Updater - installer
# ============================================================================
# Installs the program on this computer. Administrator rights are required:
# if the script was started without them, it relaunches itself through the
# Windows prompt (UAC).
#
# What it does:
#   - copies the program (for ALL users to  C:\Program Files\WindowsUpdater,
#     or with -CurrentUser only for the current user to
#     %LOCALAPPDATA%\Programs\WindowsUpdater)
#   - seeds the user-editable data (config.json + steps.ps1) in
#     %ProgramData%\WindowsUpdater (all users) or
#     %LOCALAPPDATA%\WindowsUpdater (current user);
#     existing files are NEVER overwritten
#   - writes the scope marker  install-scope.txt  into the program folder
#   - creates a Start menu shortcut (all users or current user)
#   - optional: -DesktopShortcut adds one to the desktop
#   - registers the uninstaller in the system settings
#     ("Apps & Features" / "Add or remove programs")
#
# Usage (in an elevated PowerShell):
#     powershell -ExecutionPolicy Bypass -File .\install.ps1
#     powershell -ExecutionPolicy Bypass -File .\install.ps1 -CurrentUser
#     powershell -ExecutionPolicy Bypass -File .\install.ps1 -DesktopShortcut
# ============================================================================

param([switch]$CurrentUser, [switch]$DesktopShortcut)

$ErrorActionPreference = 'Stop'

# --- administrator rights required for the installation ----------------------
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($CurrentUser) { $args += '-CurrentUser' }
    if ($DesktopShortcut) { $args += '-DesktopShortcut' }
    Start-Process -FilePath 'powershell.exe' -ArgumentList $args -Verb RunAs -WorkingDirectory $PSScriptRoot
    exit 0
}

$source = $PSScriptRoot
if ($CurrentUser) {
    $target = Join-Path $env:LOCALAPPDATA 'Programs\WindowsUpdater'
    $data   = Join-Path $env:LOCALAPPDATA 'WindowsUpdater'
    $scope  = 'current-user'
} else {
    $target = Join-Path $env:ProgramFiles 'WindowsUpdater'
    $data   = Join-Path $env:ProgramData 'WindowsUpdater'
    $scope  = 'all-users'
}

Write-Output "Installing Windows Updater ($scope)..."
Write-Output "  Program folder: $target"
Write-Output "  Data folder:    $data"

# --- copy the program ---------------------------------------------------------
if (-not (Test-Path $target)) { New-Item -ItemType Directory -Path $target -Force | Out-Null }
$copyItems = @('WindowsUpdater.ps1', 'uninstall.ps1', 'windowsupdater', 'defaults')
# If "Windows Updater.exe" was built before (make-exe.ps1), it is installed
# too and the shortcuts point at the EXE instead of the script.
$builtExe = Join-Path $source 'Windows Updater.exe'
$useExe = Test-Path $builtExe
if ($useExe) { $copyItems += 'Windows Updater.exe' }
foreach ($item in $copyItems) {
    $src = Join-Path $source $item
    if (-not (Test-Path $src)) { Write-Output "  ERROR: $item not found next to install.ps1."; exit 1 }
    Copy-Item $src (Join-Path $target $item) -Recurse -Force
}
if ($useExe) { Write-Output '  Built "Windows Updater.exe" found - the shortcuts will use it.' }

# --- install scope marker (Core.ps1 reads it to pick the data folder) ---------
$scopeFile = Join-Path $target 'install-scope.txt'
[IO.File]::WriteAllText($scopeFile, $scope, (New-Object Text.UTF8Encoding($false)))
Write-Output "  Install scope written: $scope"

# --- seed the editable data (never overwrite existing files) ------------------
if (-not (Test-Path $data)) { New-Item -ItemType Directory -Path $data -Force | Out-Null }
if (-not (Test-Path (Join-Path $data 'config.json'))) {
    Copy-Item (Join-Path $target 'defaults\config.json') (Join-Path $data 'config.json') -Force
}
if (-not (Test-Path (Join-Path $data 'steps.ps1'))) {
    Copy-Item (Join-Path $target 'defaults\steps.ps1') (Join-Path $data 'steps.ps1') -Force
}

# --- Start menu shortcut --------------------------------------------------------
$shell = New-Object -ComObject WScript.Shell
if ($CurrentUser) { $startMenu = [Environment]::GetFolderPath('Programs') }
else { $startMenu = [Environment]::GetFolderPath('CommonPrograms') }
$lnkPath = Join-Path $startMenu 'Windows Updater.lnk'
$lnk = $shell.CreateShortcut($lnkPath)
if ($useExe) {
    $lnk.TargetPath = Join-Path $target 'Windows Updater.exe'
    $lnk.Arguments = ''
} else {
    $lnk.TargetPath = 'powershell.exe'
    $lnk.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"`"$(Join-Path $target 'WindowsUpdater.ps1')`"`""
}
$lnk.WorkingDirectory = $target
$lnk.Description = 'Windows Updater - winget, Chocolatey and manual downloads'
$lnk.Save()
Write-Output "  Start menu shortcut created: $lnkPath"

if ($DesktopShortcut) {
    if ($CurrentUser) { $desktop = [Environment]::GetFolderPath('Desktop') }
    else { $desktop = [Environment]::GetFolderPath('CommonDesktopDirectory') }
    $dlnk = $shell.CreateShortcut((Join-Path $desktop 'Windows Updater.lnk'))
    if ($useExe) {
        $dlnk.TargetPath = Join-Path $target 'Windows Updater.exe'
        $dlnk.Arguments = ''
    } else {
        $dlnk.TargetPath = 'powershell.exe'
        $dlnk.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"`"$(Join-Path $target 'WindowsUpdater.ps1')`"`""
    }
    $dlnk.WorkingDirectory = $target
    $dlnk.Description = 'Windows Updater'
    $dlnk.Save()
    Write-Output '  Desktop shortcut created.'
}

# --- register the uninstaller in the system settings ---------------------------
# The entry shows up under "Apps & Features" / "Add or remove programs".
# All-users install: HKLM; current-user install: HKCU.
if ($CurrentUser) { $uninstallRoot = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' }
else { $uninstallRoot = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' }
$uninstallKey = Join-Path $uninstallRoot 'WindowsUpdater'
if (-not (Test-Path $uninstallKey)) { New-Item -Path $uninstallKey -Force | Out-Null }
$uninstallCmd = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $target 'uninstall.ps1')
if ($CurrentUser) { $uninstallCmd += ' -CurrentUser' }
Set-ItemProperty -Path $uninstallKey -Name DisplayName     -Value 'Windows Updater'
Set-ItemProperty -Path $uninstallKey -Name DisplayVersion  -Value '1.1.0'
Set-ItemProperty -Path $uninstallKey -Name Publisher       -Value 'Open Code (AI)'
Set-ItemProperty -Path $uninstallKey -Name URLInfoAbout    -Value 'https://opencode.ai'
Set-ItemProperty -Path $uninstallKey -Name InstallLocation -Value $target
if ($useExe) { Set-ItemProperty -Path $uninstallKey -Name DisplayIcon -Value (Join-Path $target 'Windows Updater.exe') }
else { Set-ItemProperty -Path $uninstallKey -Name DisplayIcon -Value "$env:SystemRoot\System32\shell32.dll,-16739" }
Set-ItemProperty -Path $uninstallKey -Name UninstallString -Value $uninstallCmd
Set-ItemProperty -Path $uninstallKey -Name NoModify        -Value 1 -Type DWord
Set-ItemProperty -Path $uninstallKey -Name NoRepair        -Value 1 -Type DWord
Write-Output '  Uninstaller registered in the system settings (Apps & Features).'

Write-Output 'Done. Start Windows Updater from the Start menu.'
