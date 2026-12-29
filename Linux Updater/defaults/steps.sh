#!/usr/bin/env bash
# Made with Open Code (AI) for the world
# ============================================================================
# Linux Updater - editable update steps
# ============================================================================
# This script is started by Linux Updater with root permissions.
# Every step is independent: if one step fails, the next step still runs and
# the final report lists the result of all steps.
#
# Step results have FOUR states:
#   ok      = ran successfully
#   failed  = errors occurred (ignored; the next steps still run)
#   skipped = explicitly skipped by a step
#   info    = nothing to do / program not installed - NEITHER success NOR
#             error. Project rule: neutral outcomes are always INFO.
#
# You can edit this file directly with:
#     sudo linuxupdater customise
# or with the "Edit steps" button in the Linux Updater window.
#
# The @@... lines are progress markers for the Linux Updater window. Keep them
# if you want the progress bar and the step list to work.
# ============================================================================

set +e

TOTAL=10
STEP_INDEX=0
OK=0
FAILED=0
SKIPPED=0
INFO=0

step_begin() {
    printf '@@STEP_BEGIN|%s\n' "$*"
}

step_end() {
    printf '@@STEP_END|%s|%s\n' "$1" "$2"
}

progress() {
    printf '@@PROGRESS|%s\n' "$1"
}

note() {
    printf '@@NOTE|%s\n' "$*"
}

# ----------------------------------------------------------------------------
# Run one step. The command output is shown in the collapsible output panel.
# A failure is recorded but never stops the remaining steps.
# ----------------------------------------------------------------------------
run_step() {
    local name="$1"
    shift
    STEP_INDEX=$((STEP_INDEX + 1))
    step_begin "$name"
    progress $(((STEP_INDEX - 1) * 100 / TOTAL))
    "$@"
    local rc=$?
    if [ "$rc" -eq 0 ]; then
        step_end "$name" ok
        OK=$((OK + 1))
    else
        step_end "$name" failed
        FAILED=$((FAILED + 1))
        note "$name failed with exit code $rc - continuing with the next step."
    fi
    progress $((STEP_INDEX * 100 / TOTAL))
    return 0
}

# Like run_step, but a missing program is reported as "skipped" instead of
# "failed". This is used for Flatpak, Snap and OpenCode.
run_optional() {
    local name="$1"
    shift
    if ! command -v "$1" >/dev/null 2>&1; then
        STEP_INDEX=$((STEP_INDEX + 1))
        step_begin "$name"
        note "$1 is not installed - nothing to do (info)."
        step_end "$name" info
        INFO=$((INFO + 1))
        progress $((STEP_INDEX * 100 / TOTAL))
        return 0
    fi
    run_step "$name" "$@"
}

# ----------------------------------------------------------------------------
# Notifications (best effort). The desktop notification is used when possible,
# otherwise "wall" writes to the terminals of logged-in users.
# ----------------------------------------------------------------------------
notify() {
    local message="$*"
    note "$message"
    if command -v logger >/dev/null 2>&1; then
        logger -t linuxupdater "$message" 2>/dev/null
    fi
    if [ "${LINUXUPDATER_NOTIFY:-1}" != "1" ]; then
        return 0
    fi
    if command -v notify-send >/dev/null 2>&1; then
        notify-send "Linux Updater" "$message" 2>/dev/null && return 0
    fi
    if command -v wall >/dev/null 2>&1; then
        printf 'Linux Updater: %s\n' "$message" | wall 2>/dev/null
    fi
    return 0
}

# ----------------------------------------------------------------------------
# Steps
# ----------------------------------------------------------------------------
root_step() {
    if [ "$(id -u)" -ne 0 ]; then
        echo "This step needs root permissions. Please start Linux Updater with sudo or pkexec."
        return 1
    fi
    echo "Running as root. 'sudo su' is not needed inside this script."
}

