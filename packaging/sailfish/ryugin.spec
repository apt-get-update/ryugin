# Ryūgin for Sailfish OS (aarch64), Qt 6 (6.8) from the Chum testing repo,
# started by qt-runner. Built by make phone: see README.adoc, "Sailfish OS".
# With --define "silica 1" (SILICA=1 make phone): the native Silica UI on Keel (Silica on
# Qt 6, from Reef's repo), started directly, without qt-runner.
Name:       ryugin
Version:    1.2.0
Release:    1
Summary:    Navidrome player with synced lyrics (Go + Qt 6 QML)
License:    AGPL-3.0-or-later
URL:        https://git.neptune.one/dragon/ryugin
BuildRequires: pkgconfig(Qt6Widgets)
BuildRequires: pkgconfig(Qt6Qml)
BuildRequires: qt6-qtdeclarative-devel
BuildRequires: qt6-qtmultimedia-devel
BuildRequires: qt6-qtshadertools
%if 0%{?silica}
Requires:   shipwright-keel-silica
Requires:   shipwright-keel-sailfishapp
%else
Requires:   qt-runner
%endif
Requires:   qt6-qtdeclarative
Requires:   qt6-qtmultimedia
Requires:   qt6-qtimageformats
Requires:   qt6-qtwayland
Requires:   qt6-sfos-maliit-platforminputcontext

%description
A Navidrome player after SPlayer-Next: library, fullscreen player with synced lyrics,
colours from the cover, MPRIS for the lock screen.

%prep
# Built by packaging/sailfish/build.sh on the build machine, from the source tree (%{src}).

%build
[ -x %{src}/%{name} ] || { echo "run packaging/sailfish/build.sh (make phone): it builds %{name} first" >&2; exit 1; }

%install
cd %{src}
install -Dm755 %{name} %{buildroot}%{_bindir}/%{name}
install -d %{buildroot}%{_datadir}/%{name}
cp -r qml %{buildroot}%{_datadir}/%{name}/
%if 0%{?silica}
cp -r qml-sailfish %{buildroot}%{_datadir}/%{name}/
install -Dm644 packaging/sailfish/%{name}-silica.desktop %{buildroot}%{_datadir}/applications/%{name}.desktop
%else
install -Dm644 packaging/sailfish/%{name}.desktop %{buildroot}%{_datadir}/applications/%{name}.desktop
%endif
for n in 86 108 128 172; do
    install -Dm644 packaging/sailfish/icons/$n.png %{buildroot}%{_datadir}/icons/hicolor/${n}x${n}/apps/%{name}.png
done

%files
%{_bindir}/%{name}
%{_datadir}/%{name}
%{_datadir}/applications/%{name}.desktop
%{_datadir}/icons/hicolor/*/apps/%{name}.png
