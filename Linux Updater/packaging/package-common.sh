#!/bin/sh
# Made with Open Code (AI) for the world
# Shared maintainer-script helpers for all Linux Updater packages.

LU_ETC="/etc/linuxupdater"
LU_DEFAULTS="/usr/share/linuxupdater/defaults"

lu_seed() {
    mkdir -p "$LU_ETC" /var/lib/linuxupdater/downloads /var/log/linuxupdater /opt/linuxupdater/tools
    chmod 755 "$LU_ETC" /var/lib/linuxupdater /var/lib/linuxupdater/downloads /var/log/linuxupdater /opt/linuxupdater/tools
    if [ ! -f "$LU_ETC/config.json" ] && [ -f "$LU_DEFAULTS/config.json" ]; then
        install -m 600 "$LU_DEFAULTS/config.json" "$LU_ETC/config.json"
    fi
    if [ ! -f "$LU_ETC/steps.sh" ] && [ -f "$LU_DEFAULTS/steps.sh" ]; then
        install -m 755 "$LU_DEFAULTS/steps.sh" "$LU_ETC/steps.sh"
    fi
}

lu_apply() {
    if [ -x /usr/bin/linuxupdater ]; then
        /usr/bin/linuxupdater apply >/dev/null 2>&1 || true
    fi
}

lu_stop_autostart() {
    if command -v systemctl >/dev/null 2>&1; then
        systemctl stop linuxupdater-autostart.service >/dev/null 2>&1 || true
        systemctl stop linuxupdater-schedule.timer >/dev/null 2>&1 || true
        systemctl stop linuxupdater-schedule.service >/dev/null 2>&1 || true
    fi
}

lu_remove_autostart() {
    if command -v systemctl >/dev/null 2>&1; then
        systemctl disable --now linuxupdater-autostart.service >/dev/null 2>&1 || true
        systemctl disable --now linuxupdater-schedule.timer >/dev/null 2>&1 || true
        systemctl disable --now linuxupdater-schedule.service >/dev/null 2>&1 || true
    fi
    rm -f /etc/systemd/system/linuxupdater-autostart.service           /etc/systemd/system/linuxupdater-schedule.timer           /etc/systemd/system/linuxupdater-schedule.service
    if command -v systemctl >/dev/null 2>&1; then
        systemctl daemon-reload >/dev/null 2>&1 || true
    fi
}
