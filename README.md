# System Updater

Made with Open Code (AI) for the world
One project, two updaters: a complete update run for **Linux**
(apt/dnf/pacman, Flatpak, Snap, AppImages, manual download watch list)
and for **Windows** (winget, Chocolatey, Windows updates, Microsoft
Store scan). Both interfaces can run on a schedule.

## Status overview
| Subproject | Status | Version |
| --- | --- | --- |
| Linux Updater | Beta | 1.1.5 |
| Windows Updater | Early Alpha | 1.2.0 |

---

<!-- merged subproject readme: Linux Updater -->

# Linux Updater

Made with Open Code (AI) for the world

> **Status: Beta** - the complete update run (system packages, Flatpak,
> Snap, AppImages, Docker maintenance, own updaters, manual downloads,
> schedules and the GTK/terminal interfaces) is complete and tested;
> broader hardware and distribution testing continues. Bug reports
> welcome, commits appreciated.


*This Program has* **NO COPYRIGHT** *protection and is* **FREE TO USE** *for*
*everyone!*
*Feel free to use it however you want!*

*But think of: Supporting* **this original** *and committing code to it for*
*making it better will make* **EVERYBODY** *profit.*
*To copy and improve this program just for yourself is fine too but egoistic.*



I bet that 99% of you all out there don't update their systems correctly!

Most of you might just update their system packages with
"sudo apt update && sudo apt upgrade -y". Some might also update their
flatpaks with "flatpak update -y" and maybe al,so with "sudo snap refresh"
with the help of their system updaters. But who of you really does do these
commands by hand? Do you REALLY update it all?

Who of you thinks about their docker containers or their containers of distro box?
Who of you updates the appimages on your systems or uses an appimage updater?
Who of you really knows what programms are installed via a repository and what
software is needed to be updated manually by downloading a new software package
from a website?


Let's be true to each other: Doing updates can meanhard work and a lot of thinking
like going to unifersity and when you finished you can start again at the very
beginning where you started.
In todays world late updates can mean the dead of your system and full system
vulnerability. Do you really want that?



But today is your lucky day!
This small but very powerful tool does it all for you completely automatically!
It gives you  all the info you need and updates most of your software automatically
and if you want even at scheduled times!
It doesn't force you like windows does but it helps you where ever it can.


Keep your home PC your home server or your business server safe and allways up to date
with ease and safe a lot of time.


You found a missing feasture or a bug?
Simply fix it and commit your code or report it!






Linux Updater runs one configurable update script and shows the result in a GTK
window with a progress bar and a collapsible command output. It updates system
packages with `apt`, `dnf` or `pacman`, Flatpak, Snap and OpenCode, installs
AppImageUpdate, scans for AppImages, and handles a separate list of manual
downloads. Every step is independent: a failure is recorded, the remaining
steps still run, and a final report lists what happened.

The update steps are a normal shell script. You can edit them in the GUI or with
`sudo linuxupdater customise` (nano).

## Features

- GTK 3 window with progress bar, step list and collapsible output.
- The window follows the system colour scheme (dark mode -> dark
  window, light mode -> light window; read from the freedesktop portal
  with KDE's kdeglobals as a fallback, so it also works on desktops
  where GTK alone would stay light - fixed in 1.1.2).
- **Fixed in 1.1.3 (GUI as root):** the elevated window adopts the
  desktop session it was started from (sudo AND pkexec, X11 and
  Wayland) - no more dbind/accessibility warnings, no more crash when
  started from the application launcher. Starting `linuxupdater --gui`
  WITHOUT sudo now elevates itself through pkexec instead of just
  printing an error.
