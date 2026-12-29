# Made with Open Code (AI) for the world
# ============================================================================
# Windows Updater - editable update steps
# ============================================================================
# This script is started by Windows Updater with administrator permissions.
# Every step is independent: if one step fails, the next step still runs and
# the final report lists the result of all steps. Errors are never fatal.
#
# You can edit this file at any time with the "Edit update steps" button in
# the Windows Updater window (it opens this file in Notepad), or with any
# text editor. After saving, the next update run uses your changes.
#
# Step results have FOUR states:
#   ok      = ran successfully
#   failed  = errors occurred (ignored; the next steps still run)
#   skipped = the needed program is not installed
#   info    = nothing to do / no update found - NEITHER success NOR error.
#             Project rule: neutral outcomes ("nothing to update") are
#             always INFO.
#
# The @@... lines are progress markers for the Windows Updater window. Keep
# them if you want the progress bar and the step list to work.
#
# CONTENTS:
#   1. MANUAL DOWNLOADS section  (folder + watch list for the version check)
#   2. Marker helper functions   (no need to touch these)
#   3. The update steps          (add / remove / reorder freely)
# ============================================================================

$ErrorActionPreference = 'Continue'

# ============================================================================
# 1. MANUAL DOWNLOADS - separate section
# ============================================================================
# Software that is NOT updated by Windows Update, winget or Chocolatey can
# be listed here. For every title you give the program name and the direct
# download link. Windows Updater watches these links: when a new version
# appears (the file on the server changes), the window collects a
# notification for ALL changed titles. With one click you can download the
# newest version of all of them into the folder below.
#
# Entry format (one per line):   "Program Name|https://example.com/setup.exe"
# ============================================================================

#region MANUAL DOWNLOADS  ---  watch list for new software versions ---

$DownloadFolder = "$env:Public\Downloads\WindowsUpdater"

$Downloads = @(
    # "Example Tool|https://example.com/Example-Tool-Setup.exe"
    # "Second Tool|https://example.org/downloads/SecondTool.exe"
)

#endregion

# ============================================================================
# 2. Marker helpers - progress markers for the Windows Updater window
# ============================================================================

$script:TOTAL       = 6     # number of steps below (keep in sync!)
$script:STEP_INDEX  = 0
$script:OK          = 0
$script:FAILED      = 0
$script:SKIPPED     = 0
$script:INFO        = 0

function Step-Begin([string]$Name) { Write-Output "@@STEP_BEGIN|$Name" }
function Step-End([string]$Name, [string]$Status) { Write-Output "@@STEP_END|$Name|$Status" }
function Step-Progress([int]$Value) { Write-Output "@@PROGRESS|$Value" }
function Step-Note([string]$Text) { Write-Output "@@NOTE|$Text" }

# Marks the CURRENT step as "info" (nothing to do - not a success, not an
# error). Call it inside a step scriptblock before returning.
function Set-StepInfo { $global:STEP_INFO = $true }

# ----------------------------------------------------------------------------
# Run one step. Everything the step prints is shown in the collapsible
# "command output" panel of the window. A failure is recorded but never
# stops the remaining steps.
# ----------------------------------------------------------------------------
function Invoke-Step {
    param([string]$Name, [scriptblock]$Action)
    $script:STEP_INDEX++
    Step-Begin $Name
    Step-Progress ([int](($script:STEP_INDEX - 1) * 100 / $script:TOTAL))

    $global:LASTEXITCODE = 0
    $global:STEP_INFO = $false
    $failed = $false
    $reason = ''
    try {
        & $Action 2>&1 | ForEach-Object { Write-Output $_ }
        if ($global:LASTEXITCODE -ne 0) {
            $failed = $true
            $reason = "exit code $global:LASTEXITCODE"
        }
    } catch {
        Write-Output $_.Exception.Message
        $failed = $true
        $reason = $_.Exception.Message
    }

    if ($failed) {
        Step-End $Name 'failed'
        $script:FAILED++
        Step-Note "$Name failed ($reason) - continuing with the next step."
    } elseif ($global:STEP_INFO) {
        Step-End $Name 'info'
        $script:INFO++
    } else {
        Step-End $Name 'ok'
        $script:OK++
    }
    Step-Progress ([int]($script:STEP_INDEX * 100 / $script:TOTAL))
}

# Like Invoke-Step, but a missing program is reported as "skipped" instead
# of "failed". This is used for winget and Chocolatey.
function Invoke-OptionalStep {
    param([string]$Name, [string]$Program, [scriptblock]$Action)
    if (-not (Get-Command $Program -ErrorAction SilentlyContinue)) {
        $script:STEP_INDEX++
        Step-Begin $Name
        Step-Note "$Program is not installed - skipped."
        Step-End $Name 'skipped'
        $script:SKIPPED++
        Step-Progress ([int]($script:STEP_INDEX * 100 / $script:TOTAL))
        return
    }
    Invoke-Step $Name $Action
}

# ============================================================================
# 3. The update steps
# ============================================================================
# Add your own steps with:
#     Invoke-Step "My step name" { my-command --with-args }
# A step becomes "info" (nothing to do) when it calls Set-StepInfo.
# When you add or remove steps, update $script:TOTAL above accordingly.
# ============================================================================