update_system() {
    if command -v apt-get >/dev/null 2>&1; then
        export DEBIAN_FRONTEND=noninteractive
        apt-get update &&
            apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold upgrade
        return $?
    fi
    if command -v dnf >/dev/null 2>&1; then
        dnf -y upgrade
        return $?
    fi
    if command -v pacman >/dev/null 2>&1; then
        pacman -Syu --noconfirm
        return $?
    fi
    echo "No supported package manager found (apt-get, dnf or pacman)."
    return 1
}

appimage_tool_path() {
    printf '%s/appimageupdatetool.AppImage\n' "${LINUXUPDATER_TOOLS:-/opt/linuxupdater/tools}"
}

install_appimageupdate() {
    local dir tool arch url temp
    dir="${LINUXUPDATER_TOOLS:-/opt/linuxupdater/tools}"
    tool="$dir/appimageupdatetool.AppImage"
    temp="$tool.download"
    mkdir -p "$dir" || return 1

    case "$(uname -m)" in
        x86_64|amd64) arch="x86_64" ;;
        aarch64|arm64) arch="aarch64" ;;
        armv7l|armhf) arch="armhf" ;;
        i386|i686) arch="i686" ;;
        *)
            echo "Unsupported architecture: $(uname -m)"
            return 1
            ;;
    esac

    url="https://github.com/AppImageCommunity/AppImageUpdate/releases/latest/download/appimageupdatetool-${arch}.AppImage"
    echo "Downloading AppImageUpdate tool: $url"
    rm -f "$temp"
    if command -v curl >/dev/null 2>&1; then
        curl -fL --retry 3 --connect-timeout 20 -o "$temp" "$url" || true
    elif command -v wget >/dev/null 2>&1; then
        wget -O "$temp" "$url" || true
    else
        echo "curl or wget is required to download AppImageUpdate."
        return 1
    fi

    if [ -s "$temp" ]; then
        mv -f "$temp" "$tool"
        chmod 755 "$tool"
        echo "AppImageUpdate tool installed at $tool"
        return 0
    fi
    rm -f "$temp"
    if [ -x "$tool" ]; then
        echo "Download failed, keeping the existing AppImageUpdate tool."
        return 0
    fi
    echo "AppImageUpdate tool could not be installed."
    return 1
}

update_appimages() {
    local tool file updated=0 failed=0
    tool="$(appimage_tool_path)"
    if [ ! -x "$tool" ]; then
        echo "AppImageUpdate tool is not available."
        return 1
    fi

    echo "Updating the AppImageUpdate tool itself (best effort)."
    APPIMAGE_EXTRACT_AND_RUN=1 "$tool" -y "$tool" >/dev/null 2>&1 || true

    while IFS= read -r file; do
        case "$file" in
            */linuxupdater/tools/*) continue ;;
        esac
        echo "Checking: $file"
        if APPIMAGE_EXTRACT_AND_RUN=1 "$tool" -y "$file"; then
            updated=$((updated + 1))
        else
            failed=$((failed + 1))
            echo "No update applied: $file"
        fi
    done < <(find /opt /usr/local/bin /home -type f -iname '*.AppImage' 2>/dev/null)

    echo "AppImages checked: updated $updated, not updated or failed $failed."
    return 0
}

manual_downloads() {
    local dir entry name url filename ok=0 failed=0
    dir="${LINUXUPDATER_DOWNLOAD_DIR:-/var/lib/linuxupdater/downloads}"
    mkdir -p "$dir" || return 1
    if [ "${#DOWNLOADS[@]}" -eq 0 ]; then
        echo "No manual downloads configured."
        return 0
    fi
    for entry in "${DOWNLOADS[@]}"; do
        [ -z "$entry" ] && continue
        name="${entry%%|*}"
        url="${entry#*|}"
        if [ "$name" = "$entry" ] || [ -z "$url" ]; then
            echo "Invalid download entry (expected Name|URL): $entry"
            failed=$((failed + 1))
            continue
        fi
        filename="${url%%\?*}"
        filename="${filename##*/}"
        [ -z "$filename" ] && filename="download"
        echo "Downloading $name -> $dir/$filename"
        if command -v curl >/dev/null 2>&1; then
            curl -fL --retry 3 --connect-timeout 20 -o "$dir/$filename" "$url"
        elif command -v wget >/dev/null 2>&1; then
            wget -O "$dir/$filename" "$url"
        else
            echo "curl or wget is required for manual downloads."
            failed=$((failed + 1))
            continue
        fi
        if [ $? -eq 0 ]; then
            notify "Downloaded: $name"
            ok=$((ok + 1))
        else
            notify "Download failed: $name"
            failed=$((failed + 1))
        fi
    done
    echo "Manual downloads: $ok ok, $failed failed."
    [ "$failed" -eq 0 ]
}

