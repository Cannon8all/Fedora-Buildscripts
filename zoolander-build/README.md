# zoolander stack — source build for Fedora 45

Builds three projects from source, without packaging:

| component | version | what it is |
|---|---|---|
| otr | 0.2.8 | the language/toolchain everything else is written in |
| zoolander | 0.1.67 | the Wayland compositor |
| zoolander-settings | 0.13.91 | the graphical settings app |

Everything runs in a `fedora:45` container via podman; nothing is installed on
the host.

## Usage

```sh
./build.sh
```

Results:

- `work/prefix/` — a staged `/usr` tree: `usr/bin/zoolander`,
  `usr/bin/zoolander-settings`, `usr/lib64/zoolander/*.so`, Vulkan layer,
  wayland session, desktop entry, icons, default config.
- `output/zoolander-stack-fc45-x86_64.tar.gz` — the same tree, tarred.
- `work/build.log` — the full build log.

To install into the system (from the host or a container):

```sh
sudo tar -C / -xzf output/zoolander-stack-fc45-x86_64.tar.gz
```

To clean the build tree (the container writes it as root):

```sh
podman run --rm -v "$PWD/work":/w fedora:45 rm -rf /w/src /w/prefix /w/otr-out /w/boot
```

## Why Fedora 45

The otr toolchain links release builds through mold with its bundled
`LLVMgold.so` LTO plugin, which requires **GLIBC_2.44**. Fedora 45 is the
oldest release with that glibc (43 has 2.42, 44 has 2.43 and fails to link).
The built binaries themselves only need GLIBC_2.38 at runtime. Override with
`IMAGE=fedora:46 ./build.sh` if needed.

## How the build works (`build-in-container.sh`)

1. **otr** is bootstrapped: its own `build.otr -- install` stages a complete
   toolchain (mold, bundled LLVM 23.1.3, TPDE, C libraries) into
   `work/otr-out`. The bootstrap release tarballs need a login on
   git.pika-os.com, so the boot compiler comes from the PikaOS `.deb`
   (same 0.2.8 toolchain); downloads afterwards are checksum-pinned and
   cached in `work/.cache/otr`. One fix is applied to otr's `tools/libc/bundle.sh`:
   the two arm64 glibc 2.44-3 debs it pins were dropped from the live Debian
   pool, so they are fetched from snapshot.debian.org instead (the checksums
   pinned upstream verify byte-identical).
2. **zoolander** is built with the freshly built otr: static LuaJIT at the
   pinned commit, then the same four otr commands as `install-system.sh`,
   `debian/rules` and the RPM spec (`--release --cpu baseline`), plus the WSI
   Vulkan layer and its manifest.
3. **zoolander-settings** needs eight sibling checkouts (otter-geo,
   otter-utils, otter-conf, otter-theme, otter-render, otter-wayland,
   otter-ui, otter-desktop — versions pinned to zenith train 0.13.0, because
   otr resolves dependencies by relative path). Its `deps` step fetches and
   compiles otter-render's C libraries (FreeType, HarfBuzz, libpng, zlib)
   with the bundled clang; `install` stages the app under `DESTDIR`.

The staged tree mirrors what the RPM/Debian packages install. Note that
`zoolander` wants `CAP_SYS_NICE` for high GPU queue priorities on amdgpu:

```sh
sudo setcap cap_sys_nice+ep /usr/bin/zoolander
```

Runtime libraries (not built here, needed on the target system):
zoolander — wayland, libxcb, X11-xcb, vulkan-loader, pipewire (the bell and
audio-visualizer modules link it); zoolander-settings — libxkbcommon.
LuaJIT is linked statically into the compositor.