Name:           oculus-settings-ai
Version:        27.0
Release:        %autorelease -b 17
Summary:        Oculus Desktop Settings, AI
License:        GPL-2.0-or-later
URL:            https://github.com/oculus-desktop/oculus-settings-ai
# This spec lives in the source repository; the archive is "git archive" of the released commit
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  dbus-daemon
BuildRequires:  meson
BuildRequires:  gcc
BuildRequires:  vala
BuildRequires:  gettext
BuildRequires:  desktop-file-utils
BuildRequires:  libappstream-glib
BuildRequires:  pkgconfig(glib-2.0)
BuildRequires:  pkgconfig(gio-2.0)
BuildRequires:  pkgconfig(gobject-2.0)
BuildRequires:  pkgconfig(granite-7)
BuildRequires:  pkgconfig(gtk4)
BuildRequires:  pkgconfig(libadwaita-1)
BuildRequires:  pkgconfig(json-glib-1.0)
BuildRequires:  pkgconfig(gee-0.8)
BuildRequires:  pkgconfig(switchboard-3)
Requires:       oculus-models

%description
The Settings page for AI: the switch for every AI feature, the models on this
computer and the ones that can be installed, and the coding agents.

%prep
%autosetup

%build
%meson
%meson_build

%check
%meson_test

%install
%meson_install

%files
%license COPYING
%{_libdir}/switchboard-3/system/libcom.oculusdesktop.settings.ai.so
%{_datadir}/icons/hicolor/*/apps/com.oculusdesktop.settings.ai.*.svg

%changelog
%autochangelog
