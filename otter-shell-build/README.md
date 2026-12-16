# otter-shell build (native, Fedora 45)

Builds the otr toolchain and the otter-shell desktop applications from source
directly on Fedora. The result is **one tarball per component** in
`/work/components/`, each a plain `usr/` (sometimes `etc/`) subtree that the
interactive installer (`../otter-shell-installer/install.sh`) extracts onto
the system. No RPMs, no containers, no packaging — the same approach as
`../zoolander-build`.

## Usage

```sh
sudo ./build.sh
```

Fedora 45 (x86_64) is required; see "Why Fedora 45" below. Set `WORK=/some/dir`
to move the build tree elsewhere (default: `/work`). The build is long (~51
app builds); pipe it to a log if you want one:

```sh
sudo ./build.sh 2>&1 | tee /work/build.log
```

Results (under `$WORK`, default `/work`):

- `/work/components/` — `<name>.tar.gz` per component + `MANIFEST`
- `/work/FAILED` — components that failed, if any (the build keeps going and
  still packs everything that succeeded)
- `/work/src`, `/work/stage`, `/work/.cache` — sources, staged trees and the
  download cache (kept between runs)

To clean the build tree (sources and staged trees; the cache stays):

```sh
sudo rm -rf /work/src /work/stage /work/otr-out /work/boot-deb /work/components
```

## Why Fedora 45

The otr toolchain's bundled LTO plugin (used by mold with `-flto=thin`)
requires GLIBC_2.44. Fedora 43 has 2.42, 44 has 2.43 — both fail to link.
45 ships 2.44. The produced binaries themselves only need GLIBC 2.38 at
runtime.

## What it builds

- **otr 0.2.8** from source (boot compiler comes from the PikaOS .deb, since
  the bootstrap tarballs need a git.pika-os.com login).
- **51 otr apps** — otter-zenith's `OTR_PACKAGES` minus:
  - `zoolander-settings` (built by `../zoolander-build` instead),
  - `otter-browser` (Zig/WPE WebKit, deliberately not packaged here),
  - `otter-pkg`, `otter-first-setup`, `otter-welcome`, `otter-kernel-manager`,
    `otter-device-manager` — their zapt deps link the system **libapt-pkg**,
    which Fedora does not ship (Debian-only),
  - `otter-rec` — needs NVIDIA CUDA headers (see deviations below).
- **otter-shell-fonts** — the TTFs from the zenith repo.

Repo versions come from the zenith clone's `pins.json` (train 0.13.0); every
repo is cloned at its pinned `v<version>` tag as a sibling under `/work/src`,
because otr resolves dependencies by relative path (`../../<repo>/otr`).

Per app, the recipe mirrors zenith's `debian/rules`: run the app's `deps`
step first (all deps steps, one at a time — several share otter-lua's,
otter-desktop's and otter-render's builds), then
`DESTDIR=<stage> otr run otr/build.otr -- install --prefix /usr --cpu baseline`.

## Known deviations from the Debian build

- **CPU level**: `baseline` instead of zenith's `x86_64_v3`, for portability
  (matches the zoolander build).
- **Zig 0.17.1** is fetched from ziglang.org (checksum-pinned): the shared
  PipeWire / ghostty-vt / zapt deps build with zig, and Fedora's zig package
  is older than the 0.17.0 minimum.
- **No otter-rec**: its NVENC writer includes `cuda.h`/`cudaGL.h`, Fedora
  ships no CUDA headers, and the only Debian source is a ~900 MB toolkit
  .deb — not worth it for one GPU-recording app. To build it yourself,
  install the CUDA toolkit headers at `/usr/local/cuda/include` and add
  `otter-rec` back to `APPS`.
- **ffmpeg**: media apps link the Fedora `*-free` ffmpeg devel packages
  (`libavcodec-free-devel` & co), not the full ffmpeg.
- **No otter-browser** (WPE WebKit engine build, hours-long).
- **No model packages**: any `.gguf` model blobs staged by the AI apps are
  dropped. `otter-assist`, `otter-assistant`, `otter-transcribe` and
  `otter-vox` need their models downloaded separately to be useful (zenith
  ships them as `otter-assist-model`, `otter-transcribe-model`,
  `otter-vox-model`).
- **Debian snapshot fix**: the otr libc bundle pins glibc 2.44-3 arm64 .debs
  that the live Debian pool has rotated out; the script repoints them at
  snapshot.debian.org (checksums stay pinned upstream and still match).
- **dpkg-deb shim**: the toolchain unpacks .deb files with `ar` + `tar`.

## Greeter

`otter-greeter.tar.gz` contains the binaries, PAM configs (`etc/pam.d/...`)
and systemd units; the installer additionally creates the `otter-greeter`
system user and seeds its config, then prints the enable instructions.