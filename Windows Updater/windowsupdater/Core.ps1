# Made with Open Code (AI) for the world
# ============================================================================
# Windows Updater - Core (config, steps, runner, version watch, autostart)
# ============================================================================
# Loaded by WindowsUpdater.ps1 (the launcher). Provides everything except the
# window itself (see Gui.ps1) and the translations (see lang/strings.ps1).
#
# Compatible with Windows PowerShell 5.1 (Windows 10 / 11) and PowerShell 7+.
# ============================================================================

# ----------------------------------------------------------------------------
# Paths. The launcher (WindowsUpdater.ps1) lives in the install root; this
# file lives in <root>\windowsupdater\. User-editable data lives in
# %ProgramData%\WindowsUpdater (all-users install) or in
# %LOCALAPPDATA%\WindowsUpdater (current-user install) so it survives
# program updates; install.ps1 writes the scope marker "install-scope.txt"
# into the install root.
# (The fallbacks make the module usable on non-Windows systems too - they
# are only relevant for automated tests; on Windows the normal values win.)
# ----------------------------------------------------------------------------
if (-not $env:ProgramData) { $env:ProgramData = Join-Path $HOME '.windowsupdater-data' }

$script:AppRoot    = Split-Path -Parent $PSScriptRoot

# Install scope: 'all-users' (default) or 'current-user'. The marker file is
# written by the installer into the INSTALL dir. It is NOT read from
# $script:AppRoot: inside the app SFX the AppRoot is a temp dir that is
# deleted right after the extraction, so a marker there would be volatile.
$script:InstallScope = 'all-users'
$pfInstall = $cuInstall = $null
if ($env:ProgramFiles) { $pfInstall = Join-Path $env:ProgramFiles 'WindowsUpdater' }
if ($env:LOCALAPPDATA) { $cuInstall = Join-Path $env:LOCALAPPDATA 'Programs\WindowsUpdater' }
foreach ($scopeDir in @($cuInstall, $pfInstall)) {
    if (-not $scopeDir) { continue }
    $scopeFile = Join-Path $scopeDir 'install-scope.txt'
    if (Test-Path $scopeFile) {
        $scopeText = ''
        try { $scopeText = (Get-Content $scopeFile -Raw).Trim() } catch { }
        if ($scopeText -eq 'current-user') { $script:InstallScope = 'current-user' }
        break
    }
}
$dataBase = $env:ProgramData
if ($script:InstallScope -eq 'current-user' -and $env:LOCALAPPDATA) { $dataBase = $env:LOCALAPPDATA }

# Launcher for the autostart task: the INSTALLED app EXE if present (the
# SFX runtime path is volatile and would leave a dead boot task behind),
# else the .ps1 launcher next to the module (source tree / script installs).
$script:Launcher = Join-Path $script:AppRoot 'WindowsUpdater.ps1'
if ($script:InstallScope -eq 'current-user' -and $cuInstall) {
    $installedExe = Join-Path $cuInstall 'Windows Updater.exe'
} elseif ($pfInstall) {
    $installedExe = Join-Path $pfInstall 'Windows Updater.exe'
} else {
    $installedExe = $null
}
if ($installedExe -and (Test-Path -LiteralPath $installedExe)) {
    $script:Launcher = $installedExe
}

$script:DataDir    = Join-Path $dataBase 'WindowsUpdater'
$script:ConfigFile = Join-Path $script:DataDir 'config.json'
$script:StepsFile  = Join-Path $script:DataDir 'steps.ps1'
$script:StateFile  = Join-Path $script:DataDir 'state.json'
$script:ReportFile = Join-Path $script:DataDir 'last-report.txt'
$script:DefaultsSteps = Join-Path $script:AppRoot 'defaults\steps.ps1'

$script:TaskName = 'Windows Updater'

# The PowerShell engine used for the child process that runs the steps
# script: the same edition that is running right now.
$script:Engine = if ($PSVersionTable.PSEdition -eq 'Core') {
    if ($IsWindows) { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'pwsh' }
} else {
    Join-Path $PSHOME 'powershell.exe'
}

