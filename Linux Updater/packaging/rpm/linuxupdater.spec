# Made with Open Code (AI) for the world
Name:           linuxupdater
Version:        1.1.3
Release:        1
Summary:        One update run for system packages, Flatpak, Snap, OpenCode and AppImages
License:        CC0-1.0
URL:            https://opencode.ai
BuildArch:      noarch
Source0:        linuxupdater-root.tar.gz

Requires:       python3 >= 3.6
Requires:       python3-gobject
Requires:       gtk3
Requires:       curl
Requires:       ca-certificates
Requires:       nano
Requires:       polkit
Requires:       libnotify
Recommends:     flatpak
Recommends:     systemd

%description
Linux Updater runs one configurable update script with a GTK progress window and
a collapsible command output. It updates system packages with apt, dnf or
pacman, Flatpak, Snap and OpenCode, installs AppImageUpdate, scans AppImages and
handles a separate list of manual downloads. Errors are recorded per step and
summarised at the end. The update steps are an editable shell script.

%prep
rm -rf %{_builddir}/payload
mkdir -p %{_builddir}/payload
tar -xzf %{SOURCE0} -C %{_builddir}/payload

%install
rm -rf %{buildroot}
mkdir -p %{buildroot}
cp -a %{_builddir}/payload/root/. %{buildroot}/

%post
. /usr/share/linuxupdater/package-common.sh
lu_seed
lu_apply

%preun
. /usr/share/linuxupdater/package-common.sh
if [ $1 -eq 0 ]; then
    lu_remove_autostart
else
    lu_stop_autostart
fi

%files
%defattr(-,root,root,-)
/usr/bin/linuxupdater
/usr/lib/linuxupdater/
/usr/share/applications/linuxupdater.desktop
/usr/share/linuxupdater/
%doc /usr/share/doc/linuxupdater/README.md
%doc /usr/share/doc/linuxupdater/packages-README.md
%doc /usr/share/doc/linuxupdater/copyright
%license /usr/share/doc/linuxupdater/LICENSE
