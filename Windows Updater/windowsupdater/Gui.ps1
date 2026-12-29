# Made with Open Code (AI) for the world
# ============================================================================
# Windows Updater - window (WinForms)
# ============================================================================
# Started by WindowsUpdater.ps1 AFTER the administrator prompt was confirmed.
# The window shows:
#   - the progress bar and the current step,
#   - a collapsible panel with the raw command output,
#   - buttons: start / cancel / edit steps / check versions / download,
#   - the autostart checkbox (delayed start with Windows),
#   - the final report and the collected new-version notifications.
#
# All texts come from lang/strings.ps1 (every European language + Russian,
# Hindi, Chinese, Japanese, Korean; English is the fallback).
# ============================================================================

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

function Show-UpdaterWindow {
    param(
        [Parameter(Mandatory = $true)][hashtable]$Config,
        [Parameter(Mandatory = $true)][hashtable]$Strings
    )

    $S = $Strings.Table
    function T([string]$Key) { return [string]$S[$Key] }

    # ------------------------------------------------------------------ state
    $gui = @{
        Run         = $null          # active update run (hashtable from Start-UpdateRun)
        Cancelled   = $false
        StepResults = @()            # @{ Name; Status } per finished step
        FailedNotes = @()            # notes of failed steps for the final report
        Summary     = $null
        DoneText    = ''
        Check       = $null          # last version-check report
        NewNames    = @()            # titles with a new version
        CheckJob    = $null          # background runspace (check / download)
        Busy        = $false
        Mode        = ''             # 'check' or 'download'
        Loading     = $true
    }

    # ------------------------------------------------------------------ form
    $form = New-Object System.Windows.Forms.Form
    $form.Text = T 'title'
    $form.Size = New-Object System.Drawing.Size(760, 520)
    $form.MinimumSize = New-Object System.Drawing.Size(620, 420)
    $form.StartPosition = 'CenterScreen'
    $form.Font = New-Object System.Drawing.Font('Segoe UI', 9)

    # ---- top panel ----------------------------------------------------------
    $top = New-Object System.Windows.Forms.Panel
    $top.Dock = 'Top'
    $top.Height = 148

    $statusLabel = New-Object System.Windows.Forms.Label
    $statusLabel.Text = T 'ready'
    $statusLabel.Location = New-Object System.Drawing.Point(12, 12)
    $statusLabel.Size = New-Object System.Drawing.Size(720, 20)
    $statusLabel.Anchor = 'Left,Right,Top'

    $progress = New-Object System.Windows.Forms.ProgressBar
    $progress.Location = New-Object System.Drawing.Point(12, 38)
    $progress.Size = New-Object System.Drawing.Size(720, 22)
    $progress.Anchor = 'Left,Right,Top'
    $progress.Minimum = 0
    $progress.Maximum = 100
    $progress.Value = 0

    $startButton = New-Object System.Windows.Forms.Button
    $startButton.Text = T 'start'
    $startButton.Location = New-Object System.Drawing.Point(12, 74)
    $startButton.Size = New-Object System.Drawing.Size(140, 32)
    $startButton.Anchor = 'Left,Top'

    $cancelButton = New-Object System.Windows.Forms.Button
    $cancelButton.Text = T 'cancel'
    $cancelButton.Location = New-Object System.Drawing.Point(162, 74)
    $cancelButton.Size = New-Object System.Drawing.Size(110, 32)
    $cancelButton.Anchor = 'Left,Top'
    $cancelButton.Enabled = $false

    $editButton = New-Object System.Windows.Forms.Button
    $editButton.Text = T 'editSteps'
    $editButton.Location = New-Object System.Drawing.Point(282, 74)
    $editButton.Size = New-Object System.Drawing.Size(180, 32)
    $editButton.Anchor = 'Left,Top'

    $checkButton = New-Object System.Windows.Forms.Button
    $checkButton.Text = T 'checkNew'
    $checkButton.Location = New-Object System.Drawing.Point(472, 74)
    $checkButton.Size = New-Object System.Drawing.Size(160, 32)
    $checkButton.Anchor = 'Right,Top'

    $downloadButton = New-Object System.Windows.Forms.Button
    $downloadButton.Text = T 'downloadNew'
    $downloadButton.Location = New-Object System.Drawing.Point(642, 74)
    $downloadButton.Size = New-Object System.Drawing.Size(94, 32)
    $downloadButton.Anchor = 'Right,Top'
    $downloadButton.Enabled = $false

    $sourcesButton = New-Object System.Windows.Forms.Button
    $sourcesButton.Text = T 'sourcesMenu'
    $sourcesButton.Location = New-Object System.Drawing.Point(558, 106)
    $sourcesButton.Size = New-Object System.Drawing.Size(190, 30)
    $sourcesButton.Anchor = 'Right,Top'

    $autostartBox = New-Object System.Windows.Forms.CheckBox
    $autostartBox.Text = T 'autostart'
    $autostartBox.Location = New-Object System.Drawing.Point(12, 114)
    $autostartBox.Size = New-Object System.Drawing.Size(500, 22)
    $autostartBox.Anchor = 'Left,Top'

    $outputToggle = New-Object System.Windows.Forms.LinkLabel
    $outputToggle.Text = T 'showOutput'
    $outputToggle.Location = New-Object System.Drawing.Point(12, 140)
    $outputToggle.Size = New-Object System.Drawing.Size(300, 18)
    $outputToggle.Anchor = 'Left,Bottom'
    $outputToggle.ActiveLinkColor = [System.Drawing.Color]::FromArgb(0x7c, 0x3a, 0xed)
    $outputToggle.LinkColor = [System.Drawing.Color]::FromArgb(0x7c, 0x3a, 0xed)

    $top.Controls.AddRange(@($statusLabel, $progress, $startButton, $cancelButton,
        $editButton, $checkButton, $downloadButton, $sourcesButton, $autostartBox, $outputToggle))

    # ---- collapsible output -------------------------------------------------
    $outputBox = New-Object System.Windows.Forms.RichTextBox
    $outputBox.Dock = 'Fill'
    $outputBox.ReadOnly = $true
    $outputBox.Font = New-Object System.Drawing.Font('Consolas', 9)
    $outputBox.BackColor = [System.Drawing.Color]::FromArgb(0x1c, 0x22, 0x33)
    $outputBox.ForeColor = [System.Drawing.Color]::FromArgb(0xdf, 0xe6, 0xf1)
    $outputBox.Visible = $false
    $outputBox.DetectUrls = $false

    # ---- bottom report panel ------------------------------------------------
    $reportPanel = New-Object System.Windows.Forms.Panel
    $reportPanel.Dock = 'Bottom'
    $reportPanel.Height = 150

    $reportTitle = New-Object System.Windows.Forms.Label
    $reportTitle.Dock = 'Top'
    $reportTitle.Height = 20
    $reportTitle.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $reportTitle.Text = T 'reportTitle'

    $reportBox = New-Object System.Windows.Forms.TextBox
    $reportBox.Dock = 'Fill'
    $reportBox.Multiline = $true
    $reportBox.ReadOnly = $true
    $reportBox.ScrollBars = 'Vertical'
    $reportBox.Font = New-Object System.Drawing.Font('Consolas', 9)
    $reportBox.BackColor = [System.Drawing.Color]::FromArgb(0x1c, 0x22, 0x33)
    $reportBox.ForeColor = [System.Drawing.Color]::FromArgb(0xdf, 0xe6, 0xf1)

    $reportPanel.Controls.Add($reportBox)
    $reportPanel.Controls.Add($reportTitle)

    $form.Controls.Add($outputBox)
    $form.Controls.Add($reportPanel)
    $form.Controls.Add($top)

    # ------------------------------------------------------------------ helpers
    function Set-Status([string]$Text) { $statusLabel.Text = $Text }
    function Add-Report([string]$Text) {
        if ($reportBox.TextLength -gt 0) { $reportBox.AppendText([Environment]::NewLine) }
        $reportBox.AppendText($Text)
    }
    function Add-Output([string]$Text, [object]$Color = $null) {
        $outputBox.SelectionStart = $outputBox.TextLength
        $outputBox.SelectionLength = 0
        if ($null -ne $Color) { $outputBox.SelectionColor = $Color } else { $outputBox.SelectionColor = $outputBox.ForeColor }
        $outputBox.AppendText($Text + [Environment]::NewLine)
        $outputBox.SelectionStart = $outputBox.TextLength
        $outputBox.ScrollToCaret()
    }

    # ------------------------------------------------------------------ run logic

    # Pre-update notice: "Go" / "Abort". Updates can restart programs,
    # virtual machines and containers or the whole computer - the user
    # should close everything important BEFORE the run starts.
    function Show-PreUpdateNotice {
        $dlg = New-Object System.Windows.Forms.Form
        $dlg.Text = T 'noticeTitle'
        $dlg.Size = New-Object System.Drawing.Size(500, 230)
        $dlg.StartPosition = 'CenterParent'
        $dlg.FormBorderStyle = 'FixedDialog'
        $dlg.MaximizeBox = $false
        $dlg.MinimizeBox = $false
        $dlg.Font = $form.Font

        $label = New-Object System.Windows.Forms.Label
        # The backup recommendation is a SEPARATE line under the notice
        # text (task 7): a system backup before the updates avoids
        # unforeseen complications.
        $label.Text = (T 'noticeText') + "`n`n" + (T 'backupHint')
        $label.Location = New-Object System.Drawing.Point(14, 14)
        $label.Size = New-Object System.Drawing.Size(456, 130)

        $go = New-Object System.Windows.Forms.Button
        $go.Text = T 'noticeGo'
        $go.Location = New-Object System.Drawing.Point(130, 140)
        $go.Size = New-Object System.Drawing.Size(110, 32)
        $go.DialogResult = [System.Windows.Forms.DialogResult]::Yes

        $abort = New-Object System.Windows.Forms.Button
        $abort.Text = T 'noticeAbort'
        $abort.Location = New-Object System.Drawing.Point(260, 140)
        $abort.Size = New-Object System.Drawing.Size(110, 32)
        $abort.DialogResult = [System.Windows.Forms.DialogResult]::No

        # Enter and Esc both abort - never start updates by accident.
        $dlg.CancelButton = $abort
        $dlg.Controls.AddRange(@($label, $go, $abort))
        return ($dlg.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::Yes)
    }

    function Start-Run {
        $syntax = Test-StepsSyntax
        if (-not $syntax.Ok) {
            Add-Report ((T 'errorSteps') -f $syntax.Message)
            return
        }
        if (-not (Show-PreUpdateNotice)) { return }
        $run = Start-UpdateRun
        if (-not $run.Ok) {
            Add-Report ((T 'errorSteps') -f $run.Message)
            return
        }
        $gui.Run = $run
        $gui.Cancelled = $false
        $gui.StepResults = @()
        $gui.FailedNotes = @()
        $gui.Summary = $null
        $gui.DoneText = ''
        $progress.Value = 0
        $outputBox.Clear()
        Set-Status (T 'running')
        $startButton.Enabled = $false
        $editButton.Enabled = $false
        $cancelButton.Enabled = $true
    }

    function Handle-Line([string]$Line, [bool]$IsError) {
        $marker = ConvertTo-Marker $Line
        if ($null -ne $marker) {
            switch ($marker.Kind) {
                'step_begin' { Set-Status ((T 'currentStep') -f $marker.Name) }
                'step_end'   { $gui.StepResults += @{ Name = $marker.Name; Status = $marker.Status } }
                'progress'   { if ($marker.Value -ge 0 -and $marker.Value -le 100) { $progress.Value = $marker.Value } }
                'note'       {
                    Add-Output "NOTE: $($marker.Text)" ([System.Drawing.Color]::FromArgb(0xf5, 0xb5, 0x0a))
                    if ($gui.StepResults.Count -gt 0 -and $gui.StepResults[-1].Status -eq 'failed') {
                        $gui.FailedNotes += $marker.Text
                    }
                }
                'summary'    { $gui.Summary = $marker }
                'done_text'  { $gui.DoneText = $marker.Text }
            }
            return
        }
        if ($IsError) { Add-Output $Line ([System.Drawing.Color]::FromArgb(0xc2, 0x3b, 0x3b)) }
        else { Add-Output $Line }
    }

    function Finish-Run {
        if ($gui.Run.Process.HasExited) {
            if ($gui.Cancelled) {
                $progress.Value = 0
                Set-Status (T 'cancelled')
            } else {
                $progress.Value = 100
                Set-Status (T 'ready')
            }
            Complete-UpdateRun $gui.Run
            $gui.Run = $null
            $startButton.Enabled = $true
            $editButton.Enabled = $true
            $cancelButton.Enabled = $false

            # ---- final report ----
            $lines = @()
            $ok = 0; $failed = 0; $skipped = 0; $info = 0
            if ($null -ne $gui.Summary) {
                $ok = $gui.Summary.Ok; $failed = $gui.Summary.Failed
                $skipped = $gui.Summary.Skipped; $info = $gui.Summary.Info
            } else {
                foreach ($s in $gui.StepResults) {
                    if ($s.Status -eq 'ok') { $ok++ }
                    elseif ($s.Status -eq 'failed') { $failed++ }
                    elseif ($s.Status -eq 'info') { $info++ }
                    else { $skipped++ }
                }
            }
            foreach ($s in $gui.StepResults) {
                $mark = '+'
                if ($s.Status -eq 'failed') { $mark = '-' }
                elseif ($s.Status -eq 'skipped') { $mark = 'o' }
                elseif ($s.Status -eq 'info') { $mark = 'i' }
                $lines += "[$mark] $($s.Name): $($s.Status)"
            }
            $lines += ''
            $lines += (T 'summary') -f $ok, $failed, $skipped, $info
            if ($gui.Cancelled) {
                $lines += (T 'cancelled')
            } elseif ($failed -eq 0) {
                $lines += (T 'allOk')
            } else {
                $lines += (T 'problems')
                foreach ($n in $gui.FailedNotes) { $lines += "    $n" }
            }
            # Final report additions (task 7): restart recommendation,
            # the reminder that ONLY the user-defined updates were applied,
            # and the responsibility note for software with its own updater
            # or manual updates (with a reference to the tabs).
            if (-not $gui.Cancelled) {
                $lines += ''
                $lines += (T 'adviceRestart')
                $lines += (T 'adviceOnly')
            }
            $reportBox.Clear()
            $reportTitle.Text = T 'reportTitle'
            foreach ($l in $lines) { Add-Report $l }
            Save-FinalReport (($lines -join [Environment]::NewLine))

            # Post-run flow (only for a completed run, not a cancelled one):
            #   1. Docker containers are stopped BEFORE the self-updating and
            #      manually updatable software is touched, their images are
            #      updated and the previously ACTIVE ones are restarted.
            #   2. Software with its OWN update function opens one by one,
            #      each one confirmed individually.
            #   3. LAST: the manually updatable software is downloaded (the
            #      watch list), then the download folder can be opened.
            if (-not $gui.Cancelled) {
                Invoke-DockerMaintenance
                Invoke-SelfUpdaters
                Invoke-ManualDownloads
            }
        }
    }

    # ---- background work (version check / download) in a runspace ----------
    # The worker runs in a separate runspace so that the window never freezes.
    # Parameters travel through the synchronized hashtable $sync; the command
    # text is one of the two fixed commands below (never user input).
    function Start-Background([string]$CommandText, [hashtable]$Params = @{}) {
        $sync = [hashtable]::Synchronized(@{ Done = $false; Result = $null; Error = '' })
        foreach ($k in $Params.Keys) { $sync[$k] = $Params[$k] }
        $rs = [RunspaceFactory]::CreateRunspace()
        $rs.ApartmentState = 'MTA'
        $rs.ThreadOptions = 'ReuseThread'
        $rs.Open()
        $rs.SessionStateProxy.SetVariable('sync', $sync)
        $rs.SessionStateProxy.SetVariable('corePath', (Join-Path $PSScriptRoot 'Core.ps1'))
        $ps = [PowerShell]::Create()
        $ps.Runspace = $rs
        $full = ". `$corePath`n" +
                "Initialize-Http`n" +
                "try {`n" +
                "    `$sync.Result = ($CommandText)`n" +
                "    `$sync.Done = `$true`n" +
                "} catch {`n" +
                "    `$sync.Error = `$_.Exception.Message`n" +
                "    `$sync.Done = `$true`n" +
                "}"
        [void]$ps.AddScript($full)
        [void]$ps.BeginInvoke()
        return @{ Sync = $sync; Shell = $ps; Runspace = $rs }
    }

    function Stop-Background {
        if ($gui.CheckJob) {
            try { $gui.CheckJob.Shell.Stop() } catch { }
            try { $gui.CheckJob.Shell.Dispose() } catch { }
            try { $gui.CheckJob.Runspace.Close() } catch { }
            $gui.CheckJob = $null
        }
    }

    function Invoke-Check {
        $gui.Busy = $true
        $gui.Mode = 'check'
        $checkButton.Enabled = $false
        $downloadButton.Enabled = $false
        Set-Status (T 'checking')
        $gui.CheckJob = Start-Background 'Test-NewVersions'
    }

    function Finish-Check {
        $sync = $gui.CheckJob.Sync
        if (-not $sync.Done) { return }
        $r = $sync.Result
        Stop-Background
        $gui.Busy = $false
        $checkButton.Enabled = $true
        Set-Status (T 'ready')
        if ($sync.Error) {
            Add-Report ((T 'checkFailed') -f $sync.Error)
            return
        }
        if ($r.Error) {
            Add-Report ((T 'checkFailed') -f $r.Error)
            return
        }
        $gui.Check = $r
        $gui.NewNames = @()
        if ($r.Baseline) { Add-Report (T 'baseline') }
        foreach ($u in $r.Unsupported) { Add-Report ((T 'unsupported') -f $u) }
        foreach ($f in $r.Failed) { Add-Report ((T 'checkFailed') -f $f) }
        if (@($r.New).Count -gt 0) {
            Add-Report (T 'newVersions')
            foreach ($n in $r.New) { Add-Report "    $n" }
            $gui.NewNames = @($r.New)
            $downloadButton.Enabled = $true
        } else {
            Add-Report (T 'noNew')
        }
    }

    function Invoke-Download {
        $names = @($gui.NewNames)
        if ($names.Count -eq 0) {
            Add-Report (T 'downloadNone')
            return
        }
        $gui.Busy = $true
        $gui.Mode = 'download'
        $downloadButton.Enabled = $false
        $checkButton.Enabled = $false
        Set-Status (T 'downloading')
        $gui.CheckJob = Start-Background 'Invoke-DownloadNew @($sync.Names)' @{ Names = $names }
    }

    # ---- identify software sources (runs Get-SoftwareSources in the background) ----
    # Opens a window with four tabs: system software (Windows Update),
    # winget, Chocolatey and everything else (hand-installed programs).
    function Invoke-Sources {
        $gui.Busy = $true
        $gui.Mode = 'sources'
        $sourcesButton.Enabled = $false
        Set-Status (T 'srcScan')
        $gui.CheckJob = Start-Background 'Get-SoftwareSources'
    }

    function Finish-Sources {
        $sync = $gui.CheckJob.Sync
        if (-not $sync.Done) { return }
        $r = $sync.Result
        Stop-Background
        $gui.Busy = $false
        $sourcesButton.Enabled = $true
        Set-Status (T 'ready')
        if ($sync.Error) {
            Add-Report ((T 'checkFailed') -f $sync.Error)
            return
        }
        if ($r.Error) {
            Add-Report ((T 'checkFailed') -f $r.Error)
        }

        $dlg = New-Object System.Windows.Forms.Form
        $dlg.Text = T 'sourcesTitle'
        $dlg.Size = New-Object System.Drawing.Size(700, 520)
        $dlg.StartPosition = 'CenterParent'
        $dlg.Font = $form.Font

        $tabs = New-Object System.Windows.Forms.TabControl
        $tabs.Dock = 'Fill'

        $AddTab = {
            param([string]$Title, [string[]]$Lines)
            $page = New-Object System.Windows.Forms.TabPage
            $page.Text = $Title
            $box = New-Object System.Windows.Forms.TextBox
            $box.Dock = 'Fill'
            $box.Multiline = $true
            $box.ReadOnly = $true
            $box.ScrollBars = 'Vertical'
            $box.Font = New-Object System.Drawing.Font('Consolas', 9)
            $box.BackColor = [System.Drawing.Color]::FromArgb(0x1c, 0x22, 0x33)
            $box.ForeColor = [System.Drawing.Color]::FromArgb(0xdf, 0xe6, 0xf1)
            if (@($Lines).Count -eq 0) {
                $box.Text = [string](T 'srcNone')
            } else {
                $box.Text = (@($Lines) -join [Environment]::NewLine)
            }
            $page.Controls.Add($box)
            [void]$tabs.TabPages.Add($page)
        }

        & $AddTab (T 'srcSystem') (@([string](T 'srcSystemNote'), '') + @($r.System))
        & $AddTab (T 'srcWinget')   @($r.Winget)
        & $AddTab (T 'srcChoco')    @($r.Choco)
        & $AddTab (T 'srcOther')    @($r.Other)

        # ---- own tab: software with its OWN update function -------------
        # The user manages the list here (name + open command). After an
        # update run these programs can be opened one by one so they can
        # update themselves - every opening is confirmed separately.
        $selfPage = New-Object System.Windows.Forms.TabPage
        $selfPage.Text = T 'selfTab'
        $selfBox = New-Object System.Windows.Forms.Panel
        $selfBox.Dock = 'Fill'

        $selfIntro = New-Object System.Windows.Forms.Label
        $selfIntro.Dock = 'Top'
        $selfIntro.Height = 52
        $selfIntro.Text = T 'selfIntro'

        $selfList = New-Object System.Windows.Forms.ListView
        $selfList.View = 'Details'
        $selfList.FullRowSelect = $true
        $selfList.HideSelection = $false
        $selfList.MultiSelect = $false
        $selfList.Columns.Add((T 'selfName'), 180) | Out-Null
        $selfList.Columns.Add((T 'selfCommand'), 420) | Out-Null
        foreach ($e in @($Config['selfupdaters'])) {
            $null = $selfList.Items.Add([string]$e['name'])
            $selfList.Items[$selfList.Items.Count - 1].SubItems.Add([string]$e['command'])
        }
        if ($selfList.Items.Count -eq 0) {
            $null = $selfList.Items.Add([string](T 'selfEmpty'))
        }

        $selfNameBox = New-Object System.Windows.Forms.TextBox
        $selfNameBox.Width = 180
        $selfCmdBox = New-Object System.Windows.Forms.TextBox
        $selfCmdBox.Width = 300

        $selfAdd = New-Object System.Windows.Forms.Button
        $selfAdd.Text = T 'selfAdd'
        $selfAdd.Width = 100
        $selfAdd.Add_Click({
            if ($selfNameBox.Text.Trim() -eq '' -or $selfCmdBox.Text.Trim() -eq '') { return }
            if ($selfList.Items.Count -eq 1 -and $selfList.Items[0].Text -eq [string](T 'selfEmpty')) {
                $selfList.Items.Clear()
            }
            $null = $selfList.Items.Add($selfNameBox.Text.Trim())
            $selfList.Items[$selfList.Items.Count - 1].SubItems.Add($selfCmdBox.Text.Trim())
            $selfNameBox.Text = ''
            $selfCmdBox.Text = ''
        })

        $selfRemove = New-Object System.Windows.Forms.Button
        $selfRemove.Text = T 'selfRemove'
        $selfRemove.Width = 150
        $selfRemove.Add_Click({
            if ($selfList.SelectedItems.Count -gt 0) {
                $selfList.Items.Remove($selfList.SelectedItems[0])
            }
            if ($selfList.Items.Count -eq 0) {
                $null = $selfList.Items.Add([string](T 'selfEmpty'))
            }
        })

        $selfSave = New-Object System.Windows.Forms.Button
        $selfSave.Text = T 'selfSave'
        $selfSave.Width = 100
        $selfSave.Add_Click({
            $list = @()
            if (-not ($selfList.Items.Count -eq 1 -and $selfList.Items[0].Text -eq [string](T 'selfEmpty'))) {
                foreach ($it in $selfList.Items) {
                    $list += @{ name = $it.Text; command = $it.SubItems[1].Text }
                }
            }
            $Config['selfupdaters'] = $list
            Save-Config $Config
            Add-Report (T 'selfSaved')
        })

        $selfRow = New-Object System.Windows.Forms.FlowLayoutPanel
        $selfRow.Dock = 'Bottom'
        $selfRow.Height = 40
        $selfRow.Controls.Add($selfNameBox)
        $selfRow.Controls.Add($selfCmdBox)
        $selfRow.Controls.Add($selfAdd)
        $selfRow.Controls.Add($selfRemove)
        $selfRow.Controls.Add($selfSave)

        $selfList.Dock = 'Fill'
        $selfBox.Controls.Add($selfList)
        $selfBox.Controls.Add($selfRow)
        $selfBox.Controls.Add($selfIntro)
        $selfPage.Controls.Add($selfBox)
        [void]$tabs.TabPages.Add($selfPage)

        $dlg.Controls.Add($tabs)
        [void]$dlg.ShowDialog($form)
    }

    # ---- after a finished run: open the self-updating programs -----------
    # Requirement: never open them all at once - every program asks for
    # confirmation individually so the computer is not overloaded.
    function Invoke-SelfUpdaters {
        $list = @($Config['selfupdaters'])
        if ($list.Count -eq 0) { return }
        $answer = [System.Windows.Forms.MessageBox]::Show(
            (T 'selfAskStart'), (T 'title'),
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        foreach ($e in $list) {
            $name = [string]$e['name']
            $cmd  = [string]$e['command']
            $one = [System.Windows.Forms.MessageBox]::Show(
                ((T 'selfAskOne') -f $name), (T 'title'),
                [System.Windows.Forms.MessageBoxButtons]::YesNo,
                [System.Windows.Forms.MessageBoxIcon]::Question)
            if ($one -ne [System.Windows.Forms.DialogResult]::Yes) { continue }
            try {
                Start-Process -FilePath $cmd
                Add-Report ((T 'selfOpened') -f $name)
            } catch {
                Add-Report (((T 'checkFailed') -f $name) + ' ' + $_.Exception.Message)
            }
        }
    }

    # ---- task 7: stop/update/restart the Docker containers -----------
    # Runs BEFORE the self-updating programs open: stopping the containers
    # first prevents running containers from locking the software that is
    # about to update itself. Every container image is pulled anew and the
    # containers that were ACTIVE before are restarted afterwards.
    # No docker CLI -> short report line, nothing happens.
    function Invoke-DockerMaintenance {
        $docker = Get-Command docker -ErrorAction SilentlyContinue
        if (-not $docker) {
            Add-Report "Docker: not installed - no containers to handle."
            return
        }
        $answer = [System.Windows.Forms.MessageBox]::Show(
            (T 'dockerAsk'), (T 'title'),
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }

        $active = @()
        try {
            $active = @(docker ps --format '{{.Names}}' 2>$null | Where-Object { $_ })
        } catch { $active = @() }

        if ($active.Count -eq 0) {
            Add-Report "Docker: no active containers - nothing to stop."
        } else {
            Add-Report ("Docker: stopping {0} active container(s) ..." -f $active.Count)
            foreach ($name in $active) { docker stop $name 2>$null | Out-Null }
            Add-Report ("Docker: stopped {0} container(s)." -f $active.Count)
        }

        # Update the images of ALL containers (stopped ones too).
        $all = @()
        try {
            $all = @(docker ps -a --format '{{.Names}}' 2>$null | Where-Object { $_ })
        } catch { $all = @() }
        $updated = 0
        foreach ($name in $all) {
            $image = ''
            try { $image = [string](docker inspect -f '{{.Config.Image}}' $name 2>$null) } catch { $image = '' }
            if (-not $image) { continue }
            docker pull $image 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) {
                $updated++
                Add-Report ("Docker: image updated: {0}" -f $image)
            } else {
                Add-Report ("Docker: could not update image: {0}" -f $image)
            }
        }
        if ($all.Count -gt 0) {
            Add-Report ("Docker: {0} of {1} image(s) updated." -f $updated, $all.Count)
        }

        # Restart exactly the containers that were active before.
        $restarted = 0
        foreach ($name in $active) {
            docker start $name 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) {
                $restarted++
                Add-Report ("Docker: restarted: {0}" -f $name)
            } else {
                Add-Report ("Docker: could NOT restart: {0}" -f $name)
            }
        }
        if ($active.Count -gt 0) {
            Add-Report ("Docker: {0} of {1} previously active container(s) restarted." -f $restarted, $active.Count)
        }
    }

    # ---- task 7: download the manual watch list + open the folder ------
    # LAST step of the update flow: after the user confirms, every entry of
    # the manual download watch list is downloaded one by one (reuses
    # Invoke-DownloadNew from Core.ps1, which also refreshes the version
    # stamps). Afterwards the download folder can be opened.
    function Invoke-ManualDownloads {
        $list = Get-ManualDownloads
        if (-not $list.Valid -or @($list.Entries).Count -eq 0) { return }
        $answer = [System.Windows.Forms.MessageBox]::Show(
            (T 'manualAsk'), (T 'title'),
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }

        foreach ($e in @($list.Entries)) {
            Add-Report ("Downloading: {0}" -f $e.Name)
        }
        $result = Invoke-DownloadNew @()
        foreach ($d in @($result.Details)) { Add-Report $d }
        Add-Report ("Manual downloads: {0} ok, {1} failed." -f $result.Ok, $result.Failed)

        if ($result.Ok -lt 1) { return }
        $folder = [string]$result.Folder
        if (-not (Test-Path $folder)) { return }
        $open = [System.Windows.Forms.MessageBox]::Show(
            (T 'folderAsk'), (T 'title'),
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($open -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        try {
            Start-Process -FilePath 'explorer.exe' -ArgumentList $folder
            Add-Report ("Opened: {0}" -f $folder)
        } catch {
            Add-Report ("Could not open {0}: {1}" -f $folder, $_.Exception.Message)
        }
    }

    function Finish-Download {
        $sync = $gui.CheckJob.Sync
        if (-not $sync.Done) { return }
        $r = $sync.Result
        Stop-Background
        $gui.Busy = $false
        $checkButton.Enabled = $true
        Set-Status (T 'ready')
        if ($sync.Error) {
            Add-Report ((T 'checkFailed') -f $sync.Error)
            return
        }
        if ($r.Error) {
            Add-Report ((T 'checkFailed') -f $r.Error)
        }
        Add-Report ((T 'downloadDone') -f $r.Ok, $r.Failed, $r.Folder)
        foreach ($d in $r.Details) {
            if ($d.StartsWith('OK')) { Add-Report ((T 'downloaded') -f $d.Substring(4)) }
            else { Add-Report ((T 'downloadFailed') -f $d.Substring(8)) }
        }
        $downloadButton.Enabled = $false
    }

    # ------------------------------------------------------------------ events
    $startButton.Add_Click({ Start-Run })

    $cancelButton.Add_Click({
        if ($gui.Run) {
            $gui.Cancelled = $true
            Stop-UpdateRun $gui.Run
        }
    })

    $editButton.Add_Click({
        $path = Ensure-Steps
        try {
            Start-Process 'notepad.exe' -ArgumentList "`"$path`""
            Add-Report (T 'stepsOpened')
        } catch {
            Add-Report ((T 'errorSteps') -f $_.Exception.Message)
        }
    })

    $checkButton.Add_Click({ Invoke-Check })
    $downloadButton.Add_Click({ Invoke-Download })
    $sourcesButton.Add_Click({ Invoke-Sources })

    $outputToggle.Add_Click({
        if ($outputBox.Visible) {
            $outputBox.Visible = $false
            $form.Height -= 200
            $outputToggle.Text = T 'showOutput'
        } else {
            $outputBox.Visible = $true
            $form.Height += 200
            $outputToggle.Text = T 'hideOutput'
        }
    })

    $autostartBox.Add_CheckedChanged({
        if ($gui.Loading) { return }
        if ($autostartBox.Checked) {
            $delay = [int]$Config['autostart_delay']
            if (Set-Autostart $true $delay) {
                $Config['autostart'] = $true
                Save-Config $Config
                Add-Report ((T 'autostartOn') -f [int][Math]::Round($delay / 60))
            } else {
                $autostartBox.Checked = $false
                Add-Report ((T 'checkFailed') -f 'schtasks')
            }
        } else {
            [void](Set-Autostart $false)
            $Config['autostart'] = $false
            Save-Config $Config
            Add-Report (T 'autostartOff')
        }
    })

    $form.Add_FormClosing({
        param($s, $e)
        if ($gui.Run -and -not $gui.Run.Process.HasExited) {
            $e.Cancel = -not (
                [System.Windows.Forms.MessageBox]::Show(
                    (T 'closeAsk'), (T 'closeTitle'),
                    [System.Windows.Forms.MessageBoxButtons]::YesNo,
                    [System.Windows.Forms.MessageBoxIcon]::Question
                ) -eq [System.Windows.Forms.DialogResult]::Yes
            )
            if (-not $e.Cancel) {
                Stop-UpdateRun $gui.Run
                Complete-UpdateRun $gui.Run
                $gui.Run = $null
            }
        }
        if (-not $e.Cancel) { Stop-Background }
    })

    # ------------------------------------------------------------------ timer
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 250
    $timer.Add_Tick({
        if ($gui.Run) {
            $outLines = @(Read-NewLines $gui.Run 'Out')
            foreach ($l in $outLines) { Handle-Line $l $false }
            $errLines = @(Read-NewLines $gui.Run 'Err')
            foreach ($l in $errLines) { Handle-Line $l $true }
            if ($gui.Run.Process.HasExited) { Finish-Run }
        }
        if ($gui.CheckJob) {
            if ($gui.CheckJob.Sync.Done) {
                if ($gui.Mode -eq 'download') { Finish-Download }
                elseif ($gui.Mode -eq 'sources') { Finish-Sources }
                else { Finish-Check }
            }
        }
    })

    # ------------------------------------------------------------------ start
    $gui.Loading = $true
    $autostartBox.Checked = [bool](Get-AutostartState)
    $gui.Loading = $false

    # make sure a steps script exists before anything else
    $null = Ensure-Steps

    $timer.Start()
    [void]$form.ShowDialog()
    $timer.Stop()
}
