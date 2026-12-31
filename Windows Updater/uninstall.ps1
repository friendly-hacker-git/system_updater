# Made with Open Code (AI) for the world
# ============================================================================
# Windows Updater - uninstaller
# ============================================================================
# Removes the program. The ALL-USERS uninstall asks for administrator
# rights (UAC) if it was started without them; a -CurrentUser uninstall
# runs entirely in the user context without any elevation.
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

# --- administrator rights -------------------------------------------------------
# Only the ALL-USERS uninstall needs elevation (Program Files + HKLM).
# A -CurrentUser uninstall works per user WITHOUT elevation - a RunAs
# relaunch would run under (possibly different) admin credentials and clean
# the ADMIN profile instead of the installing user's.
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $CurrentUser -and -not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($RemoveData) { $args += '-RemoveData' }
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
# The RUNNING uninstall script itself cannot be deleted while it executes -
# a detached helper removes it after this process ends.
if (Test-Path $target) {
    Get-ChildItem -LiteralPath $target -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne 'uninstall.ps1' } |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Write-Output "  Removed: $target"
    $self = Join-Path $target 'uninstall.ps1'
    if (Test-Path -LiteralPath $self) {
        $helper = Join-Path $env:TEMP 'wu-uninstall-final.cmd'
        @(
            '@echo off',
            ':R',
            'del /f /q "' + $self + '" >nul 2>&1',
            'if exist "' + $self + '" (timeout /t 2 /nobreak >nul & goto R)',
            'rd /s /q "' + $target + '" >nul 2>&1',
            'del "%~f0" >nul 2>&1'
        ) | Set-Content -LiteralPath $helper -Encoding ascii
        Start-Process cmd.exe -WindowStyle Hidden -ArgumentList '/c', $helper
    }
}

# --- data (kept by default) --------------------------------------------------------
if ($RemoveData -and (Test-Path $data)) {
    Remove-Item $data -Recurse -Force
    Write-Output "  Removed: $data"
} elseif (Test-Path $data) {
    Write-Output "  Kept:    $data (your steps script and settings; use -RemoveData to delete)"
}

Write-Output 'Done.'
