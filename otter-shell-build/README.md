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
- `/work/FAILED` — lists any apps that failed to build. Everything else
  is still built, even if this file exists.

Want the files somewhere else? Use `WORK=/some/dir sudo -E bash build.sh`.

## What is left out (on purpose)

- **otter-browser** — its engine takes hours to build; not included here.
- **otter-rec** — needs NVIDIA's tools, which Fedora doesn't have.
- **AI models** — the AI apps need their model files downloaded
  separately; they are big:
  - **otter-assist** (chat): <https://huggingface.co/unsloth/LFM2.5-230M-GGUF>
  - **otter-transcribe** (speech to text, ~255 MB):
    <https://git.pika-os.com/api/v1/repos/otter-shell/otter-transcribe/raw/models/transcribe/tdt_ctc-110m-f16.gguf>
  - **otter-vox** (text to speech, ~643 MB):
    <https://git.pika-os.com/api/v1/repos/otter-shell/otter-vox/raw/models/audio8/audio8-q5_0.gguf>
    (source model: <https://huggingface.co/Audio8/Audio8-TTS-Preview-0.6b>)

The otr toolchain is built once in `/work/otr-out` and shared — the
zoolander build script reuses it instead of building it again.

Fedora 45 is required — the toolchain these are written in needs its
newer C library, which Fedora 43/44 don't have yet.