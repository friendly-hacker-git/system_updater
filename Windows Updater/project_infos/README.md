# Windows Updater

Made with Open Code (AI) for the world

> **Status: Early Alpha, Testing needed, Bug reports welcome, Commits appreciated**


*This Program has* **NO COPYRIGHT** *protection and is* **FREE TO USE** *for*
*everyone!*
*Feel free to use it however you want!*

*But think of: Supporting* **this original** *and committing code to it for*
*making it better will make* **EVERYBODY** *profit.*
*To copy and improve this program just for yourself is fine too but egoistic.*


Windows and updates?
Oh no! Screw you! He said "updates"! Oh boy!


But really! Doing updates on windows is so hard!
All those software that needs to be downloaded again and again.
Then the windows store and the system updates and all that time! Oh no!

Ok guys! Worry no longer!
This small but very powerful tool does it all for you completely automatically!
It gives you  all the info you need and updates most of your software automatically
and if you want even at scheduled times!
It doesn't force you like windows does it by default but it helps you where ever it can.


This tool will install you chocolately that brings you all the software (ok, most of it)
that you ever needed all day long so you can switch the software you need to download
allways over and over again over to chocolately and update it with a single button (or
with this program). It will check the software that is on winget and update it from there,
it will do all your windows store updates and your windows updates all at once.

One button, all updates, more free time!



But what software do I have and where did i get it?
From the windoiws store?
Allready from chocolately?
Is it on winget allready?

Don't worry! This program will tell you!





You found a missing feasture or a bug?
Simply fix it and commit your code or report it!







Windows Updater runs one configurable update script and shows the result in a
window with a progress bar and a collapsible command output. Before the
package managers it installs **Windows updates** (essential ones always;
optional ones after a confirmation question), then it updates everything
installed with **winget** (`winget upgrade --all`) and **Chocolatey**
(`choco upgrade all`), and it watches a separate list of manual download
links: when a new version of a watched program appears, the window collects a
notification for all changed titles and can download the newest version of
each of them into your download folder.

Every step is independent: a failure is recorded, the remaining steps still
run, and a final report lists everything that happened - including all
ignored errors.

## Features

- Window with progress bar and current-step status.
- Collapsible command output panel (shows what every step prints).
- **Windows updates first**: all essential updates are installed
  automatically; if optional updates are pending, a small confirmation
  window asks whether they should be installed too (set
  `$AskForOptionalUpdates = $false` in the steps script to never ask).
- `winget upgrade --all` and `choco upgrade all` - missing package managers
  are reported as "skipped", never as a crash.
- **Microsoft Store updates**: after the winget step, the Store update scan
  is triggered directly (MDM bridge), so Store apps update as well.
- **Chocolatey is installed automatically** (official install command) when
  it is missing - including the Chocolatey GUI.
- **Pre-update notice**: before the updates start, a small window ("Go" /
  "Abort") asks you to close virtual machines, containers and open
  programs first.
- **"Identify software sources"**: lists where the installed software comes
  from - system software (Windows Update), via winget, via Chocolatey and
  everything else (hand-installed programs). The window also has an
  **"Own updater"** tab: there you list software that updates ITSELF
  (its own update function in the program). After an update run the window
  offers to open these programs one by one so they can update themselves -
  every opening is confirmed INDIVIDUALLY so the computer is never
  overloaded.
- **"Nothing to do" is INFO** - when winget, Chocolatey or Windows Update
  find nothing to update, that is neither a success nor a failure; the
  report lists it as its own "info" status (project rule for all neutral
  outcomes).
- All steps live in an editable PowerShell script; a button in the window
  opens it in Notepad. Add your own steps freely.
- Errors are ignored per step and collected in the final report
  (also saved to `%ProgramData%\WindowsUpdater\last-report.txt`).
- Manual download watch list in the same script (separate section):
  `Program Name|URL` per line. New versions are detected via the server's
  change indicators (Last-Modified / ETag / size), collected into one
  notification, and downloaded on demand into the folder from the script.
- Optional autostart with Windows (checkbox), delayed after login so the
  regular startup programs finish first.
