# Made with Open Code (AI) for the world
# ============================================================================
# Windows Updater - EXE builder (PS2EXE)
# ============================================================================
# Builds "Windows Updater.exe" from WindowsUpdater.ps1 so the program can be
# started like a normal application (no PowerShell window, own icon, asks for
# administrator rights itself).
#
# The EXE is written NEXT TO the script files, because it loads the same
# companion files (windowsupdater\, defaults\) from its own folder.
# After building, install.ps1 automatically uses the EXE for the Start menu
# shortcut when it finds it next to the sources.
#
# Requirements (one-time, per machine):
#     Install-Module ps2exe -Scope CurrentUser
#
# Usage (PowerShell, any elevation level):
#     powershell -ExecutionPolicy Bypass -File .\make-exe.ps1
#     powershell -ExecutionPolicy Bypass -File .\make-exe.ps1 -IconFile my.ico
# ============================================================================

param([string]$IconFile = '')

$ErrorActionPreference = 'Stop'

$source = Join-Path $PSScriptRoot 'WindowsUpdater.ps1'
$output = Join-Path $PSScriptRoot 'Windows Updater.exe'

if (-not (Test-Path $source)) {
    Write-Output "ERROR: WindowsUpdater.ps1 not found next to make-exe.ps1."
    exit 1
}

# --- make sure the ps2exe module is available ---------------------------------
if (-not (Get-Command Invoke-PS2EXE -ErrorAction SilentlyContinue)) {
    Write-Output 'The ps2exe module is missing - installing it for the current user...'
    try {
        Install-Module ps2exe -Scope CurrentUser -Force
    } catch {
        Write-Output "ERROR: could not install ps2exe: $($_.Exception.Message)"
        Write-Output 'Install it yourself with:  Install-Module ps2exe -Scope CurrentUser'
        exit 1
    }
}

# --- build ---------------------------------------------------------------------
Write-Output "Building $output ..."
$ps2exeArgs = @{
    inputFile       = $source
    outputFile     = $output
    noConsole      = $true
    requireAdmin   = $true
    title          = 'Windows Updater'
    description    = 'Windows Updater - winget, Chocolatey, Store and manual downloads'
    version        = '1.1.0'
    company        = 'Open Code (AI)'
}
if ($IconFile -ne '' -and (Test-Path $IconFile)) {
    $ps2exeArgs.iconFile = $IconFile
} else {
    # No own icon given: use the standard gear/setup icon of Windows.
    $ps2exeArgs.iconFile = Join-Path $env:SystemRoot 'System32\shell32.dll'
}

try {
    Invoke-PS2EXE @ps2exeArgs
} catch {
    # Older ps2exe versions name the parameter differently / reject extras.
    Write-Output "Full parameter set failed ($($_.Exception.Message)) - retrying with the basic set..."
    Invoke-PS2EXE -inputFile $source -outputFile $output -noConsole -requireAdmin
}

if (Test-Path $output) {
    Write-Output "OK: $output"
    Write-Output 'Run install.ps1 afterwards - it automatically uses the EXE for the shortcut.'
} else {
    Write-Output 'ERROR: the EXE was not created.'
    exit 1
}
