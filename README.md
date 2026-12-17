# Otter-Shell & Zoolander for Fedora 45

Install scripts for the Otter-Shell desktop — **otter-shell** is the shell
(the desktop itself, with its apps and settings) and **zoolander** is the
window manager underneath it. You need **Fedora 45** (64-bit).

Made by the PikaOS Distro.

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
| `1` | Choose components — a checkbox list of every component (over fifty); tick what you want, then enter |
| `2` | Zoolander — the desktop and its settings |
| `3` | Full desktop — everything, except the login screen |
| `4` | Otter greeter — the login screen (optional) |

After installing, log out and pick **zoolander** at the login screen.

## Good to know

- **AI models** — the AI apps (otter-assist, otter-transcribe, otter-vox)
  need their own model files. When you install one of them, the installer
  offers to download the right model for you — just say yes and let it run
  (they are big: 255 MB to 1.6 GB each).
- A couple of apps can't be built on Fedora at all (they need pieces that
  only exist on Debian or NVIDIA systems): otter-browser and otter-rec.
  The installer skips them.
- More detail: the README inside each build folder.