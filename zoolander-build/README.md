# Zoolander desktop — build

Builds the Zoolander screen and its settings app from source, right on
your Fedora machine.

## Run it

```sh
sudo bash build.sh
```

About 15 minutes once the toolchain has been downloaded.

## What you get

- `/work/components/zoolander.tar.gz` and `zoolander-settings.tar.gz` —
  the installer (`../install.sh`) reads these.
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