- **Fixed in 1.1.3 (everything desktop-related runs as YOUR user, never
  as root):** opening the log folder and the download folder, and
  launching the self-updating programs, uses the desktop account's
  session (runuser). Before, a root file manager refused to start
  (Dolphin's "do not run with sudo" warning) or failed silently.
- **Fixed in 1.1.3 (frozen window):** the Docker container maintenance
  after the final report runs in a background thread - `docker stop` /
  `docker pull` can take minutes and froze the whole window right
  after clicking "OK" on the report.
- **Fixed in 1.1.3 (software sources window):** all six tabs (including
  "Own updater") are really shown and filled now - the pages were added
  after the window was already on screen, so they stayed invisible:
  the counts line appeared, the lists below remained empty and the
  "Own updater" tab seemed missing. Own-updater commands with
  arguments ("tool --update") are now shell-split (before, the whole
  line was treated as ONE program name and every launch failed).
- **Fixed in 1.1.4 (GUI start from the application menu):** GTK opens
  its display connection the moment it is loaded, but pkexec strips the
  session environment - so after a menu start GTK was already dead when
  the session was adopted and the window never appeared. The session
  environment (display AND desktop identification variables like
  XDG_CURRENT_DESKTOP / KDE_FULL_SESSION, read from your session
  processes) is now restored in `linuxupdater/sessionenv.py` BEFORE
  anything loads GTK.
- **Fixed in 1.1.4 (status bar and final report cover the WHOLE run):**
  the Docker container maintenance, the self-updating programs and the
  manual downloads now appear as steps in the step list, drive the
  progress bar (the steps script owns the first 60 %, the phases take
  it to 100 %) and land in the final report. Before, the bar and the
  report claimed completion right after the last step while Docker and
  everything after it was still pending.
- **Fixed in 1.1.4 ("Open log folder" / download folder):** folders open
  through the freedesktop FileManager1 D-Bus interface, which every
  current file manager (Dolphin, Nautilus, ...) answers directly - the
  plain `xdg-open` call failed silently on current KDE (legacy
  kfmclient path). `gio open` and `xdg-open` stay as fallbacks.
- **Fixed in 1.1.5 (log folder opened as a file):** the `dbus-send` URI
  argument contained extra quotes, so Dolphin received a relative path
  (`"file:/var/log/linuxupdater"`) and opened it as a file instead of the
  folder. The `file://` URI is now passed unquoted; verified live with
  Dolphin on KDE 6.
- Start button and cancel button; the update runs in a background thread.
- Editable shell script for all steps.
- System packages: `apt-get update && apt-get upgrade`, `dnf upgrade` or
  `pacman -Syu` depending on the distribution.
- Flatpak, Snap and OpenCode are updated when they are installed; a missing
  program is reported as **info** (nothing to do - neither success nor error).
- **Store setup step**: on everything except Mint, SteamOS, Bazzite and
  Raspberry Pi OS, missing store pieces are installed automatically -
  flatpak, the Bazaar Flatpak store manager (`io.github.kolunmi.Bazaar`),
  snapd and the Snap Store. On those four distributions the own store
  setup stays untouched.
- **Distrobox containers** are updated in the LAST step: `distrobox
  upgrade -a` runs INSIDE every container and updates the container
  operating system AND all applications installed inside the containers
  through their package manager (info when distrobox is not installed).
  Since 1.1.1 the step runs AS THE USER who started Linux Updater
  (SUDO_USER, fallback: the first human desktop account) with
  XDG_RUNTIME_DIR set - distrobox containers are PER USER, so the old
  root run silently found NOTHING. Existing installations: reset the
  steps file once (GUI button) or replace the distrobox line manually
  to get the improved step.
- **Pre-update notice**: before the run starts, a small window ("Go" /
  "Abort") asks you to close virtual machines, containers and open
  programs first.
- **"Identify software sources"**: lists where the installed software
  comes from - system software (apt / dnf / pacman repositories),
  Flatpaks, Snaps, AppImages and other sources (foreign packages such as
  AUR builds, pipx / pip user packages). The window also has an
  **"Own updater"** tab: there you list software that updates ITSELF
  (its own update function in the program). After an update run the
  window offers to open these programs one by one so they can update
  themselves - every opening is confirmed INDIVIDUALLY so the computer
  is never overloaded.
- AppImageUpdate is installed from the official GitHub release and used to
  update AppImages found under `/opt`, `/usr/local/bin` and `/home`.
- Separate manual download section in the script: `Name|URL` entries, downloads
  into a configurable folder, with notifications.
- Optional automatic updates: run after system start (with delay) or at fixed times.
- Fixed schedules support weekday, week-of-month, and month selection.
- Optional automatic reboot after a successful automatic update.
- Errors are ignored per step and summarised at the end.
- Packages for Debian, Ubuntu, Fedora and Arch Linux.
- No telemetry, no cloud service, no database.

## Installation

### Packages

The ready-made packages are in `packages/`:

| System | File |
| --- | --- |
| Debian | `Linux_Updater_Debian.deb` |
| Ubuntu | `Linux_Updater_Ubuntu.deb` |
| Fedora | `Linux_Updater_Fedora.rpm` |
| Arch Linux | `Linux_Updater_Arch.pkg.tar.zst` |

```sh
sudo apt install "./Linux_Updater_Debian.deb"
sudo dnf install "./Linux_Updater_Fedora.rpm"
sudo pacman -U "./Linux_Updater_Arch.pkg.tar.zst"
```

### From source

```sh
sudo ./install.sh
```

The installer also honours `PREFIX=` and `DESTDIR=` for custom installations.

The installer copies the program to `/usr/lib/linuxupdater`, creates
`/usr/bin/linuxupdater`, installs the desktop entry and seeds the configuration
and steps files.

## Usage

```sh
pkexec linuxupdater --gui      # desktop window
sudo linuxupdater update       # run the update in the terminal
sudo linuxupdater update --autostart   # used by boot/fixed schedule
sudo linuxupdater schedule show
sudo linuxupdater schedule set enabled true
sudo linuxupdater schedule set mode fixed
sudo linuxupdater schedule set reboot_after true
sudo linuxupdater schedule add --time 03:30 --days 1-5 --weeks 1-5 --months 1-12
sudo linuxupdater customise    # edit /etc/linuxupdater/steps.sh in nano
linuxupdater config show       # show configuration
sudo linuxupdater config set download_dir /home/user/Downloads
sudo linuxupdater config set autostart true
sudo linuxupdater config set autostart_delay 300
sudo linuxupdater config set schedule_mode boot
sudo linuxupdater config set reboot_after false
sudo linuxupdater config set notify false
sudo linuxupdater reset-steps  # restore the default steps
```

The desktop entry starts the GUI through `pkexec`, so the normal desktop
password dialog is used.

## The steps script

The default file is installed at `/etc/linuxupdater/steps.sh`. It is a normal
bash script. The GUI editor validates it with `bash -n` before saving, so a typo
cannot break the next run.

The script prints progress markers that the GUI understands:

| Marker | Meaning |
| --- | --- |
| `@@STEP_BEGIN\|Name` | A step started. |
| `@@STEP_END\|Name\|ok` | The step finished with `ok`, `failed` or `skipped`. |
| `@@PROGRESS\|42` | Progress in percent. |
| `@@NOTE\|text` | A note for the output panel. |
| `@@SUMMARY\|ok\|failed\|skipped` | Final counters. |
| `@@DONE\|text` | Final text. |

Everything else is shown as normal command output. The helper functions
`run_step` and `run_optional` in the default script take care of the markers,
the counters and the "continue after an error" behaviour.

### Manual downloads

The script contains a separate section:

```bash
DOWNLOADS=(
    "Example Tool|https://example.com/Example-Tool.AppImage"
)
```

Each entry is downloaded into the folder configured in Linux Updater
(`download_dir`, default `/var/lib/linuxupdater/downloads`). After each download
a notification is sent. If `notify-send` is not available or has no desktop
session, the script falls back to `wall`.

### AppImageUpdate

The script downloads the official `appimageupdatetool` AppImage for the current
architecture from the AppImageUpdate GitHub release, stores it in
`/opt/linuxupdater/tools` and uses it to update every `*.AppImage` found under
`/opt`, `/usr/local/bin` and `/home`. AppImages without update information are
reported but do not stop the run. The tool itself is updated on a best-effort
basis.

## Automatic updates / scheduling

Automatic updates are **off by default**. Two modes are available:

- **Boot mode**: run once after system start, with a configurable delay.
  Uses `/etc/systemd/system/linuxupdater-autostart.service`.
- **Fixed mode**: run at configured times. Uses
  `/etc/systemd/system/linuxupdater-schedule.timer` and
  `/etc/systemd/system/linuxupdater-schedule.service`. The timer ticks every
  minute and runs the standard update routine only when a configured entry
  matches the current weekday, week of month (1-5), month, and time.

Schedule entries can be configured in the GUI settings and in the terminal:

```sh
sudo linuxupdater schedule add --time 03:30 --days 1-5 --weeks 1,3 --months 1-12
sudo linuxupdater schedule set reboot_after true
sudo linuxupdater schedule apply
```

Optional: **reboot after a successful automatic update**. This applies only to
scheduled/automatic runs and only when the update run exits successfully.

## Configuration

`/etc/linuxupdater/config.json` (root only, `0600`):

| Key | Default | Meaning |
| --- | --- | --- |
| `download_dir` | `/var/lib/linuxupdater/downloads` | Folder for manual downloads. |
| `autostart` | `false` | Legacy boot-mode flag (kept for compatibility). |
| `autostart_delay` | `300` | Legacy boot delay (kept for compatibility). |
| `schedule.enabled` | `false` | Enable automatic updates. |
| `schedule.mode` | `boot` | `boot` or `fixed`. |
| `schedule.boot_delay` | `300` | Delay in seconds for boot mode. |
| `schedule.reboot_after` | `false` | Reboot after successful automatic update. |
| `schedule.entries` | `[]` | Fixed schedule entries (time/days/weeks/months). |
| `notify` | `true` | Send notifications for manual downloads. |

## Security notes

- The updater needs root permissions because package managers and mounts do.
- The GUI is started through `pkexec`; the terminal commands need `sudo`.
- The steps script is writable by root only (`0755`, owned by root).
- Configuration is `0600`.
- The manual download list downloads exactly the URLs written in the script.
  Review the script before enabling autostart.
- The AppImageUpdate tool is downloaded over HTTPS from the official
  AppImageCommunity GitHub release.
- `notify-send` may fail when run from a system service; the script falls back
  to `wall` and the log file.

## Dependencies

- Python 3 and the Python standard library.
- GTK 3 via `python3-gi` / `python3-gobject` and `gir1.2-gtk-3.0` / `gtk3`.
- `curl` or `wget`, `ca-certificates`.
- `nano` for `linuxupdater customise` (any `$EDITOR` also works).
- `libnotify` for desktop notifications (optional, `wall` is the fallback).
- `pkexec` for the desktop entry. The packages depend on
  `policykit-1 | pkexec`: Debian 12 / Ubuntu 22.04 still ship the old
  `policykit-1` package, newer releases (Ubuntu 24.04+, Debian 13+)
  ship the same binary as the `pkexec` package - apt picks whichever
  exists (fixed in 1.1.2; a hard `policykit-1` dependency broke the
  installation on newer Ubuntu/Debian releases).
- `flatpak`, `snapd` and `opencode` are optional; missing programs are reported
  as skipped.

## Building the packages

```sh
./packaging/build.sh
```

The script builds all four packages into `packages/`. It needs `dpkg-deb`,
`bsdtar` and `rpmbuild`. On systems without `rpmbuild` or `bsdtar` you can pass
their paths:

```sh
RPMBUILD=/path/to/rpmbuild BSDTAR=/path/to/bsdtar ./packaging/build.sh
```

## Folder structure

```
Linux Updater/
├── launcher                  # Installed launcher
├── install.sh                # Source installer
├── linuxupdater.desktop      # Desktop entry (starts the GUI with pkexec)
├── linuxupdater/             # Python package (config, steps, runner, autostart, GUI)
├── defaults/                 # Default steps script and config
├── packaging/                # Build script, RPM spec and maintainer scripts
├── packages/                 # Finished packages
├── project_infos/            # README, LICENSE, preview
├── tests/                    # Unit tests
└── NOTES.md                  # Project notes
```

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

Linux Updater is released into the public domain under **CC0 1.0 Universal**.
See `LICENSE` for the full text.

---

<!-- merged subproject readme: Windows Updater -->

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

---
