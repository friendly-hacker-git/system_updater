# Made with Open Code (AI) for the world
# ============================================================================
# Windows Updater - uninstaller
# ============================================================================
# Removes the program. Administrator rights are required (the UAC prompt
# appears if the script was started without them).
#
#   - removes the autostart task (if set)
#   - removes  C:\Program Files\WindowsUpdater  (all-users install) or
#              %LOCALAPPDATA%\Programs\WindowsUpdater  (-CurrentUser install)
#   - removes the Start menu / desktop shortcuts
#   - removes the uninstall entry from the system settings
#   - the data folder (%ProgramData% or %LOCALAPPDATA%\WindowsUpdater:
#     steps, config, version state, report) is KEPT by default so nothing
#     you edited is lost. Add -RemoveData to delete it as well.
#
# Usage:
#     powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
#     powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -CurrentUser
#     powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -RemoveData
# ============================================================================

param([switch]$RemoveData, [switch]$CurrentUser)

$ErrorActionPreference = 'Stop'

# --- administrator rights required --------------------------------------------
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($RemoveData) { $args += '-RemoveData' }
    if ($CurrentUser) { $args += '-CurrentUser' }
    Start-Process -FilePath 'powershell.exe' -ArgumentList $args -Verb RunAs -WorkingDirectory $PSScriptRoot
    exit 0
}

if ($CurrentUser) {
    $target = Join-Path $env:LOCALAPPDATA 'Programs\WindowsUpdater'
    $data   = Join-Path $env:LOCALAPPDATA 'WindowsUpdater'
} else {
    $target = Join-Path $env:ProgramFiles 'WindowsUpdater'
    $data   = Join-Path $env:ProgramData 'WindowsUpdater'
}

Write-Output 'Uninstalling Windows Updater...'

# --- autostart task -------------------------------------------------------------
$null = schtasks /Delete /F /TN 'Windows Updater' 2>$null
Write-Output '  Autostart task removed (if it existed).'

# --- uninstall entry in the system settings --------------------------------------
foreach ($root in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\WindowsUpdater',
                    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\WindowsUpdater')) {
    if (Test-Path $root) {
        Remove-Item $root -Force -Recurse
        Write-Output "  Removed uninstall entry: $root"
    }
}

# --- shortcuts -------------------------------------------------------------------
$shell = New-Object -ComObject WScript.Shell
$shortcutFolders = @([Environment]::GetFolderPath('CommonPrograms'),
                     [Environment]::GetFolderPath('CommonDesktopDirectory'),
                     [Environment]::GetFolderPath('Programs'),
                     [Environment]::GetFolderPath('Desktop'))
foreach ($folder in $shortcutFolders) {
    if (-not $folder) { continue }
    $lnk = Join-Path $folder 'Windows Updater.lnk'
    if (Test-Path $lnk) { Remove-Item $lnk -Force; Write-Output "  Removed: $lnk" }
}

# --- program folder ---------------------------------------------------------------
if (Test-Path $target) {
    Remove-Item $target -Recurse -Force
    Write-Output "  Removed: $target"
}

# --- data (kept by default) --------------------------------------------------------
if ($RemoveData -and (Test-Path $data)) {
    Remove-Item $data -Recurse -Force
    Write-Output "  Removed: $data"
} elseif (Test-Path $data) {
    Write-Output "  Kept:    $data (your steps script and settings; use -RemoveData to delete)"
}

Write-Output 'Done.'
