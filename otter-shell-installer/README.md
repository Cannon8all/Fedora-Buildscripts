# otter-shell installer

One interactive script for the whole stack built by `../zoolander-build` and
`../otter-shell-build`. Numbered choices:

```
1) Otter Shell core + settings   — y/n question for every individual part
                                   (no display manager)
2) Zoolander + zoolander-settings
3) Full desktop                  — zoolander, zoolander-settings, core,
                                   settings, the other apps and the AI
                                   extras — everything except the display
                                   manager
4) Otter greeter                 — the display manager, installed as an
                                   optional extra (creates its system user,
                                   seeds its config, prints enable steps)
```

Plus `l` to list found components and `q` to quit.

## Usage

```sh
./install.sh            # interactive menu, searches the build outputs
./install.sh --list     # show which component tarballs were found
./install.sh <dir>      # use one directory holding the tarballs instead
```

By default it looks for tarballs in, in order:

1. `./components` (a merged directory you can assemble yourself)
2. `/work/components` (where the native build scripts put them)
3. `./output/components`
4. `../otter-shell-build/output/components`
5. `../zoolander-build/output/components`

Run the build scripts first; components that were never built are reported
and skipped (in choice 1 they show as "not built — skipping").

## How it installs

Each component is a tarball containing a `usr/` subtree (the greeter also
carries `etc/` with PAM configs and systemd units). The installer extracts
them onto `/` with `sudo tar`, which **overwrites existing files** at those
paths — these are source builds, not distro packages, so there is no RPM
database tracking them. What was installed is appended to
`/var/lib/otter-shell-installer.log`.

## Notes

- Six zenith apps are not part of any choice: `otter-pkg`,
  `otter-first-setup`, `otter-welcome`, `otter-kernel-manager` and
  `otter-device-manager` link Debian's `libapt-pkg` (not on Fedora), and
  `otter-rec` needs NVIDIA CUDA headers. The build script skips all six.
- The AI extras (`otter-transcribe`, `otter-vox`, `otter-assist`,
  `otter-assistant`) install their binaries but not the multi-GB GGUF models;
  download the models separately (zenith names them `otter-assist-model`,
  `otter-transcribe-model`, `otter-vox-model`). `otter-assist-data`'s
  knowledge indexes already ship inside the `otter-assist` tarball, so there
  is no separate component for it.
- After choice 4, enable the greeter with
  `sudo systemctl disable --now gdm` (or your current display manager) and
  `sudo systemctl enable --now otter-greeter.service`.
- Fingerprint login needs `fprintd`.