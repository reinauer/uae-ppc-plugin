# UAE PPC plugin

This repository contains the patch deck and helper script used to build the
QEMU-UAE PowerPC plugin for UAE-based Amiga emulators.

The source branch for the QEMU-UAE patch deck is
[`qemu-v11.2.0-uae` in `reinauer/qemu`](https://github.com/reinauer/qemu/tree/qemu-v11.2.0-uae).

The helper downloads the upstream QEMU source archive, verifies its SHA-256
checksum, applies the ordered version-specific patches, and builds
`qemu-uae.so` on Unix/macOS or `qemu-uae.dll` on Windows. By default it builds
QEMU 11.2.0.

The QEMU 11.2.0 deck includes PowerPC speed-ups: floating point on the host
FPU when the result is identical to softfloat's, jump caches for indirect and
cross-page branches, fused compare-and-branch, idle-loop halting, TLB
congruence-class flushes, and fewer global-lock round trips, as well as 6xx
compatibility fixes for iFUSION (`lwarx` reservation across interrupts),
BlizzardPPC (`MSR[ILE]` preservation across 6xx exceptions and `rfi`), and
MorphOS (shared RAMBlock aliasing for overlapping host mappings, and skipping
`dcbf`/`dcbst`/`icbi` translation probes on 32-bit hash MMU by default,
disableable via `QEMU_PPC_CACHEOP_NOFAULT=0` or model option
`no_cacheop_nofault`). Each speed-up can be turned off at run time with an
environment variable; the list is in the QEMU-UAE README the deck installs.
The Windows 32-bit plugin (QEMU 9.2.4) omits the PowerPC speed-ups and shared
RAMBlock aliasing, but includes the Windows 11 timer-resolution fix,
decrementer zero-write fix, 6xx `lwarx` reservation and `MSR[ILE]` fixes
(iFUSION and BlizzardPPC), startup race fix, model option parser / `NULL` CPU
guards, and `cacheop_nofault`.

QEMU 11 no longer supports system emulator builds on 32-bit hosts, so this
repository builds the Windows 64-bit and Windows ARM64 plugins from QEMU
11.2.0, while the Windows 32-bit workflow builds from QEMU 9.2.4 with the
self-contained deck in `patches-qemu-9.2.4/`. The helper selects it
automatically; no extra patch directory is needed.

The Windows CI artifacts use WinUAE's per-architecture loader names so all
three DLLs can be unpacked into the same plugin directory:

- `qemu-uae.dll` for 32-bit WinUAE
- `qemu-uae_x64.dll` for 64-bit WinUAE
- `qemu-uae_arm64.dll` for ARM64 WinUAE

## Requirements

Install the normal QEMU build dependencies for the host platform, plus:

- `bash`
- `curl` or `wget`
- `tar`
- `patch`
- `sha256sum` or `shasum`
- `ninja`
- GLib and libslirp development files

On macOS, the script also honors `WINUAE_MACOS_DEPLOYMENT_TARGET` and defaults
to deployment target `13.0` when no target is set.

If a sibling `../winuae-macos-deps` tree exists, the script automatically uses
its `pkg-config` files. You can also point at a dependency prefix explicitly:

```sh
QEMU_UAE_DEPS_PREFIX=/path/to/deps ./build-qemu-uae-plugin.sh
```

## Build

Run:

```sh
./build-qemu-uae-plugin.sh
```

By default this creates:

- `build/downloads/qemu-11.2.0.tar.xz`
- `build/qemu-11.2.0-uae/`
- `build/qemu-uae.so` or `build/qemu-uae.dll`

Windows builds pass QEMU's `--static` option so GLib, zlib, winpthread, and
other MSYS2-supplied runtime libraries are linked into `qemu-uae.dll` instead
of being required as sidecar DLLs.

Set `QEMU_UAE_PDB=1` on Windows clang/lld builds to create `qemu-uae.pdb`
next to `qemu-uae.dll`. The hosted MINGW32 CI lane uses GCC because
`setup-msys2` does not currently provide a CLANG32 environment.

Useful options:

```sh
./build-qemu-uae-plugin.sh --clean
./build-qemu-uae-plugin.sh -j 8
./build-qemu-uae-plugin.sh --output /path/to/qemu-uae.so
./build-qemu-uae-plugin.sh -- --disable-debug-info
```

## Patch replay and 32-bit Windows source

QEMU 11.2.0 is the default release (`patches/`). For 32-bit Windows hosts,
`QEMU_UAE_QEMU_VERSION=9.2.4` selects QEMU 9.2.4 and `patches-qemu-9.2.4/`.
Both decks include the memory-region ownership fix from
[Amiberry PR #4](https://github.com/BlitterStudio/amiberry-qemu-uae/pull/4),
atomic JIT-flush request handling, and vCPU pause re-arming.

Patches apply with zero fuzz. A complete deck is checked in reverse order
on temporary copies to recognize an already-patched source tree. If a
partial or locally modified tree cannot be replayed, use a separate work
directory or `--clean` (which removes the selected source directory).

## Optional Linux optimization

Linux builds can opt into LTO and `-fno-semantic-interposition`:

```sh
QEMU_UAE_LINUX_LTO=1 ./build-qemu-uae-plugin.sh --work-dir build-lto -j8
```

This is experimental and remains off by default. It needs a compatible
compiler/linker and makes internal symbol interposition unavailable. It
retains the normal hardening flags. Measure a representative PPC workload
before adopting it; a successful build is not evidence of a speedup.
macOS and Windows reject this option.

## Linux packages (DEB and RPM)

Ready-made `winuae-ppc-plugin` packages install `qemu-uae.so` into WinUAE's
external plugin directory (`/usr/lib/<multiarch>/winuae/plugins/` on Debian
and Ubuntu; `%{_libdir}/winuae/plugins/` on openSUSE and Fedora) for WinUAE
builds configured with `-DWINUAE_UNIX_EXTERNAL_QEMU_UAE_PLUGIN=ON`.

Build a Debian/Ubuntu `.deb` locally:

```sh
./packaging/build-deb.sh
```

Build an openSUSE or Fedora `.rpm` locally using
`packaging/winuae-ppc-plugin.spec`:

```sh
./packaging/build-rpm.sh
```

`packaging/winuae-ppc-plugin.spec` can also be used directly in OBS or
standalone `rpmbuild` with the official QEMU source archive (`Source1`).

GitHub Actions builds DEBs (Ubuntu 26.04 LTS, Debian 13) and RPMs (openSUSE
Tumbleweed, Fedora 43) on every push/PR, and pushing a `v*` tag triggers
`.github/workflows/release.yml` to assemble all platform archives, DEBs,
RPMs, and `SHA256SUMS` into a draft GitHub Release.