- 45 languages (every European language incl. British English, plus Russian,
  Hindi, Chinese, Japanese, Korean); English is the fallback.
- Administrator rights are requested at **every** start via the UAC prompt.
- No telemetry, no cloud service, no database.

## Requirements

- Windows 10 (1809+) or Windows 11.
- Windows PowerShell 5.1 (preinstalled).
- `winget` (App Installer from the Microsoft Store) and/or Chocolatey -
  optional; missing ones are skipped.
- Administrator rights (the UAC prompt appears at every start).

## Installation

1. Copy the project folder anywhere (e.g. `Downloads\WindowsUpdater`).
2. Right-click `install.ps1` → **Run with PowerShell**, or in an elevated
   PowerShell:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\install.ps1
   # optional desktop shortcut:
   powershell -ExecutionPolicy Bypass -File .\install.ps1 -DesktopShortcut
   ```

The installer asks for administrator rights itself (UAC). It copies the
program to `C:\Program Files\WindowsUpdater`, seeds the editable data in
`%ProgramData%\WindowsUpdater` (existing files are never overwritten),
creates a Start menu shortcut and registers the uninstaller in the system
settings ("Apps & Features").

For **only the current user** instead of all users:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -CurrentUser
```

That installs to `%LOCALAPPDATA%\Programs\WindowsUpdater` with per-user
data and a per-user Start menu entry.

**Optional: a real "Windows Updater.exe"** - build it once with
`make-exe.ps1` (needs the one-time helper module
`Install-Module ps2exe -Scope CurrentUser`); the installer then uses the
EXE for the shortcuts automatically:

```powershell
powershell -ExecutionPolicy Bypass -File .\make-exe.ps1
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

Without installing you can also run it directly from the folder:
right-click `WindowsUpdater.ps1` → **Run with PowerShell**.

## Usage

Start "Windows Updater" from the Start menu. The UAC prompt appears at every
start - confirm it and the window opens.

- **Start updates** - runs the steps script (admin check, Windows updates,
  winget, choco, plus whatever you added).
- **Cancel** - stops a running update.
- **Edit update steps** - opens the steps script in Notepad. Changes apply
  from the next run.
- **Check for new versions** - checks all watched download links. The first
  check saves the current versions as baseline; after that every server-side
  change is reported as "new version available" (collected for all titles).
- **Download new versions** - downloads the newest version of every reported
  title into the download folder from the script.
- **Start with Windows (delayed after login)** checkbox - creates/removes a
  scheduled task that starts the window after the configured delay.
- **Show command output** - unfolds the raw command output panel.

## The steps script

Default location: `%ProgramData%\WindowsUpdater\steps.ps1` (seeded from
`defaults\steps.ps1`). It is a normal PowerShell script with two parts:

1. **MANUAL DOWNLOADS region** (`#region` ... `#endregion`) - only the
   download folder and the watch list:

   ```powershell
   $DownloadFolder = "$env:Public\Downloads\WindowsUpdater"
   $Downloads = @(
       "Example Tool|https://example.com/Example-Tool-Setup.exe"
   )
   ```

   This region is read without running any update step - keep it to these
   two variables.

2. **The update steps** - add your own with:

   ```powershell
   Invoke-Step "My step name" { my-command --with-args }
   ```

   When you add or remove steps, update `$script:TOTAL` accordingly.
   `Invoke-OptionalStep` reports a missing program as "skipped" instead of
   "failed".

The script prints progress markers that the window understands:

| Marker | Meaning |
| --- | --- |
| `@@STEP_BEGIN\|Name` | A step started. |
| `@@STEP_END\|Name\|status` | The step finished with `ok`, `failed`, `skipped` or `info`. |
| `@@PROGRESS\|42` | Progress in percent. |
| `@@NOTE\|text` | A note for the output panel. |
| `@@SUMMARY\|ok\|failed\|skipped\|info` | Final counters. |
| `@@DONE\|text` | Final text. |

A step becomes `info` by calling `Set-StepInfo` inside its scriptblock
(see the winget step for an example).