# --- Step 1: verify the administrator rights -------------------------------
Invoke-Step 'Administrator rights' {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($id)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Output 'This step needs administrator permissions.'
        $global:LASTEXITCODE = 1
        return
    }
    Write-Output "Running elevated as $($id.Name)."
}

# --- Windows Update helpers (COM API, no extra modules needed) --------------

# Downloads and installs a collection of Windows updates.
function Install-UpdateCollection($Session, $Updates) {
    if (-not $Updates -or $Updates.Count -eq 0) { return $true }
    $coll = New-Object -ComObject Microsoft.Update.UpdateColl
    foreach ($u in @($Updates)) {
        try { if (-not $u.EulaAccepted) { $u.AcceptEula() } } catch { }
        [void]$coll.Add($u)
        Write-Output "  + $($u.Title)"
    }
    $downloader = $Session.CreateUpdateDownloader()
    $downloader.Updates = $coll
    Write-Output "Downloading $($coll.Count) update(s)..."
    [void]$downloader.Download()

    $installer = $Session.CreateUpdateInstaller()
    $installer.Updates = $coll
    $result = $installer.Install()
    Write-Output "Installation finished (result code $($result.ResultCode); 2 = succeeded)."
    return ($result.ResultCode -eq 2)
}

# Should the script ASK before installing OPTIONAL Windows updates?
# A small confirmation window appears; set to $false to never install them.
$script:AskForOptionalUpdates = $true

# --- Step 2: Windows updates (essential always, optional after asking) ------
Invoke-Step 'Windows updates (essential + optional)' {
    # Not on Windows (automated tests on other systems)
    if ($PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows) {
        Write-Output 'Not running on Windows - nothing to do.'
        Set-StepInfo
        return
    }
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
    } catch { }

    $session = New-Object -ComObject Microsoft.Update.Session
    $searcher = $session.CreateUpdateSearcher()
    Write-Output 'Searching for Windows updates (this can take a few minutes)...'
    $result = $searcher.Search('IsInstalled=0 and IsHidden=0')

    $essential = @()
    $optional  = @()
    foreach ($u in @($result.Updates)) {
        if ($u.BrowseOnly) { $optional += $u } else { $essential += $u }
    }
    Write-Output "Found: $($essential.Count) essential, $($optional.Count) optional update(s)."

    $installedSomething = $false
    $hadError = $false

    if ($essential.Count -gt 0) {
        Write-Output 'Installing ESSENTIAL Windows updates...'
        if (Install-UpdateCollection $session $essential) { $installedSomething = $true }
        else { $hadError = $true }
    }

    if ($optional.Count -gt 0 -and $script:AskForOptionalUpdates) {
        $names = (@($optional) | ForEach-Object { $_.Title }) -join "`n - "
        $answer = [System.Windows.Forms.MessageBox]::Show(
            "Optional updates are available:`n - $names`n`nInstall them now?",
            'Windows Updater - optional updates',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($answer -eq [System.Windows.Forms.DialogResult]::Yes) {
            Write-Output 'Installing OPTIONAL Windows updates (confirmed)...'
            if (Install-UpdateCollection $session $optional) { $installedSomething = $true }
            else { $hadError = $true }
        } else {
            Write-Output 'Optional updates were NOT installed (not confirmed).'
        }
    }

    if ($hadError) {
        $global:LASTEXITCODE = 1
    } elseif (-not $installedSomething) {
        Write-Output 'No Windows updates were installed (nothing essential found).'
        Set-StepInfo
    }
}

# --- Step 3: winget - all packages (Windows Package Manager) ----------------
# "No applicable update found" is INFO, not success and not failure
# (project rule: neutral outcomes are always info).
Invoke-OptionalStep 'winget: upgrade all' 'winget' {
    winget upgrade --all --silent --accept-package-agreements --accept-source-agreements
    if ($global:LASTEXITCODE -eq -1978335181) {
        Write-Output 'winget: no applicable update found (nothing to do).'
        $global:LASTEXITCODE = 0
        Set-StepInfo
    }
}