# ----------------------------------------------------------------------------
# Flatpak + Bazaar + snapd + Snap Store setup.
# On Mint, SteamOS, Bazzite and Raspberry Pi OS the system brings its own
# store setup - nothing is installed there (info). Everywhere else missing
# pieces are installed: flatpak, the Bazaar Flatpak store manager
# (io.github.kolunmi.Bazaar), snapd and the Snap Store.
# ----------------------------------------------------------------------------
is_store_distro() {
    local id id_like pretty
    id=""
    id_like=""
    pretty=""
    if [ -r /etc/os-release ]; then
        # shellcheck disable=SC1091
        . /etc/os-release
    fi
    case " $id $id_like " in
        *" mint "*|*" steamos "*|*" bazzite "*|*" raspbian "*)
            return 0
            ;;
    esac
    case "$pretty" in
        *"Raspberry Pi OS"*|*"Linux Mint"*|*"SteamOS"*|*"Bazzite"*)
            return 0
            ;;
    esac
    return 1
}

ensure_flatpak_bazaar() {
    if is_store_distro; then
        echo "Mint, SteamOS, Bazzite or Raspberry Pi OS detected - the own store setup stays untouched."
        return 0
    fi

    if ! command -v flatpak >/dev/null 2>&1; then
        echo "Installing flatpak..."
        if command -v apt-get >/dev/null 2>&1; then
            export DEBIAN_FRONTEND=noninteractive
            apt-get install -y flatpak
        elif command -v dnf >/dev/null 2>&1; then
            dnf install -y flatpak
        elif command -v pacman >/dev/null 2>&1; then
            pacman -S --noconfirm flatpak
        else
            echo "No supported package manager for the flatpak installation."
            return 1
        fi
    else
        echo "flatpak is already installed."
    fi

    if command -v flatpak >/dev/null 2>&1; then
        # The flathub remote has to exist BEFORE Bazaar is installed. On
        # Debian/Ubuntu (apt), Fedora (dnf) and Arch (pacman) this works the
        # same way; the flathub.flatpakrepo file pulls in the GPG key needed
        # for the Bazaar install below.
        echo "Making sure the flathub repository exists..."
        flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo || true
        echo "Installing the Bazaar Flatpak store manager (io.github.kolunmi.Bazaar) if missing..."
        flatpak install -y --noninteractive flathub io.github.kolunmi.Bazaar || true
    fi
    return 0
}

ensure_snapd_store() {
    if is_store_distro; then
        echo "Mint, SteamOS, Bazzite or Raspberry Pi OS detected - the own store setup stays untouched."
        return 0
    fi

    if ! command -v snap >/dev/null 2>&1; then
        echo "Installing snapd..."
        if command -v apt-get >/dev/null 2>&1; then
            export DEBIAN_FRONTEND=noninteractive
            apt-get install -y snapd
        elif command -v dnf >/dev/null 2>&1; then
            dnf install -y snapd
        elif command -v pacman >/dev/null 2>&1; then
            pacman -S --noconfirm snapd
        else
            echo "No supported package manager for the snapd installation."
            return 1
        fi
        if command -v systemctl >/dev/null 2>&1; then
            systemctl enable --now snapd.socket || true
            systemctl enable --now snapd.service || true
        fi
        # Classic snaps need the /snap symlink on some distributions.
        if [ ! -e /snap ] && [ -d /var/lib/snapd/snap ]; then
            ln -sf /var/lib/snapd/snap /snap || true
        fi
    else
        echo "snapd is already installed."
    fi

    if command -v snap >/dev/null 2>&1; then
        echo "Waiting a moment for snapd to be ready..."
        local i
        for i in 1 2 3 4 5 6; do
            snap version >/dev/null 2>&1 && break
            sleep 2
        done
        echo "Installing the Snap Store if missing..."
        snap install snap-store || true
    fi
    return 0
}

