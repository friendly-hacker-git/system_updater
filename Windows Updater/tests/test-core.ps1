# Made with Open Code (AI) for the world
# ============================================================================
# Windows Updater - test suite for the core module
# ============================================================================
# Runs on Linux/macOS (pwsh) and Windows. GUI and schtasks parts are not
# covered here (they need Windows). Start with:
#     pwsh -NoProfile -File tests/test-core.ps1
# ============================================================================

$ErrorActionPreference = 'Stop'

# Isolated data dir for this test run (set BEFORE dot-sourcing Core.ps1)
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ("wutest-" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
$env:ProgramData = $testRoot

. (Join-Path $PSScriptRoot '..' 'windowsupdater' 'Core.ps1')
. (Join-Path $PSScriptRoot '..' 'windowsupdater' 'lang' 'strings.ps1')

$script:Passed = 0
$script:Failed = 0
function Assert([string]$Name, [object]$Condition) {
    if ($Condition) { $script:Passed++; Write-Output "PASS  $Name" }
    else { $script:Failed++; Write-Output "FAIL  $Name" }
}

# ==============================================================================
# 1. steps script: default syntax + validation
# ==============================================================================
$defaultText = [IO.File]::ReadAllText((Join-Path $script:AppRoot 'defaults' 'steps.ps1'))
$syntax = Test-StepsSyntax -Text $defaultText
Assert 'default steps script parses without errors' $syntax.Ok
Assert 'default steps syntax error message is empty' ($syntax.Message -eq '')

$bad = Test-StepsSyntax -Text 'function Broken( {'
Assert 'broken steps script is rejected' (-not $bad.Ok)

$null = Ensure-Steps
Assert 'Ensure-Steps seeds the steps file' (Test-Path $script:StepsFile)
Assert 'Read-Steps returns the seeded content' ((Read-Steps).Contains('MANUAL DOWNLOADS'))

# ==============================================================================
# 2. manual downloads region: parsing
# ==============================================================================
$list = Get-ManualDownloads
Assert 'region is found and valid' $list.Valid
Assert 'default download folder points to WindowsUpdater' ($list.Folder -like '*WindowsUpdater*')
Assert 'default watch list is empty' (@($list.Entries).Count -eq 0)

$custom = @'
#region MANUAL DOWNLOADS
$DownloadFolder = "TESTFOLDER"
$Downloads = @(
    "First Tool|http://127.0.0.1:1/a.exe",
    "Second Tool|http://127.0.0.1:2/b.php?v=2",
    "NoSeparator"
)
#endregion
'@
[IO.File]::WriteAllText($script:StepsFile, $custom)
$list2 = Get-ManualDownloads
Assert 'custom folder is read' ($list2.Folder -eq 'TESTFOLDER')
Assert 'two valid entries are read' (@($list2.Entries).Count -eq 2)
Assert 'entry names are split correctly' ($list2.Entries[0].Name -eq 'First Tool' -and $list2.Entries[1].Name -eq 'Second Tool')
Assert 'entry without | is reported as invalid' ($list2.Error -like '*NoSeparator*')

# ==============================================================================
# 3. marker parsing
# ==============================================================================
$m = ConvertTo-Marker '@@STEP_BEGIN|winget: upgrade all'
Assert 'STEP_BEGIN marker' ($m.Kind -eq 'step_begin' -and $m.Name -eq 'winget: upgrade all')
$m = ConvertTo-Marker '@@STEP_END|winget: upgrade all|ok'
Assert 'STEP_END marker' ($m.Kind -eq 'step_end' -and $m.Status -eq 'ok')
$m = ConvertTo-Marker '@@PROGRESS|50'
Assert 'PROGRESS marker' ($m.Kind -eq 'progress' -and $m.Value -eq 50)
$m = ConvertTo-Marker '@@NOTE|something failed'
Assert 'NOTE marker' ($m.Kind -eq 'note' -and $m.Text -eq 'something failed')
$m = ConvertTo-Marker '@@SUMMARY|2|1|0|3'
Assert 'SUMMARY marker (with info)' ($m.Kind -eq 'summary' -and $m.Ok -eq 2 -and $m.Failed -eq 1 -and $m.Skipped -eq 0 -and $m.Info -eq 3)
$m = ConvertTo-Marker '@@SUMMARY|2|1|0'
Assert 'SUMMARY marker (older form stays compatible)' ($m.Kind -eq 'summary' -and $m.Info -eq 0)
$m = ConvertTo-Marker '@@DONE|3 ok, 0 failed, 0 skipped.'
Assert 'DONE marker' ($m.Kind -eq 'done_text' -and $m.Text -like '*ok*')
Assert 'plain output is not a marker' ($null -eq (ConvertTo-Marker 'winget 1.7 installed'))
Assert 'garbage marker is ignored' ($null -eq (ConvertTo-Marker '@@WHAT|x'))

# ==============================================================================
# 4. filename derivation
# ==============================================================================
Assert 'filename from plain URL' ((Get-FileNameFromUrl 'https://example.com/Setup.exe' 'x') -eq 'Setup.exe')
Assert 'query string is stripped' ((Get-FileNameFromUrl 'https://example.com/Setup.exe?token=abc' 'x') -eq 'Setup.exe')
Assert 'fallback name is sanitized' ((Get-FileNameFromUrl 'https://example.com/' 'My Tool') -eq 'My Tool.bin')

# ==============================================================================
# 5. config roundtrip
# ==============================================================================
$cfg = Get-Config
$cfg['autostart'] = $true
$cfg['autostart_delay'] = 300
Save-Config $cfg
$cfg2 = Get-Config
Assert 'config values survive save/load' ($cfg2['autostart'] -eq $true -and $cfg2['autostart_delay'] -eq 300)
Assert 'config defaults for missing keys' ($cfg2['check_on_start'] -eq $true)

# ==============================================================================
# 6. version watch + download against a local HTTP server
# ==============================================================================
$httpRoot = Join-Path $testRoot 'http'
New-Item -ItemType Directory -Path $httpRoot -Force | Out-Null
Set-Content -Path (Join-Path $httpRoot 'tool.exe') -Value 'version-1'
$dlFolder = Join-Path $testRoot 'downloads'

$serve = Start-Process -FilePath 'python3' -ArgumentList @('-m', 'http.server', '8137', '--bind', '127.0.0.1', '--directory', $httpRoot) -PassThru -RedirectStandardOutput (Join-Path $testRoot 'http-out.log') -RedirectStandardError (Join-Path $testRoot 'http-err.log')
Start-Sleep -Seconds 1

try {
    # watch list with the local file
    $watch = @"
#region MANUAL DOWNLOADS
`$DownloadFolder = "$dlFolder"
`$Downloads = @(
    "Local Tool|http://127.0.0.1:8137/tool.exe"
)
#endregion
"@
    [IO.File]::WriteAllText($script:StepsFile, $watch)
    Initialize-Http

    $r1 = Test-NewVersions
    Assert 'first check is the baseline (no notification)' ($r1.Baseline -eq $true -and @($r1.New).Count -eq 0)

    # "new version": change the file content and its modification time
    Set-Content -Path (Join-Path $httpRoot 'tool.exe') -Value 'version-2-more-bytes'
    (Get-Item (Join-Path $httpRoot 'tool.exe')).LastWriteTime = (Get-Date).AddHours(2)

    $r2 = Test-NewVersions
    Assert 'stamp change is detected as new version' (@($r2.New) -contains 'Local Tool')

    # download the new version
    $d = Invoke-DownloadNew @('Local Tool')
    Assert 'download reports one success' ($d.Ok -eq 1 -and $d.Failed -eq 0)
    Assert 'downloaded file exists in the folder' (Test-Path (Join-Path $dlFolder 'tool.exe'))
    Assert 'downloaded file has the new content' ((Get-Content -Raw (Join-Path $dlFolder 'tool.exe')) -like '*version-2*')

    # after the download the entry is no longer "new"
    $r3 = Test-NewVersions
    Assert 'downloaded entry is no longer reported as new' (@($r3.New).Count -eq 0)

    # removed URLs disappear from the state
    $empty = @"
#region MANUAL DOWNLOADS
`$DownloadFolder = "$dlFolder"
`$Downloads = @()
#endregion
"@
    [IO.File]::WriteAllText($script:StepsFile, $empty)
    $null = Test-NewVersions
    $state = Get-State
    Assert 'removed entries disappear from the state file' ($state.Entries.Count -eq 0)
} finally {
    Stop-Process -Id $serve.Id -Force -ErrorAction SilentlyContinue
}

# ==============================================================================
# 7. update runner end-to-end (child process + marker protocol + tailing)
# ==============================================================================
# restore the default steps script for the run
[IO.File]::WriteAllText($script:StepsFile, $defaultText)

$run = Start-UpdateRun
Assert 'update run starts' $run.Ok
if ($run.Ok) {
    $lines = @()
    $errLines = @()
    $deadline = (Get-Date).AddSeconds(120)
    while (-not $run.Process.HasExited -and (Get-Date) -lt $deadline) {
        $lines += @(Read-NewLines $run 'Out')
        $errLines += @(Read-NewLines $run 'Err')
        Start-Sleep -Milliseconds 150
    }
    # drain the rest
    Start-Sleep -Milliseconds 400
    $lines += @(Read-NewLines $run 'Out')
    $errLines += @(Read-NewLines $run 'Err')

    $begins = @($lines | ForEach-Object { ConvertTo-Marker $_ } | Where-Object { $_ -and $_.Kind -eq 'step_begin' })
    $ends   = @($lines | ForEach-Object { ConvertTo-Marker $_ } | Where-Object { $_ -and $_.Kind -eq 'step_end' })
    $sum    = $lines | ForEach-Object { ConvertTo-Marker $_ } | Where-Object { $_ -and $_.Kind -eq 'summary' } | Select-Object -First 1
    $done   = $lines | ForEach-Object { ConvertTo-Marker $_ } | Where-Object { $_ -and $_.Kind -eq 'done_text' } | Select-Object -First 1

    Assert 'four steps announce themselves' ($begins.Count -eq 4)
    Assert 'four steps report an end status' ($ends.Count -eq 4)
    Assert 'summary marker arrives' ($null -ne $sum)
    Assert 'summary counts match the step ends' ($sum.Ok + $sum.Failed + $sum.Skipped + $sum.Info -eq 4)
    Assert 'done marker arrives' ($null -ne $done -and $done.Text -like '*ok*')
    Assert 'progress values arrive' (($lines | Where-Object { $_ -like '@@PROGRESS|*' }).Count -ge 4)
    Assert 'winget/choco are skipped when missing' (($ends | Where-Object { $_.Status -eq 'skipped' }).Count -ge 2)
    Assert 'neutral outcome is INFO (Windows update step off-Windows)' (($ends | Where-Object { $_.Status -eq 'info' }).Count -ge 1)
    Assert 'summary carries the info counter' ($sum.Info -ge 1)
    Assert 'no line is read twice' (($lines | Group-Object | Where-Object { $_.Name -notlike '@@*' -and $_.Count -gt 1 }).Count -eq 0)

    Complete-UpdateRun $run
    Assert 'temp output files are cleaned up' ((-not (Test-Path $run.OutFile)) -and (-not (Test-Path $run.ErrFile)))
}

# ==============================================================================
# 8. report file
# ==============================================================================
Save-FinalReport 'line 1'
Assert 'final report file is written' ((Get-Content -Raw $script:ReportFile) -like '*line 1*')

# ==============================================================================
# 9. language tables
# ==============================================================================
$enTable = $script:LanguageTables[$script:FallbackLanguage]
$keyCount = $enTable.Keys.Count
Assert 'fallback language has all 40 strings' ($keyCount -eq 40)

$badLangs = @()
$badPlaceholders = @()
foreach ($lang in $script:LanguageTables.Keys) {
    $s = Get-Strings $lang
    # merged table must be complete for every language
    foreach ($k in $enTable.Keys) {
        if (-not $s.Table.ContainsKey($k) -or [string]::IsNullOrEmpty([string]$s.Table[$k])) { $badLangs += "$lang missing $k" }
    }
    # placeholders from English must survive in every translation
    foreach ($k in $enTable.Keys) {
        $enPh = [regex]::Matches([string]$enTable[$k], '\{\d\}')
        if ($enPh.Count -gt 0) {
            $mine = [string]$s.Table[$k]
            foreach ($ph in $enPh) {
                if ($mine -notlike "*$($ph.Value)*") { $badPlaceholders += "$lang $k lacks $($ph.Value)" }
            }
        }
    }
}
Assert "all $($script:LanguageTables.Count) languages merge to a complete table" ($badLangs.Count -eq 0)
if ($badLangs.Count -gt 0) { Write-Output "      -> $($badLangs[0..([Math]::Min(4, $badLangs.Count-1))] -join '; ')" }
Assert 'all translations keep their {0}/{1}/{2} placeholders' ($badPlaceholders.Count -eq 0)
if ($badPlaceholders.Count -gt 0) { Write-Output "      -> $($badPlaceholders[0..([Math]::Min(4, $badPlaceholders.Count-1))] -join '; ')" }

$sAuto = Get-Strings 'auto'
Assert 'auto resolves to some language' ($sAuto.Language -ne '')
$sXX = Get-Strings 'xx-XX'
Assert 'unknown language falls back to English' ($sXX.Language -eq 'en-US')
$sDe = Get-Strings 'de'
Assert 'short code de resolves to de-DE' ($sDe.Language -eq 'de-DE')

# ==============================================================================
# cleanup + summary
# ==============================================================================
Remove-Item $testRoot -Recurse -Force -ErrorAction SilentlyContinue

Write-Output ''
Write-Output "Result: $script:Passed passed, $script:Failed failed"
if ($script:Failed -gt 0) { exit 1 } else { exit 0 }
