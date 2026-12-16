# Fedora Buildscripts

Build scripts for the [otter-shell](https://git.pika-os.com/otter-shell) desktop
stack and the zoolander Wayland compositor, targeting **Fedora 45** (x86_64).

Fedora 45 is required because the otr toolchain's bundled LTO plugin needs
glibc 2.44 — Fedora 43/44 ship older glibc and fail to link.

Everything runs inside a `fedora:45` podman container; the host only needs
podman (or docker) and git. No RPMs are produced — the output is plain
component tarballs that extract onto `/`.

## Contents

| Directory | What it does |
|---|---|
| `zoolander-build/` | Builds otr 0.2.8 (from source, booted from the PikaOS .deb), zoolander + zooland, and zoolander-settings. Produces one stack tarball plus per-component tarballs. |
| `otter-shell-build/` | Builds the otr toolchain plus 51 otr apps (otter-zenith's package set, minus what Fedora can't build). Produces one tarball per app in `output/components/`. |
| `otter-shell-installer/` | Interactive installer with numbered choices: core+settings with y/n per part, zoolander+settings, the full stack, and the greeter as an optional extra. Looks for the tarballs the build scripts produce. |

## Usage

```sh
# build zoolander + settings
cd zoolander-build && ./build.sh        # tarball lands in output/

# build the otter-shell apps
cd otter-shell-build && ./build.sh      # components land in output/components/

# then install interactively
cd otter-shell-installer && ./install.sh
```

The installer searches `./components`, `./output/components`,
`../otter-shell-build/output/components` and `../zoolander-build/output/components`.

## Known limitations

- **otter-browser** is never built (Zig + pinned WPE WebKit engine, hours-long).
- **otter-pkg, otter-first-setup, otter-welcome, otter-kernel-manager,
  otter-device-manager** need Debian's `libapt-pkg`, which Fedora does not ship.
- **otter-rec** needs NVIDIA CUDA headers (`cuda.h`/`cudaGL.h`); Fedora ships
  no CUDA package.
- **AI models** (`.gguf` blobs for otter-assist/assistant/transcribe/vox) are
  not included; download them separately if you want those features.