%{!?qemu_version:%global qemu_version 11.2.0}
%{!?pkg_release:%global pkg_release 1}
%{!?builder_rev:%global builder_rev v%{qemu_version}}
%{!?source_dir:%global source_dir uae-ppc-plugin-%{builder_rev}}

# QEMU TCG builds should only use LTO via Meson's --enable-lto option.
%global _lto_cflags %{nil}

# qemu-uae.so is a private dlopen plugin for WinUAE, not a system library.
%global __provides_exclude_from ^%{_libdir}/winuae/plugins/.*\.so$

Name:           winuae-ppc-plugin
Version:        %{qemu_version}
Release:        %{pkg_release}%{?dist}
Summary:        QEMU-UAE PowerPC CPU plugin for WinUAE
License:        LGPL-2.1-or-later AND GPL-2.0-only
URL:            https://github.com/reinauer/uae-ppc-plugin
Source0:        https://github.com/reinauer/uae-ppc-plugin/archive/%{builder_rev}.tar.gz#/uae-ppc-plugin-%{builder_rev}.tar.gz
Source1:        https://download.qemu.org/qemu-%{qemu_version}.tar.xz
ExclusiveArch:  x86_64 aarch64

BuildRequires:  bash
BuildRequires:  gcc
BuildRequires:  gcc-c++
BuildRequires:  libfdt-devel
BuildRequires:  make
BuildRequires:  meson
BuildRequires:  patch
BuildRequires:  pkgconfig
BuildRequires:  pkgconfig(glib-2.0)
BuildRequires:  pkgconfig(gmodule-2.0)
BuildRequires:  pkgconfig(zlib)
BuildRequires:  tar
BuildRequires:  xz
%if 0%{?suse_version}
BuildRequires:  ninja
BuildRequires:  python3-base
BuildRequires:  python3-pip
BuildRequires:  python3-setuptools
BuildRequires:  python3-wheel
%else
BuildRequires:  ninja-build
BuildRequires:  python3-devel
BuildRequires:  python3-distlib
BuildRequires:  python3-packaging
BuildRequires:  python3-pip
BuildRequires:  python3-setuptools
BuildRequires:  python3-wheel
%endif

Enhances:       winuae

%description
QEMU-UAE PowerPC CPU emulation plugin (qemu-uae.so) for WinUAE and other
UAE-based Amiga emulators. Built from QEMU %{qemu_version} with the UAE
plugin patch deck, PowerPC speed-ups, and CyberStorm PPC / BlizzardPPC
6xx compatibility fixes.

Installs qemu-uae.so into %{_libdir}/winuae/plugins/ for WinUAE builds
configured with -DWINUAE_UNIX_EXTERNAL_QEMU_UAE_PLUGIN=ON.

%prep
%setup -q -n %{source_dir}

%build
export QEMU_UAE_QEMU_VERSION=%{qemu_version}
./build-qemu-uae-plugin.sh \
    --tarball "%{SOURCE1}" \
    --work-dir "$PWD/build" \
    --output "$PWD/qemu-uae.so" \
    --jobs %{_smp_build_ncpus} \
    -- --disable-download \
       --extra-cflags="%{optflags}" \
       --extra-cxxflags="%{optflags}" \
       %{?__global_ldflags:--extra-ldflags="%{__global_ldflags}"}

%install
install -Dpm0755 qemu-uae.so \
    "%{buildroot}%{_libdir}/winuae/plugins/qemu-uae.so"
%{?strip_plugin:strip --strip-unneeded "%{buildroot}%{_libdir}/winuae/plugins/qemu-uae.so"}

%files
%license build/qemu-%{qemu_version}-uae/COPYING
%license build/qemu-%{qemu_version}-uae/COPYING.LIB
%doc README.md
%dir %{_libdir}/winuae
%dir %{_libdir}/winuae/plugins
%{_libdir}/winuae/plugins/qemu-uae.so

%changelog
* Thu Dec 24 2026 Stefan Reinauer <stefan.reinauer@coreboot.org> - 11.2.0-1
- Initial RPM packaging for winuae-ppc-plugin (QEMU 11.2.0)
