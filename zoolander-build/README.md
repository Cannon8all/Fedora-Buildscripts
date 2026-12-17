# Zoolander desktop — build

Builds the Zoolander screen and its settings app from source, right on
your Fedora machine.

## Run it

```sh
sudo bash build.sh
```

About 15 minutes once the toolchain has been downloaded. The otr
toolchain is built once in `/work/otr-out` and shared — if the
otter-shell build already made it, this script reuses it.

## What you get

- `/work/components/zoolander.tar.gz` and `zoolander-settings.tar.gz` —
  the installer (`../install.sh`) reads these. `/work/components/versions`
  records their versions next to them.
- `/work/zoolander-stack-fc45-x86_64.tar.gz` — the whole desktop in one
  file. Install it with:

  ```sh
  sudo tar -C / -xzf /work/zoolander-stack-fc45-x86_64.tar.gz
  ```

Want the files somewhere else? Use `WORK=/some/dir sudo -E bash build.sh`.

## Optional

Let Zoolander give its screen work a little priority:

```sh
sudo setcap cap_sys_nice+ep /usr/bin/zoolander
```

Fedora 45 is required.