# ----------------------------------------------------------------------------
# Distrobox containers are updated as the LAST step.
#
# distrobox upgrade -a updates EVERY container AND all the applications
# that are installed INSIDE the containers through their package
# manager (apt/dnf/pacman inside the container).
#
# IMPORTANT: distrobox containers are PER USER. This script runs as
# root, and root owns no containers - running the upgrade as root would
# find nothing and silently do exactly zero. The step therefore runs
# as the account that started Linux Updater (SUDO_USER); on a plain
# root run it falls back to the first human desktop account.
# ----------------------------------------------------------------------------
update_distrobox() {
    local user="${LINUXUPDATER_USER:-${SUDO_USER:-}}"
    if [ -z "$user" ] || [ "$user" = "root" ]; then
        user="$(awk -F: '$3 >= 1000 && $3 < 60000 && $7 !~ /(nologin|false)$/ {print $1; exit}' /etc/passwd 2>/dev/null)"
    fi
    if [ -z "$user" ] || ! id "$user" >/dev/null 2>&1; then
        # No user account at all: keep the old behaviour.
        distrobox upgrade -a
        return $?
    fi
    local uid runtime
    uid="$(id -u "$user")"
    runtime="/run/user/$uid"
    echo "Updating every distrobox container of user '$user' - the container"
    echo "operating system AND all applications installed inside them."
    if [ -d "$runtime" ]; then
        runuser -u "$user" -- env XDG_RUNTIME_DIR="$runtime" distrobox upgrade -a
    else
        runuser -u "$user" -- distrobox upgrade -a
    fi
    return $?
}

# ----------------------------------------------------------------------------

# ============================================================================
# MANUAL DOWNLOADS - separate section
# ============================================================================
# Add one entry per line in the form:
#     "Name|https://example.com/file.AppImage"
# The files are saved in the folder configured in Linux Updater.
# Notifications are sent after each successful or failed download.
# ============================================================================
DOWNLOADS=(
    # "Example Tool|https://example.com/Example-Tool.AppImage"
)
# ============================================================================

# ----------------------------------------------------------------------------
# Run everything
# ----------------------------------------------------------------------------
run_step "Root shell" root_step
run_step "System packages" update_system
run_step "Flatpak + Bazaar setup" ensure_flatpak_bazaar
run_step "snapd + Snap Store setup" ensure_snapd_store
run_optional "Flatpak" flatpak update -y
run_optional "Snap" snap refresh
run_optional "OpenCode" opencode upgrade
run_step "AppImageUpdate tool" install_appimageupdate
run_step "AppImages" update_appimages
# "Manual downloads" is NO LONGER a step of the run itself: the GUI
# downloads the DOWNLOADS list at the very END of the update flow (after
# the self-updating programs opened), confirmed by the user, and then
# asks whether to open the download folder. Users who want the old
# behaviour can simply re-add the line:
#     run_step "Manual downloads" manual_downloads
if command -v distrobox >/dev/null 2>&1; then
    run_step "Distrobox containers" update_distrobox
else
    STEP_INDEX=$((STEP_INDEX + 1))
    step_begin "Distrobox containers"
    note "distrobox is not installed - nothing to do (info)."
    step_end "Distrobox containers" info
    INFO=$((INFO + 1))
    progress $((STEP_INDEX * 100 / TOTAL))
fi

progress 100
printf '@@SUMMARY|%s|%s|%s|%s\n' "$OK" "$FAILED" "$SKIPPED" "$INFO"
printf '@@DONE|%s ok, %s failed, %s skipped, %s info.\n' "$OK" "$FAILED" "$SKIPPED" "$INFO"

# Errors are intentionally ignored so that the report is always produced.
exit 0
