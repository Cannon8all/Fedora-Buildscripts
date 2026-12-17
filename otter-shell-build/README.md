# Otter-Shell apps — build

Builds the Otter-Shell apps from source, right on your Fedora machine.

## Run it

```sh
sudo bash build.sh
```

Takes an hour or two the first time. Run it again later and it reuses
what it already downloaded, so it's much faster.

## What you get

- `/work/components/` — one file per app. The installer (`../install.sh`)
  reads these.
- `/work/components/versions` — `name=version` per tarball, so the
  installer can record what it installed and its update check can compare
  against the current train.
- `/work/FAILED` — lists any apps that failed to build. Everything else
  is still built, even if this file exists.

Want the files somewhere else? Use `WORK=/some/dir sudo -E bash build.sh`.

## What is left out (on purpose)

- **otter-browser** — its engine takes hours to build; not included here.
- **otter-rec** — needs NVIDIA's tools, which Fedora doesn't have.
- **AI models** — the AI apps (otter-assist, otter-transcribe, otter-vox)
  need their model files; the installer offers to download them when you
  install those apps.

The otr toolchain is built once in `/work/otr-out` and shared — the
zoolander build script reuses it instead of building it again.

Fedora 45 is required — the toolchain these are written in needs its
newer C library, which Fedora 43/44 don't have yet.