# ----------------------------------------------------------------------------
# Administrator check (the launcher re-launches itself elevated, so this is
# normally always true once the window is visible).
# ----------------------------------------------------------------------------
function Test-IsAdmin {
    # Non-Windows systems are only relevant for automated tests - treat as
    # elevated so the module stays usable there.
    if ($PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows) { return $true }
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Initialize-DataDir {
    if (-not (Test-Path $script:DataDir)) {
        New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null
    }
}

# ----------------------------------------------------------------------------
# Config (JSON, with defaults for missing keys)
# ----------------------------------------------------------------------------
function Get-Config {
    $cfg = @{
        language        = 'auto'
        autostart       = $false
        autostart_delay = 120
        check_on_start  = $true
        selfupdaters    = @()
    }
    if (Test-Path $script:ConfigFile) {
        try {
            $json = Get-Content -Raw -Encoding UTF8 $script:ConfigFile | ConvertFrom-Json
            foreach ($p in $json.PSObject.Properties) {
                if ($cfg.ContainsKey($p.Name)) { $cfg[$p.Name] = $p.Value }
            }
        } catch { }
    }
    # selfupdaters: software with its OWN update function. Every entry is
    # @{ name = 'display name'; command = 'path or command to open it' }.
    # After an update run the window can open these programs one by one
    # (each opening is confirmed separately) so they can update themselves.
    $clean = @()
    if ($cfg['selfupdaters']) {
        foreach ($e in @($cfg['selfupdaters'])) {
            $name = ''
            $cmd  = ''
            if ($e -is [string]) {
                $name = $e; $cmd = $e
            } elseif ($null -ne $e) {
                $name = [string]$e.name
                $cmd  = [string]$e.command
            }
            if ($name -ne '' -and $cmd -ne '') {
                $clean += @{ name = $name; command = $cmd }
            }
        }
    }
    $cfg['selfupdaters'] = $clean
    $cfg
}

function Save-Config([hashtable]$Config) {
    Initialize-DataDir
    $ordered = [ordered]@{ }
    foreach ($k in @('language', 'autostart', 'autostart_delay', 'check_on_start')) {
        $ordered[$k] = $Config[$k]
    }
    $ordered['selfupdaters'] = @($Config['selfupdaters'])
    $json = $ordered | ConvertTo-Json
    [IO.File]::WriteAllText($script:ConfigFile, $json, (New-Object Text.UTF8Encoding($false)))
}

# ----------------------------------------------------------------------------
# Steps script: seed from defaults, read, validate (PowerShell parser)
# ----------------------------------------------------------------------------
function Ensure-Steps {
    Initialize-DataDir
    if (-not (Test-Path $script:StepsFile)) {
        Copy-Item $script:DefaultsSteps $script:StepsFile -Force
    }
    return $script:StepsFile
}

function Read-Steps {
    $path = Ensure-Steps
    try { return [IO.File]::ReadAllText($path) } catch { return '' }
}

function Test-StepsSyntax([string]$Text, [string]$Path = '') {
    $target = $Path
    $temp = $null
    if ($Text -ne '') {
        $temp = [IO.Path]::GetTempFileName()
        [IO.File]::WriteAllText($temp, $Text)
        $target = $temp
    } elseif ($target -eq '') {
        $target = Ensure-Steps
    }
    $tokens = $null; $errors = $null
    try {
        [void][System.Management.Automation.Language.Parser]::ParseFile($target, [ref]$tokens, [ref]$errors)
    } catch {
        if ($temp) { Remove-Item $temp -ErrorAction SilentlyContinue }
        return @{ Ok = $false; Message = "Parser error: $($_.Exception.Message)" }
    }
    $msg = ''
    if ($errors -and $errors.Count -gt 0) {
        $msg = ($errors | Select-Object -First 5 | ForEach-Object { $_.Message }) -join ' '
    }
    if ($temp) { Remove-Item $temp -ErrorAction SilentlyContinue }
    return @{ Ok = ($errors.Count -eq 0); Message = $msg }
}

# ----------------------------------------------------------------------------
# Manual downloads: read ONLY the "#region MANUAL DOWNLOADS" section of the
# steps script (folder + watch list) without running any update step.
# The section is dot-sourced inside this function scope, so it may ONLY
# contain the two variables - no step code (step code lives below it).
# ----------------------------------------------------------------------------
function Get-ManualDownloads {
    $text = Read-Steps
    $result = @{ Folder = ''; Entries = @(); Valid = $false; Error = '' }
    if ($text -notmatch '(?s)#region\s+MANUAL DOWNLOADS.*?#endregion') {
        $result.Error = 'MANUAL DOWNLOADS region not found in the steps script.'
        return $result
    }
    $section = $Matches[0]
    $DownloadFolder = ''
    $Downloads = $null
    try {
        . ([scriptblock]::Create($section))
        $result.Folder = [string]$DownloadFolder
        if ($null -ne $Downloads) {
            foreach ($e in @($Downloads)) {
                $e = [string]$e
                if ($e -eq '') { continue }
                $i = $e.IndexOf('|')
                if ($i -lt 1) {
                    $result.Error = "Invalid entry (expected Name|URL): $e"
                    continue
                }
                $result.Entries += ,@{ Name = $e.Substring(0, $i).Trim(); Url = $e.Substring($i + 1).Trim() }
            }
        }
        $result.Valid = $true
    } catch {
        $result.Error = $_.Exception.Message
    }
    return $result
}

# ----------------------------------------------------------------------------
# Version watch for the manual download list.
# A "stamp" is a server-side change indicator for one download link:
# Last-Modified header, else ETag, else final URL + Content-Length.
# The stamps are stored in state.json. On the first check the current stamps
# are saved as the baseline (no notification on the very first run); after
# that, every stamp change means "new version available".
# ----------------------------------------------------------------------------
function Initialize-Http {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch { }
    $ProgressPreference = 'SilentlyContinue'
}

function Get-HttpStamp([string]$Url) {
    $r = @{ Stamp = ''; Ok = $false; Unsupported = $false }
    try {
        $req = [Net.HttpWebRequest]::Create($Url)
        $req.Method = 'HEAD'
        $req.Timeout = 20000
        $req.ReadWriteTimeout = 20000
        $req.UserAgent = 'Mozilla/5.0 (compatible; WindowsUpdater/1.0)'
        $req.AllowAutoRedirect = $true
        $resp = $req.GetResponse()
        try {
            $lm = $resp.Headers['Last-Modified']
            if ($lm) { $r.Stamp = "LM:$lm"; $r.Ok = $true; return $r }
            $et = $resp.Headers['ETag']
            if ($et) { $r.Stamp = "ET:$et"; $r.Ok = $true; return $r }
            $cl = $resp.Headers['Content-Length']
            if ($cl) { $r.Stamp = "CL:$($resp.ResponseUri.AbsoluteUri)|$cl"; $r.Ok = $true; return $r }
            $r.Unsupported = $true
        } finally { $resp.Close() }
    } catch [Net.WebException] {
        # Some servers reject HEAD requests. Fall back to a tiny ranged GET.
        try {
            $req2 = [Net.HttpWebRequest]::Create($Url)
            $req2.Method = 'GET'
            $req2.AddRange(0, 0)
            $req2.Timeout = 20000
            $req2.ReadWriteTimeout = 20000
            $req2.UserAgent = 'Mozilla/5.0 (compatible; WindowsUpdater/1.0)'
            $req2.AllowAutoRedirect = $true
            $resp2 = $req2.GetResponse()
            try {
                $lm = $resp2.Headers['Last-Modified']
                if ($lm) { $r.Stamp = "LM:$lm"; $r.Ok = $true; return $r }
                $et = $resp2.Headers['ETag']
                if ($et) { $r.Stamp = "ET:$et"; $r.Ok = $true; return $r }
                $r.Unsupported = $true
            } finally { $resp2.Close() }
        } catch {
            $r.Ok = $false
        }
    } catch {
        $r.Ok = $false
    }
    return $r
}

function Get-State {
    $state = @{ Entries = @{} }
    if (Test-Path $script:StateFile) {
        try {
            $json = Get-Content -Raw -Encoding UTF8 $script:StateFile | ConvertFrom-Json
            if ($json.Entries) {
                foreach ($p in $json.Entries.PSObject.Properties) {
                    $state.Entries[$p.Name] = [string]$p.Value
                }
            }
        } catch { }
    }
    return $state
}

function Save-State([hashtable]$State) {
    Initialize-DataDir
    $json = @{ Entries = $State.Entries } | ConvertTo-Json
    [IO.File]::WriteAllText($script:StateFile, $json, (New-Object Text.UTF8Encoding($false)))
}

# Returns a report about the manual download list:
#   New        = entries whose stamp changed since the last check
#   Baseline   = $true when this was the very first check (stamps saved)
#   Failed     = entries whose link could not be checked
#   Unsupported= entries whose server offers no change indicator at all
#   Stamps     = the new stamp per URL (used when downloading)
function Test-NewVersions {
    $list = Get-ManualDownloads
    if (-not $list.Valid) {
        return @{ Error = $list.Error; New = @(); Failed = @(); Unsupported = @(); Baseline = $false; Folder = ''; Stamps = @{} }
    }
    $state = Get-State
    $report = @{ Error = ''; New = @(); Failed = @(); Unsupported = @(); Baseline = $false; Folder = $list.Folder; Stamps = @{} }
    $anyKnown = ($state.Entries.Count -gt 0)
    $changed = $false
    foreach ($e in $list.Entries) {
        $s = Get-HttpStamp $e.Url
        if (-not $s.Ok -and $s.Unsupported) {
            $report.Unsupported += $e.Name
            continue
        }
        if (-not $s.Ok) {
            $report.Failed += $e.Name
            continue
        }
        $report.Stamps[$e.Url] = $s.Stamp
        $known = $null
        if ($state.Entries.ContainsKey($e.Url)) { $known = $state.Entries[$e.Url] }
        if ($null -eq $known) {
            # first time we see this URL: baseline, no notification
            $state.Entries[$e.Url] = $s.Stamp
            $changed = $true
        } elseif ($known -ne $s.Stamp) {
            $report.New += $e.Name
            # do NOT update the stored stamp here - that happens after a
            # successful download, so the entry stays "new" until fetched
        }
    }
    # remove stamps of URLs that no longer exist in the list
    $urls = @($list.Entries | ForEach-Object { $_.Url })
    foreach ($k in @($state.Entries.Keys)) {
        if ($urls -notcontains $k) {
            $state.Entries.Remove($k)
            $changed = $true
        }
    }
    if (-not $anyKnown -and $list.Entries.Count -gt 0) { $report.Baseline = $true }
    if ($changed) { Save-State $state }
    return $report
}

# ----------------------------------------------------------------------------
# Download all "new version" entries (or explicit entries) into the folder
# from the steps script. Updates the stored stamps after each success.
# ----------------------------------------------------------------------------
function Get-FileNameFromUrl([string]$Url, [string]$FallbackName) {
    $u = $Url
    $i = $u.IndexOf('?')
    if ($i -ge 0) { $u = $u.Substring(0, $i) }
    $name = [IO.Path]::GetFileName($u)
    if (-not $name) {
        $name = $FallbackName
        foreach ($c in [IO.Path]::GetInvalidFileNameChars()) { $name = $name.Replace($c, '_') }
        if (-not $name.EndsWith('.bin')) { $name = "$name.bin" }
    }
    return $name
}

function Invoke-DownloadNew([string[]]$Names) {
    $list = Get-ManualDownloads
    $result = @{ Ok = 0; Failed = 0; Folder = $list.Folder; Details = @(); Error = '' }
    if (-not $list.Valid) { $result.Error = $list.Error; return $result }
    if (@($list.Entries).Count -eq 0) { return $result }
    $state = Get-State
    $select = @()
    if ($Names -and $Names.Count -gt 0) {
        $select = @($list.Entries | Where-Object { $Names -contains $_.Name })
    } else {
        $select = @($list.Entries)
    }
    if ($select.Count -eq 0) { return $result }
    if (-not (Test-Path $list.Folder)) {
        try { New-Item -ItemType Directory -Path $list.Folder -Force | Out-Null } catch {
            $result.Error = "Cannot create the download folder: $($_.Exception.Message)"
            return $result
        }
    }
    foreach ($e in $select) {
        $file = Join-Path $list.Folder (Get-FileNameFromUrl $e.Url $e.Name)
        try {
            Invoke-WebRequest -Uri $e.Url -OutFile $file -UseBasicParsing -UserAgent 'Mozilla/5.0 (compatible; WindowsUpdater/1.0)'
            $result.Ok++
            $result.Details += "OK: $($e.Name) -> $file"
            $s = Get-HttpStamp $e.Url
            if ($s.Ok) { $state.Entries[$e.Url] = $s.Stamp }
        } catch {
            $result.Failed++
            $result.Details += "FAILED: $($e.Name) - $($_.Exception.Message)"
        }
    }
    Save-State $state
    return $result
}

# ----------------------------------------------------------------------------
# Update runner. Starts the steps script as a child process; its output is
# written to two temp files (stdout / stderr) which the window tails with a
# timer, so the UI never blocks. @@ marker lines drive the progress bar.
# ----------------------------------------------------------------------------
function ConvertTo-Marker([string]$Line) {
    if (-not $Line.StartsWith('@@')) { return $null }
    $parts = $Line.Substring(2).Split([char]'|')
    $kind = $parts[0]
    switch ($kind) {
        'TOTAL'      { if ($parts.Count -ge 2) { return @{ Kind = 'total'; Value = [int]$parts[1] } } }
        'STEP_BEGIN' { if ($parts.Count -ge 2) { return @{ Kind = 'step_begin'; Name = $parts[1] } } }
        'STEP_END'   { if ($parts.Count -ge 3) { return @{ Kind = 'step_end'; Name = $parts[1]; Status = $parts[2] } } }
        'PROGRESS'   { if ($parts.Count -ge 2) { return @{ Kind = 'progress'; Value = [int]$parts[1] } } }
        'NOTE'       { if ($parts.Count -ge 2) { return @{ Kind = 'note'; Text = $parts[1] } } }
        'SUMMARY'    {
            # ok|failed|skipped|info - the info part is optional (older scripts).
            if ($parts.Count -ge 4) {
                return @{
                    Kind    = 'summary'
                    Ok      = [int]$parts[1]
                    Failed  = [int]$parts[2]
                    Skipped = [int]$parts[3]
                    Info    = if ($parts.Count -ge 5) { [int]$parts[4] } else { 0 }
                }
            }
        }
        'DONE'       { if ($parts.Count -ge 2) { return @{ Kind = 'done_text'; Text = $parts[1] } } }
    }
    return $null
}

function Start-UpdateRun {
    $path = Ensure-Steps
    $out = [IO.Path]::GetTempFileName()
    $err = [IO.Path]::GetTempFileName()
    if ($env:ComSpec) {
        # Windows: cmd.exe takes care of the output redirection to the files.
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $env:ComSpec
        $psi.Arguments = "/d /c `"$($script:Engine)`" -NoProfile -ExecutionPolicy Bypass -File `"$path`" >`"$out`" 2>`"$err`""
    } else {
        # Non-Windows (automated tests): bash takes over the redirection.
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = 'bash'
        $psi.Arguments = "-c ""`"$($script:Engine)`" -NoProfile -File '$path' >'$out' 2>'$err'"""
    }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = $script:DataDir
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
    } catch {
        Remove-Item $out, $err -ErrorAction SilentlyContinue
        return @{ Ok = $false; Message = $_.Exception.Message }
    }
    return @{
        Ok = $true
        Process = $proc
        OutFile = $out
        ErrFile = $err
        OutPos = 0
        ErrPos = 0
        OutPending = ''
        ErrPending = ''
    }
}

# Read all NEW complete lines from one temp file since the last call.
function Read-NewLines([hashtable]$Run, [string]$Which) {
    $file = $Run."${Which}File"
    $pos = $Run."${Which}Pos"
    $pending = $Run."${Which}Pending"
    $lines = @()
    if (-not (Test-Path $file)) { return ,@() }
    try {
        $fs = [IO.File]::Open($file, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            if ($fs.Length -gt $pos) {
                $fs.Seek($pos, [IO.SeekOrigin]::Begin) | Out-Null
                $buf = New-Object byte[] ($fs.Length - $pos)
                $read = $fs.Read($buf, 0, $buf.Length)
                $text = [Text.Encoding]::UTF8.GetString($buf, 0, $read)
                $pos += $read
                $text = $pending + $text
                $nl = [Environment]::NewLine
                $parts = $text -split "`r`n|`n|`r"
                if ($text.EndsWith("`n") -or $text.EndsWith("`r")) {
                    $pending = ''
                } else {
                    $pending = $parts[$parts.Count - 1]
                    if ($parts.Count -gt 1) { $parts = $parts[0..($parts.Count - 2)] } else { $parts = @() }
                }
                foreach ($p in $parts) { if ($p -ne '') { $lines += $p } }
            }
        } finally { $fs.Close() }
    } catch { }
    $Run."${Which}Pos" = $pos
    $Run."${Which}Pending" = $pending
    return $lines
}

function Stop-UpdateRun([hashtable]$Run) {
    if ($Run.Process -and -not $Run.Process.HasExited) {
        # PS 5.1 trap: taskkill stderr would TERMINATE the script under
        # $ErrorActionPreference 'Stop' - relax it around the call.
        $prev = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        taskkill /PID $Run.Process.Id /T /F 2>$null | Out-Null
        $ErrorActionPreference = $prev
        try { $Run.Process.WaitForExit(5000) | Out-Null } catch { }
    }
}

function Complete-UpdateRun([hashtable]$Run) {
    Remove-Item $Run.OutFile, $Run.ErrFile -ErrorAction SilentlyContinue
}

# ----------------------------------------------------------------------------
# Autostart via Task Scheduler. The task starts the launcher at logon with
# a delay (default 2 minutes) and with highest rights, so the autostart does
# not show a UAC prompt. Manually starting the program still asks for
# administrator rights every time (see WindowsUpdater.ps1).
# ----------------------------------------------------------------------------
function Get-AutostartState {
    # PS 5.1 trap: a native command writing to stderr TERMINATES the script
    # under $ErrorActionPreference 'Stop' (a missing task is normal here),
    # so the preference is relaxed for the query.
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $null = schtasks /Query /TN $script:TaskName 2>$null
    $ErrorActionPreference = $prev
    return ($LASTEXITCODE -eq 0)
}

function Set-Autostart([bool]$Enable, [int]$DelaySeconds = 120) {
    if ($Enable) {
        if ($DelaySeconds -lt 30) { $DelaySeconds = 30 }
        if ($DelaySeconds -gt 36000) { $DelaySeconds = 36000 }
        $mm = [int][Math]::Floor($DelaySeconds / 60)
        $ss = $DelaySeconds % 60
        $delay = '{0:d4}:{1:d2}' -f $mm, $ss
        if ($script:Launcher -like '*.ps1') {
            $target = 'powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f $script:Launcher
        } else {
            # Installed app EXE (SFX): launch it directly.
            $target = '"{0}"' -f $script:Launcher
        }
        # PS 5.1 trap: schtasks stderr would TERMINATE the script under
        # $ErrorActionPreference 'Stop' - relax it around the calls.
        $prev = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $null = schtasks /Create /F /TN $script:TaskName /TR "$target" /SC ONLOGON /RL HIGHEST /DELAY $delay 2>$null
        $ErrorActionPreference = $prev
        return ($LASTEXITCODE -eq 0)
    } else {
        if (Get-AutostartState) {
            $prev = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            $null = schtasks /Delete /F /TN $script:TaskName 2>$null
            $ErrorActionPreference = $prev
        }
        return $true
    }
}

# ----------------------------------------------------------------------------
# Final report file (always written after a run, also shown in the window)
# ----------------------------------------------------------------------------
function Save-FinalReport([string]$ReportText) {
    Initialize-DataDir
    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $text = "Windows Updater - final report - $stamp$([Environment]::NewLine)$([Environment]::NewLine)$ReportText$([Environment]::NewLine)"
    try { [IO.File]::WriteAllText($script:ReportFile, $text, (New-Object Text.UTF8Encoding($false))) } catch { }
}

# ----------------------------------------------------------------------------
# Identify software sources: which programs come from WHERE?
#   - System software: Windows updates installed via Windows Update (KBs)
#   - Via winget:      packages installed from the winget source
#   - Via Chocolatey:  packages installed through Chocolatey
#   - Other sources:   everything else (installed by hand, vendor setups,
#                      MSI installers, Store apps, ...)
# Used by the "Identify software sources" button in the window. Runs in the
# background runspace; returns a hashtable with one text list per group.
# ----------------------------------------------------------------------------
function Get-SoftwareSources {
    $result = @{
        System = @(); Winget = @(); Choco = @(); Other = @()
        Error  = ''
    }

    # --- Windows updates (system software via system update) ------------------
    try {
        $hotfixes = @(Get-HotFix -ErrorAction Stop | Sort-Object -Property InstalledOn -Descending)
        foreach ($h in $hotfixes) {
            $when = ''
            try { $when = ([datetime]$h.InstalledOn).ToString('yyyy-MM-dd') } catch { }
            $result.System += ('{0}    {1}' -f $h.HotFixID, $when)
        }
    } catch {
        $result.Error = 'Get-HotFix: ' + $_.Exception.Message
    }

    # --- winget (source: winget) ----------------------------------------------
    $wingetNames = @{}
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        try {
            $out = @(winget list --source winget --accept-source-agreements 2>$null)
            $started = $false
            foreach ($line in $out) {
                if (-not $started) {
                    if ($line -match '^[-\s]+$' -or $line -match '^Name\s+Id\s+Version') { $started = $true; continue }
                    continue
                }
                if ([string]::IsNullOrWhiteSpace($line)) { continue }
                $result.Winget += ($line.Trim() -replace '\s{2,}', ' | ')
                $name = ($line.Trim() -split '\s{2,}')[0]
                $wingetNames[$name.ToLower()] = $true
            }
        } catch { }
    }

    # --- Chocolatey ------------------------------------------------------------
    $chocoNames = @{}
    if (Get-Command choco -ErrorAction SilentlyContinue) {
        try {
            $out = @(choco list -r 2>$null)
            foreach ($line in $out) {
                if ([string]::IsNullOrWhiteSpace($line)) { continue }
                $parts = $line -split '\|'
                if ($parts.Count -ge 2) {
                    $result.Choco += ('{0} | {1}' -f $parts[0].Trim(), $parts[1].Trim())
                    $chocoNames[$parts[0].Trim().ToLower()] = $true
                }
            }
        } catch { }
    }

    # --- Everything else: registry uninstall entries ---------------------------
    # All installed programs (from the "uninstall" registry keys) that were
    # NOT found in the winget or Chocolatey lists above.
    try {
        $paths = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )
        $entries = @(Get-ItemProperty -Path $paths -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -and -not $_.SystemComponent } |
            Sort-Object -Property DisplayName)
        foreach ($e in $entries) {
            $name = [string]$e.DisplayName
            if ($wingetNames.ContainsKey($name.ToLower())) { continue }
            if ($chocoNames.ContainsKey($name.ToLower())) { continue }
            $ver = [string]$e.DisplayVersion
            $result.Other += ('{0}{1}' -f $name, $(if ($ver) { ' | ' + $ver } else { '' }))
        }
    } catch {
        if ($result.Error) { $result.Error += '; ' } 
        $result.Error += 'registry: ' + $_.Exception.Message
    }

    return $result
}
