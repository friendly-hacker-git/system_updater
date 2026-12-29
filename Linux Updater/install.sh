#!/usr/bin/env bash
# Made with Open Code (AI) for the world
set -euo pipefail

PROJECT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFIX="${PREFIX:-/usr}"
DESTDIR="${DESTDIR:-}"

LIBDIR="$DESTDIR$PREFIX/lib/linuxupdater"
BINDIR="$DESTDIR$PREFIX/bin"
APPDIR="$DESTDIR$PREFIX/share/applications"
DATADIR="$DESTDIR$PREFIX/share/linuxupdater"
DOCDIR="$DESTDIR$PREFIX/share/doc/linuxupdater"

if [ -z "$DESTDIR" ] && [ "$(id -u)" -ne 0 ]; then
    printf 'install: root permissions are required (run with sudo).\n' >&2
    exit 1
fi

install -d -m 0755 "$LIBDIR/linuxupdater" "$BINDIR" "$APPDIR" "$DATADIR/defaults" "$DOCDIR"
install -m 0755 "$PROJECT/launcher" "$LIBDIR/launcher"
install -m 0644 "$PROJECT"/linuxupdater/*.py "$LIBDIR/linuxupdater/"
install -m 0644 "$PROJECT/defaults/steps.sh" "$DATADIR/defaults/steps.sh"
install -m 0644 "$PROJECT/defaults/config.json" "$DATADIR/defaults/config.json"
install -m 0644 "$PROJECT/packaging/package-common.sh" "$DATADIR/package-common.sh"
install -m 0644 "$PROJECT/linuxupdater.desktop" "$APPDIR/linuxupdater.desktop"
sed -i "s|/usr/bin/linuxupdater|$PREFIX/bin/linuxupdater|g" "$APPDIR/linuxupdater.desktop"
install -m 0644 "$PROJECT/project_infos/README.md" "$DOCDIR/README.md"
install -m 0644 "$PROJECT/project_infos/LICENSE" "$DOCDIR/LICENSE"
ln -sfn "../lib/linuxupdater/launcher" "$BINDIR/linuxupdater"

if [ -z "$DESTDIR" ]; then
    install -d -m 0755 /etc/linuxupdater /var/lib/linuxupdater /var/lib/linuxupdater/downloads
    install -d -m 0755 /var/log/linuxupdater /opt/linuxupdater/tools
    if [ ! -f /etc/linuxupdater/config.json ]; then
        install -m 0600 "$PROJECT/defaults/config.json" /etc/linuxupdater/config.json
    fi
    if [ ! -f /etc/linuxupdater/steps.sh ]; then
        install -m 0755 "$PROJECT/defaults/steps.sh" /etc/linuxupdater/steps.sh
    fi
    "$BINDIR/linuxupdater" apply >/dev/null 2>&1 || true
fi

printf 'Linux Updater installed to %s\n' "$PREFIX"
printf 'Start the GUI with: pkexec linuxupdater --gui\n'
printf 'Run an update with: sudo linuxupdater update\n'
printf 'Edit the steps with: sudo linuxupdater customise\n'
