# Otter-Shell Desktop for Fedora 45

Install scripts for the Otter-Shell desktop — the Zoolander screen plus
the Otter-Shell apps. You need **Fedora 45** (64-bit).

## How to use it

Run the installer:

```sh
bash install.sh
```

That's the only step. A menu appears — type the number of what you want.
If something isn't built yet, the installer offers to build it for you
(ask for `sudo`, then leave it running — the first build takes a while
because it downloads and compiles the toolchain once; later builds reuse
it). Type `l` to see what was found, `q` to quit.

## The menu

| Type | What it installs |
|---|---|
| `1` | Otter-Shell Core + Otter-Settings — asks about each part, one by one |
| `2` | Zoolander — the desktop and its settings |
| `3` | Full desktop — everything, except the login screen |
| `4` | Otter greeter — the login screen (optional) |

After installing, log out and pick **zoolander** at the login screen.

## Good to know

- **AI models** — the AI apps use their own model files, which you
  download separately (they are big):
  - **otter-assist** (chat): <https://huggingface.co/unsloth/LFM2.5-230M-GGUF>
  - **otter-transcribe** (speech to text, ~255 MB):
    <https://git.pika-os.com/api/v1/repos/otter-shell/otter-transcribe/raw/models/transcribe/tdt_ctc-110m-f16.gguf>
  - **otter-vox** (text to speech, ~643 MB):
    <https://git.pika-os.com/api/v1/repos/otter-shell/otter-vox/raw/models/audio8/audio8-q5_0.gguf>
    (the source model: <https://huggingface.co/Audio8/Audio8-TTS-Preview-0.6b>)

  The docs say where each file goes: <https://docs.otter-shell.org>.
- A couple of apps can't be built on Fedora at all (they need pieces that
  only exist on Debian or NVIDIA systems): otter-browser and otter-rec.
  The installer skips them.
- More detail: the README inside each build folder.