# --- Step 4: Microsoft Store - trigger the update scan -----------------------
# winget does NOT update Store apps on every system. The Store update scan
# is triggered directly through the MDM bridge (works on Windows 10/11).
# The Store then downloads and installs its updates in the background.
# A missing interface is INFO, not an error (neutral outcome).
Invoke-Step 'Microsoft Store: update scan' {
    try {
        $obj = Get-CimInstance -Namespace 'Root\cimv2\mdm\dmmap' `
            -ClassName 'MDM_EnterpriseModernAppManagement_AppManagement01' -ErrorAction Stop
        if ($obj) {
            $res = Invoke-CimMethod -InputObject $obj -MethodName UpdateScanMethod -ErrorAction Stop
            Write-Output "Store update scan triggered (return value $($res.ReturnValue); 0 = started)."
            Write-Output 'The Store installs its updates in the background.'
        } else {
            Write-Output 'Store management interface not found on this system.'
            Set-StepInfo
        }
    } catch {
        Write-Output "Store update scan not available: $($_.Exception.Message)"
        Set-StepInfo
    }
}

# --- Step 5: Chocolatey - install package manager + GUI if missing ------------
# Installs Chocolatey and the Chocolatey GUI the FIRST time; afterwards this
# step is INFO ("already installed"). Uses the official install command.
Invoke-Step 'Chocolatey: install (if missing)' {
    if (Get-Command choco -ErrorAction SilentlyContinue) {
        Write-Output 'Chocolatey is already installed - nothing to do.'
        Set-StepInfo
        return
    }
    Write-Output 'Installing Chocolatey (official install command)...'
    Set-ExecutionPolicy Bypass -Scope Process -Force
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor 3072
    iex ((New-Object System.Net.WebClient).DownloadString('https://community.chocolatey.org/install.ps1'))

    # Refresh PATH for this session so choco is found right away.
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')

    if (-not (Get-Command choco -ErrorAction SilentlyContinue)) {
        Write-Output 'Chocolatey did not become available after the installation.'
        $global:LASTEXITCODE = 1
        return
    }
    Write-Output 'Chocolatey installed. Installing the Chocolatey GUI...'
    choco install chocolateygui -y --no-progress

    # Desktop + taskbar links for the Chocolatey GUI: the package only
    # creates a start menu entry. The updater adds a PUBLIC desktop icon
    # (visible for every account) and pins it to the taskbar of the
    # current account. Windows offers no official pinning API - the
    # 'taskbarpin' shell verb (Windows 10 1803+) is tried, and a clear
    # one-click hint is printed when Windows refuses it.
    try {
        $guiExe = $null
        $wsh = New-Object -ComObject WScript.Shell
        foreach ($menuRoot in @("$env:ProgramData\Microsoft\Windows\Start Menu\Programs",
                                "$env:APPDATA\Microsoft\Windows\Start Menu\Programs")) {
            $smLink = Get-ChildItem -Path $menuRoot -Recurse -Filter '*Chocolatey*GUI*.lnk' -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if ($smLink) {
                $candidate = $wsh.CreateShortcut($smLink.FullName).TargetPath
                if ($candidate -and (Test-Path $candidate)) { $guiExe = $candidate; break }
            }
        }
        if (-not $guiExe -and $env:ChocolateyInstall) {
            $found = Get-ChildItem -Path $env:ChocolateyInstall -Recurse -Filter 'ChocolateyGui.exe' -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if ($found) { $guiExe = $found.FullName }
        }
        if ($guiExe -and (Test-Path $guiExe)) {
            $desktopLink = Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'Chocolatey GUI.lnk'
            $desktop = $wsh.CreateShortcut($desktopLink)
            $desktop.TargetPath = $guiExe
            $desktop.IconLocation = "$guiExe,0"
            $desktop.Description = 'Chocolatey package manager GUI'
            $desktop.Save()
            Write-Output "Desktop link created: $desktopLink"

            $pinned = $false
            try {
                $shellApp = New-Object -ComObject Shell.Application
                $folder = $shellApp.NameSpace((Split-Path $desktopLink))
                if ($folder) {
                    $item = $folder.ParseName((Split-Path $desktopLink -Leaf))
                    if ($item) {
                        $item.InvokeVerb('taskbarpin')
                        Start-Sleep -Milliseconds 500
                        $pinDir = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
                        $pinned = Test-Path (Join-Path $pinDir 'Chocolatey GUI.lnk')
                    }
                }
            } catch { }
            if ($pinned) {
                Write-Output 'Taskbar link created: Chocolatey GUI is pinned to the taskbar.'
            } else {
                Write-Output 'Taskbar: Windows pins per user account - right-click the new desktop icon and choose "Pin to taskbar" (one click).'
            }
        } else {
            Write-Output 'Chocolatey GUI executable not found - desktop and taskbar links were skipped.'
        }
    } catch {
        Write-Output "Chocolatey GUI links skipped: $($_.Exception.Message)"
    }
}

# --- Step 6: Chocolatey - all packages ---------------------------------------
# "Nothing to upgrade" is INFO here as well.
Invoke-OptionalStep 'choco: upgrade all' 'choco' {
    $chocoOut = ''
    choco upgrade all -y --no-progress 2>&1 | ForEach-Object { Write-Output $_; $chocoOut += "$_`n" }
    if ($global:LASTEXITCODE -eq 0 -and ($chocoOut -match 'upgraded 0/' -or $chocoOut -match 'made no changes')) {
        Write-Output 'choco: no packages needed an upgrade (nothing to do).'
        Set-StepInfo
    }
}

# ----------------------------------------------------------------------------
# End of the run: summary + done markers for the window
# ----------------------------------------------------------------------------
Step-Progress 100
Write-Output "@@SUMMARY|$($script:OK)|$($script:FAILED)|$($script:SKIPPED)|$($script:INFO)"
Write-Output "@@DONE|$($script:OK) ok, $($script:FAILED) failed, $($script:SKIPPED) skipped, $($script:INFO) info."

# Errors are intentionally ignored so that the final report is always produced.
exit 0
