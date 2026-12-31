# Made with Open Code (AI) for the world
# ============================================================================
# Windows Updater - launcher
# ============================================================================
# Starts the window. Administrator rights are requested at EVERY start:
# if this script was started without them, it relaunches itself through the
# Windows prompt (UAC) and exits. Confirm the prompt to use the program.
#
# Start:  right-click -> "Run with PowerShell", or double-click (see README),
#         or from the Start menu shortcut created by install.ps1.
# ============================================================================

param([switch]$Version)

$ErrorActionPreference = 'Stop'

if ($Version) {
    Write-Output 'Windows Updater 1.2.1'
    exit 0
}

# --- request administrator rights at every start -----------------------------
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    # Relaunch elevated: the UAC prompt appears; after confirmation the
    # elevated copy continues in its own window.
    $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    try {
        Start-Process -FilePath 'powershell.exe' -ArgumentList $args -Verb RunAs -WorkingDirectory $PSScriptRoot
    } catch {
        Write-Output 'Administrator rights are required. The UAC prompt was declined.'
        Start-Sleep -Seconds 4
    }
    exit 0
}

# --- elevated from here on ----------------------------------------------------
$root = $PSScriptRoot

# keep the window open when started by double-click (a console window only
# exists when powershell.exe was started with one)
try {
    $null = $Host.UI.RawUI.WindowTitle
    Write-Output 'Starting Windows Updater...'
} catch { }

. (Join-Path $root 'windowsupdater\Core.ps1')
. (Join-Path $root 'windowsupdater\lang\strings.ps1')

Initialize-Http
Initialize-DataDir

$config = Get-Config
$strings = Get-Strings ([string]$config['language'])

. (Join-Path $root 'windowsupdater\Gui.ps1')

# Hide our own console window (Windows only) so only the program window
# remains visible - regardless of how the script was started.
try {
    $hideConsole = $true
    if ($PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows) { $hideConsole = $false }
    if ($hideConsole) {
        $sig = '[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);'
        $type = Add-Type -MemberDefinition $sig -Name Win32ShowWindow -Namespace Win32Functions -PassThru
        [void]$type::ShowWindow([System.Diagnostics.Process]::GetCurrentProcess().MainWindowHandle, 0)
    }
} catch { }

Show-UpdaterWindow -Config $config -Strings $strings
