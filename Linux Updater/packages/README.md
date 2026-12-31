# Linux Updater packages

Made with Open Code (AI) for the world

| System | Package |
| --- | --- |
| Debian | `Linux_Updater_Debian.deb` |
| Ubuntu | `Linux_Updater_Ubuntu.deb` |
| Fedora | `Linux_Updater_Fedora.rpm` |
| Arch Linux | `Linux_Updater_Arch.pkg.tar.zst` |

## Install

```sh
# Debian / Ubuntu
sudo apt install "./Linux_Updater_Debian.deb"

# Fedora
sudo dnf install "./Linux_Updater_Fedora.rpm"

# Arch Linux
sudo pacman -U "./Linux_Updater_Arch.pkg.tar.zst"
```

All packages install the same files:

- `/usr/bin/linuxupdater`
- `/usr/lib/linuxupdater/` (program)
- `/usr/share/applications/linuxupdater.desktop`
- `/usr/share/linuxupdater/defaults/` (default config and steps)
- `/usr/share/doc/linuxupdater/` (documentation)

The first installation creates:

- `/etc/linuxupdater/config.json`
- `/etc/linuxupdater/steps.sh`
- `/var/lib/linuxupdater/downloads`
- `/var/log/linuxupdater`
- `/opt/linuxupdater/tools`

Existing configuration and steps files are never overwritten during an upgrade.

## Start

```sh
pkexec linuxupdater --gui      # desktop window
sudo linuxupdater update       # run the steps in the terminal
sudo linuxupdater customise    # edit the steps in nano
linuxupdater config show       # show the configuration
```

## Dependencies

The packages pull in Python 3, GTK 3, `curl`, `nano`, `libnotify` and `pkexec`.
Flatpak and Snap are optional: the steps report them as skipped when the
program is not installed.

## Autostart

Autostart is **off by default**. Enable it in the GUI settings or with:

```sh
sudo linuxupdater config set autostart true
sudo linuxupdater config set autostart_delay 300
```

This creates `/etc/systemd/system/linuxupdater-autostart.service`. The delay is
a plain `sleep` before the update starts, so the boot is not delayed.

## Verify the packages

```sh
sha256sum -c SHA256SUMS
```

## Notes

- Updates need root permissions. The desktop entry uses `pkexec`.
- Every step is independent. A failed step is recorded and the remaining steps
  still run. The final report lists ok, failed and skipped steps.
- The manual download list is a separate section inside `steps.sh`.
- Removing a package disables and removes the autostart unit. Your
  configuration, steps and downloads are kept. Purging the Debian package also
  removes `/etc/linuxupdater`, `/var/lib/linuxupdater`, `/var/log/linuxupdater`
  and `/opt/linuxupdater`.

## License

CC0 1.0 Universal. See `LICENSE`.
