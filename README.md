# Otter-Shell Desktop for Fedora 45

Build and install scripts for the Otter-Shell desktop — the Zoolander
screen plus the Otter-Shell apps. You need **Fedora 45** (64-bit).

## How to use it

**1. Build** the desktop (needs `sudo`; takes an hour or two the first
time, because it downloads and compiles a lot):

```sh
sudo bash otter-shell-build/build.sh    # the Otter-Shell apps
sudo bash zoolander-build/build.sh      # the Zoolander desktop
```

Everything gets saved in `/work/components/`.

**2. Install** it:

```sh
bash install.sh
```

A menu appears — type the number of what you want. Type `l` to see what
was found, `q` to quit.

## The menu

| Type | What it installs |
|---|---|
| `1` | Otter-Shell Core + Otter-Settings — asks about each part, one by one |
| `2` | Zoolander — the desktop and its settings |
| `3` | Full desktop — everything, except the login screen |
| `4` | Otter greeter — the login screen (optional) |

After installing, log out and pick **zoolander** at the login screen.

## Good to know

- Missing something? The installer offers to build it for you.
- The AI apps (otter-assist, otter-transcribe, otter-vox) need their AI
  models downloaded separately — they are big files.
- A few apps can't be built on Fedora at all (they need pieces that only
  exist on Debian or NVIDIA systems): otter-browser, otter-pkg,
  otter-first-setup, otter-welcome, otter-kernel-manager,
  otter-device-manager and otter-rec. The scripts skip them.
- More detail: the README inside each build folder.