Everything else is shown as normal command output. The window validates the
script with the PowerShell parser before every run, so a typo cannot break
the update.

Neutral outcomes are INFO, not success and not failure: winget exit code
`-1978335181` ("no applicable update found"), Chocolatey's "upgraded 0
packages" / "made no changes", and "no essential Windows updates available"
all end as `info`.

## Autostart

Autostart is **off by default**. The checkbox creates a scheduled task
("Windows Updater", logon trigger, highest rights) with a delay so the
regular startup programs finish first. The delay is configured in
`config.json` (default: 120 seconds, minimum 30 seconds).

- Manual starts always show the UAC prompt (rights are never kept).
- The autostart task is pre-authorized through Task Scheduler with highest
  rights, so no prompt appears at logon. Remove the checkbox (or uninstall)
  to remove the task.

## Configuration

`%ProgramData%\WindowsUpdater\config.json`:

| Key | Default | Meaning |
| --- | --- | --- |
| `language` | `auto` | `auto` = Windows display language, or a code like `de-DE`. |
| `autostart` | `false` | Managed by the checkbox. |
| `autostart_delay` | `120` | Delay in seconds after login (minimum 30). |
| `check_on_start` | `true` | Run the version check when the window opens. |

## Files

| Path | Meaning |
| --- | --- |
| `C:\Program Files\WindowsUpdater` | The program. |
| `%ProgramData%\WindowsUpdater\steps.ps1` | Your editable steps script. |
| `%ProgramData%\WindowsUpdater\config.json` | Settings. |
| `%ProgramData%\WindowsUpdater\state.json` | Saved version indicators. |
| `%ProgramData%\WindowsUpdater\last-report.txt` | The last final report. |
| Download folder from the script | Manual downloads. |

## Uninstallation

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1              # keeps your data
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -RemoveData  # removes everything
```

## Security notes

- The program needs administrator rights because winget/choco system-wide
  updates do; it asks for them at every start (UAC).
- The steps script is only editable by administrators (ProgramData).
- The manual download list downloads exactly the URLs written in the script.
  Review the script before enabling autostart.
- Downloads use HTTPS whenever the link does; the version check only reads
  response headers (Last-Modified / ETag / Content-Length), never file
  contents.
- Servers that send none of these indicators cannot be watched; they are
  reported in the window instead of pretending to be checked.

## Folder structure

```
Windows Updater/
├── WindowsUpdater.ps1        # Launcher (UAC at every start, then the window)
├── install.ps1               # Installer (Program Files + Start menu shortcut)
├── uninstall.ps1             # Uninstaller (keeps data by default)
├── windowsupdater/
│   ├── Core.ps1              # Config, steps, runner, version watch, autostart
│   ├── Gui.ps1               # The window (WinForms)
│   └── lang/strings.ps1      # 45 language tables (fallback: English)
├── defaults/                 # Default steps script + config
├── project_infos/            # README, LICENSE, preview
├── tests/test-core.ps1       # 49 automated tests (pwsh or Windows PowerShell)
└── NOTES.md                  # Project notes
```

## Tests

```powershell
pwsh -NoProfile -File tests/test-core.ps1        # or powershell.exe on Windows
```

52 tests cover the steps parsing/validation, the manual-download region, the
marker protocol (incl. the info status and its counter), the config
roundtrip, the version watch with a real local HTTP server, the end-to-end
update run and all language tables. The window itself (WinForms) and the
Windows Update COM part need Windows and are not part of the automated
tests.

## The "Made with Open Code (AI)" standard

Projects by author Open Code (AI) with co-author @FriendlyHacker follow this
self-imposed standardized norm and are therefore easily combinable:

- everything is written in English,
- every file starts with the line `Made with Open Code (AI) for the world`,
- the project ships under CC0 1.0 unless stated otherwise,
- web UIs share one CSS layout system and the automatic translation standard,
- non-web tools share the same packaging, documentation and preview structure,
- a `project_infos/` folder contains README, license and a static preview,
- the work is released without copyright reservations.

## License

Windows Updater is released into the public domain under **CC0 1.0
Universal**. See `LICENSE` for the full text.
