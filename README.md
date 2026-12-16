# Fedora Buildscripts

Build scripts for the [otter-shell](https://git.pika-os.com/otter-shell) desktop
stack and the zoolander Wayland compositor, targeting **Fedora 45** (x86_64).

Fedora 45 is required because the otr toolchain's bundled LTO plugin needs
glibc 2.44 — Fedora 43/44 ship older glibc and fail to link. The built
binaries themselves only need glibc 2.38 at runtime.

The scripts build **natively on a live Fedora system** — no containers, no
podman, no RPM packaging. Run them with `sudo` (the dnf step needs root);
everything lands under `/work` (override with `WORK=<dir>`).

## Contents

| Directory | What it does |
|---|---|
| `zoolander-build/` | Builds otr 0.2.8 (from source, booted from the PikaOS .deb), zoolander + zooland, and zoolander-settings. Produces one stack tarball plus per-component tarballs. |
| `otter-shell-build/` | Builds the otr toolchain plus 51 otr apps (otter-zenith's package set, minus what Fedora can't build). Produces one tarball per app in `/work/components/`. |
| `otter-shell-installer/` | Interactive installer with numbered choices: core+settings with y/n per part, zoolander+settings, the full stack, and the greeter as an optional extra. Looks for the tarballs the build scripts produce. |

## Usage

```sh
# build zoolander + settings (components in /work/components,
# stack tarball in /work/zoolander-stack-fc45-x86_64.tar.gz)
cd zoolander-build && sudo ./build.sh

# build the otter-shell apps (components in /work/components)
cd otter-shell-build && sudo ./build.sh

# then install interactively
cd otter-shell-installer && ./install.sh
```

The installer searches `./components`, `/work/components`,
`./output/components`, `../otter-shell-build/output/components` and
`../zoolander-build/output/components`.

## Known limitations

- **otter-browser** is never built (Zig + pinned WPE WebKit engine, hours-long).
- **otter-pkg, otter-first-setup, otter-welcome, otter-kernel-manager,
  otter-device-manager** need Debian's `libapt-pkg`, which Fedora does not ship.
- **otter-rec** needs NVIDIA CUDA headers (`cuda.h`/`cudaGL.h`); Fedora ships
  no CUDA package.
- **AI models** (`.gguf` blobs for otter-assist/assistant/transcribe/vox) are
  not included; download them separately if you want those features.
