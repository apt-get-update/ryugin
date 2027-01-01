# Ryūgin for Sailfish OS (aarch64): a native Silica UI on Keel (Silica on Qt 6, our fork),
# Qt 6 (6.8) from the Chum testing repo. Built by make phone: see README.adoc,
# "Sailfish OS". For Reef (build.sh reef): --define "reef 1" leaves out what its review
# refuses: the Settings › Apps entry (a file outside the app's paths).
Name:       ryugin
Version:    2.4.0
Release:    1
Summary:    Navidrome player with synced lyrics (Go + Qt 6 QML)
License:    AGPL-3.0-or-later
URL:        https://github.com/apt-get-update/ryugin
BuildRequires: pkgconfig(Qt6Widgets)
BuildRequires: pkgconfig(Qt6Qml)
BuildRequires: qt6-qtdeclarative-devel
BuildRequires: qt6-qtmultimedia-devel
BuildRequires: qt6-qtshadertools
BuildRequires: pkgconfig(gstreamer-1.0)
BuildRequires: pkgconfig(libpulse)
Requires:   shipwright-keel-silica >= 0.1.0-36.21
Requires:   shipwright-keel-sailfishapp >= 0.1.0-17.2
# Nemo.Ngf: the haptics (Silica's pulley, the player's tick); without it they are silently gone.
Requires:   shipwright-keel-nemo-compat
Requires:   qt6-qtdeclarative
Requires:   qt6-qtmultimedia
Requires:   qt6-qtimageformats
Requires:   qt6-qtwayland
# Keel's build of the keyboard's plugin: Chum's does not tell the keyboard's size (fields stay under it).
Requires:   shipwright-keel-maliit >= 1.0.1-2

%description
A Navidrome player after SPlayer-Next: library, fullscreen player with synced lyrics,
colours from the cover, MPRIS for the lock screen.

# This description section includes metadata for SailfishOS:Chum, see
# https://github.com/sailfishos-chum/main/blob/main/Metadata.md
%if 0%{?_chum}
Title: Ryūgin
Type: desktop-application
DeveloperName: apt-get-update
Categories:
 - AudioVideo
 - Audio
 - Player
Custom:
  Repo: https://github.com/apt-get-update/ryugin
PackageIcon: https://github.com/apt-get-update/ryugin/raw/master/packaging/sailfish/icons/172.png
Screenshots:
 - https://github.com/apt-get-update/ryugin/raw/master/docs/screenshots/phone-home.webp
 - https://github.com/apt-get-update/ryugin/raw/master/docs/screenshots/phone-album.webp
 - https://github.com/apt-get-update/ryugin/raw/master/docs/screenshots/phone-playing.webp
 - https://github.com/apt-get-update/ryugin/raw/master/docs/screenshots/phone-lyrics.webp
%endif

%prep
# Built by packaging/sailfish/build.sh on the build machine, from the source tree (%{src}).

%build
[ -x %{src}/%{name} ] || { echo "run packaging/sailfish/build.sh (make phone): it builds %{name} first" >&2; exit 1; }

%install
cd %{src}
install -Dm755 %{name} %{buildroot}%{_bindir}/%{name}
install -d %{buildroot}%{_datadir}/%{name}
cp -r qml qml-sailfish %{buildroot}%{_datadir}/%{name}/ # qml-sailfish/ uses qml/'s Api, Player, Theme
install -m644 packaging/sailfish/icons/172.png %{buildroot}%{_datadir}/%{name}/qml-sailfish/icon.png # the About page's: a link in the repo
%if !0%{?probes}
rm -rf %{buildroot}%{_datadir}/%{name}/qml-sailfish/debug # tests/silica.sh's probes: PROBES=1 keeps them
%endif
rm %{buildroot}%{_datadir}/%{name}/qml/translations/*.ts # the .qm only
find %{buildroot} -name .claude -prune -exec rm -rf {} + # a tool's scratch folders, if any
install -Dm644 packaging/sailfish/%{name}.desktop %{buildroot}%{_datadir}/applications/%{name}.desktop
%if !0%{?reef}
# Settings › Apps › Ryūgin: the cache, its size, clearing it.
install -Dm644 packaging/sailfish/settings/%{name}.json %{buildroot}%{_datadir}/jolla-settings/entries/%{name}.json
install -Dm644 packaging/sailfish/settings/settings.qml %{buildroot}%{_datadir}/%{name}/settings/settings.qml
%endif
for n in 86 108 128 172; do
    install -Dm644 packaging/sailfish/icons/$n.png %{buildroot}%{_datadir}/icons/hicolor/${n}x${n}/apps/%{name}.png
done

%files
%{_bindir}/%{name}
%{_datadir}/%{name}
%{_datadir}/applications/%{name}.desktop
%if !0%{?reef}
%{_datadir}/jolla-settings/entries/%{name}.json
%endif
%{_datadir}/icons/hicolor/*/apps/%{name}.png
