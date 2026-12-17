#! /bin/bash
# Builds otr, zoolander and zoolander-settings from source, natively on
# Fedora 45 (run with sudo: the dnf step needs root). No containers, no
# packaging. Everything lands under $WORK (default /work):
#
#   /work/src           sibling checkouts (otr resolves deps by relative path)
#   /work/boot          the boot otr toolchain, unpacked from the PikaOS .deb
#   /work/otr-out       otr built from source (stage 1 + installed toolchain)
#   /work/prefix        staged /usr tree with all three components
#   /work/.cache        otr/LLVM/mold/libc download cache, kept between runs
set -eu
START=$(date +%s)

# Root check: the dnf step and the default $WORK (/work) both need root.
if [ "$(id -u)" -ne 0 ]; then
    echo "error: run this script with sudo (sudo bash $0)" >&2
    exit 1
fi

# --- versions ---------------------------------------------------------------
# All overridable from the environment — the installer's update option uses
# this to move the stack to the current zenith train: OTR_VERSION, ZOO_VERSION,
# ZS_VERSION, SETTINGS_DEPS.
OTR_VERSION=${OTR_VERSION:-0.2.8}
ZOO_VERSION=${ZOO_VERSION:-0.1.67}
ZS_VERSION=${ZS_VERSION:-0.13.91}
LUAJIT_PIN=1edc3e52b67eaf6ce5f809be8e17d6862594b8bc
OTR_DEB=otr_0.2.8-101pika1_amd64_ac96bc48ca88f9a4.deb
OTR_DEB_URL="https://ppa.pika-os.com/pool/o/otr/$OTR_DEB"
# zoolander-settings' dependency closure, at the pins of zenith train 0.13.0
# (otter-theme pulls in otter-conf, which is not in its own otr.toml).
if [ -z "${SETTINGS_DEPS:-}" ]; then
    SETTINGS_DEPS="otter-geo=0.13.45 otter-utils=0.13.61 otter-conf=0.13.73 \
        otter-theme=0.13.50 otter-render=0.13.89 otter-wayland=0.13.91 \
        otter-ui=0.13.86 otter-desktop=0.13.86"
fi

WORK=${WORK:-/work}
SRC=$WORK/src
PREFIX=$WORK/prefix

# Same CPU level as the otter-shell build, and like it the toolchain built
# here is shared ($WORK/otr-out) — keep both sides consistent.
export OTR_CPU=baseline
CACHE=$WORK/cache
# otr keeps its compiler and download caches under $HOME.
export HOME=$WORK

log() { printf '\n==> %s\n' "$*"; }

# --- 0. clean previous results, keep the download cache -----------------------
# Sources and the otr toolchain ($WORK/otr-out) are kept on purpose: both
# build scripts share them, and the otr section below reuses or rebuilds it.
rm -rf "$PREFIX"
mkdir -p "$SRC" "$PREFIX" "$CACHE"

# --- 1. tools ----------------------------------------------------------------
log "installing build tools"
dnf install -y -q \
    git curl tar xz gzip zstd binutils findutils which file \
    gcc gcc-c++ make pkgconf-pkg-config libzstd-devel \
    libdrm-devel mesa-libgbm-devel libinput-devel libseat-devel systemd-devel \
    libxcb-devel libX11-devel freetype-devel harfbuzz-devel fontconfig-devel \
    fribidi-devel gdk-pixbuf2-devel cairo-devel libxkbcommon-devel \
    pipewire-devel vulkan-loader-devel wayland-devel \
    >/dev/null

# The otr toolchain's libc bundle unpacks .deb files with dpkg-deb, which
# Fedora does not ship; ar + tar do the same job.
cat > /usr/local/bin/dpkg-deb <<'EOF'
#!/bin/sh
set -eu
[ "$1" = "-x" ] || { echo "dpkg-deb shim: only -x is supported" >&2; exit 1; }
deb=$2 dest=$3
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
(cd "$tmp" && ar x "$deb")
mkdir -p "$dest"
for t in "$tmp"/data.tar.*; do tar -xf "$t" -C "$dest"; done
EOF
chmod +x /usr/local/bin/dpkg-deb

# --- 2. sources ---------------------------------------------------------------
# otr resolves package dependencies by relative path, so every repo lands as
# a sibling of the one that depends on it, under /work/src.
clone() { # <gitea-path> <tag> <dest>
    if [ -d "$3/.git" ]; then
        # Reuse the clone only when it already sits at the wanted tag — a
        # different one (an update moved the pins) means re-clone at the tag.
        if [ "$(cat "$3/.cloned-at" 2>/dev/null)" = "$2" ]; then
            return 0
        fi
        log "note: re-cloning $(basename "$3") at $2 (was $(cat "$3/.cloned-at" 2>/dev/null))"
        rm -rf "$3"
    fi
    git clone -q --depth 1 -b "$2" "https://git.pika-os.com/$1.git" "$3"
    printf '%s\n' "$2" > "$3/.cloned-at"
}

log "cloning sources"
clone general-packages/otr          "v$OTR_VERSION" "$SRC/otr"
clone otter-shell/zoolander         "v$ZOO_VERSION" "$SRC/zoolander"
clone otter-shell/zooland           "v$ZOO_VERSION" "$SRC/zooland"
clone otter-shell/zoolander-settings "v$ZS_VERSION" "$SRC/zoolander-settings"
for r in $SETTINGS_DEPS; do
    clone "otter-shell/${r%%=*}" "v${r##*=}" "${SRC}/${r%%=*}"
done

# The live Debian pool has dropped glibc 2.44-3 (it carries 2.44-5 now), so
# the two arm64 debs bundle.sh pins 404 there. The snapshot archive still has
# them, byte-identical (checksums are pinned upstream in bundle.sh).
sed -i -e 's|\$debian/g/glibc/libc6_2\.44-3_arm64\.deb|$debian_snapshot/20261201T000000Z/pool/main/g/glibc/libc6_2.44-3_arm64.deb|' \
       -e 's|\$debian/g/glibc/libc6-dev_2\.44-3_arm64\.deb|$debian_snapshot/20261201T000000Z/pool/main/g/glibc/libc6-dev_2.44-3_arm64.deb|' \
    "$SRC/otr/tools/libc/bundle.sh"
grep -q '20261201T000000Z/pool/main/g/glibc' "$SRC/otr/tools/libc/bundle.sh" \
    || { echo "build: could not patch bundle.sh for the Debian snapshot" >&2; exit 1; }

# The pinned static LuaJIT, where vendor/fetch-luajit.sh would put it.
if [ ! -f "$SRC/zoolander/vendor/luajit/Makefile" ]; then
    mkdir -p "$SRC/zoolander/vendor/luajit"
    curl -sfL "https://github.com/LuaJIT/LuaJIT/archive/$LUAJIT_PIN.tar.gz" \
        | tar -xz -C "$SRC/zoolander/vendor/luajit" --strip-components=1
fi

# --- 3. boot otr ---------------------------------------------------------------
# otr is built by an installed otr. The bootstrap release tarballs need a
# login on git.pika-os.com, so the boot compiler comes from the PikaOS .deb
# instead: the same 0.2.8 toolchain, unpacked with the shim above.
if [ ! -x "$WORK/boot/otr/bin/otr" ]; then
    log "fetching the boot otr toolchain ($OTR_DEB)"
    curl -sfL -A 'Debian APT-HTTP/1.3' -o "$CACHE/$OTR_DEB" "$OTR_DEB_URL"
    dpkg-deb -x "$CACHE/$OTR_DEB" "$WORK/boot-deb"
    mkdir -p "$WORK/boot"
    mv "$WORK/boot-deb/usr/lib/otr" "$WORK/boot/otr"
    rm -rf "$WORK/boot-deb"
fi
BOOT=$WORK/boot/otr/bin/otr

# The boot deb's bundled LLVMgold.so references cosh/sinh tagged GLIBC_2.44
# (it was built on glibc 2.44). On hosts whose glibc provides that version
# node — Fedora 45+ — mold loads it and everything works. On older hosts
# (Fedora 44 / Nobara, glibc 2.43) mold aborts the stage-1 link with
# "could not open plugin file". tools/llvm/bundle.sh is standalone and
# builds that plugin against the same pinned LLVM 23.1.3 release the
# bootstrap itself downloads, so when the host lacks GLIBC_2.44 rebuild the
# plugin locally and swap it into the boot tree. The rebuilt plugin links
# against the host glibc and works on both old and new systems; on F45+ this
# block is skipped entirely, and once the swap has happened the check skips
# on later runs.
GOLD="$WORK/boot/otr/lib/otr/llvm/lib/LLVMgold.so"
LIBM=$(find /lib64 /usr/lib64 -name libm.so.6 2>/dev/null | head -1)
if [ -f "$GOLD" ] \
   && readelf -V "$GOLD" 2>/dev/null | grep -q "GLIBC_2\.44" \
   && ! readelf -V "$LIBM" 2>/dev/null | grep -q "GLIBC_2\.44"; then
    log "host glibc lacks GLIBC_2.44 — rebuilding the boot LLVMgold.so for it"
    sh "$SRC/otr/tools/llvm/bundle.sh" "$WORK/boot-llvm-fix"
    cp "$WORK/boot-llvm-fix/lib/LLVMgold.so" "$GOLD"
fi

# --- 4. build otr --------------------------------------------------------------
# install stages a complete toolchain in --out: mold, the bundled LLVM 23.1.3,
# TPDE and the C libraries beside bin/otr. The boot compiler builds stage 1,
# which then rebuilds itself; downloads are checksum-pinned in $HOME/.cache/otr.
# otr is built once and shared with the other build script (both use
# $WORK/otr-out). The stamp records what produced it; a matching stamp means
# skip. Delete $WORK/otr-out to force a rebuild.
OTR_STAMP_VALUE="$OTR_VERSION-$(uname -m)"
OTR_STAMP="$WORK/otr-out/.built-by"
if [ -x "$WORK/otr-out/bin/otr" ] \
   && [ "$(cat "$OTR_STAMP" 2>/dev/null)" = "$OTR_STAMP_VALUE" ]; then
    log "otr $OTR_VERSION already built — reusing $WORK/otr-out"
else
    rm -rf "$WORK/otr-out" "$WORK/boot-deb"
    log "building otr $OTR_VERSION from source (the long one — once; later builds reuse it)"
    (
        cd "$SRC/otr"
        "$BOOT" run build.otr -- install --out "$WORK/otr-out" --boot "$BOOT"
    )
    echo "$OTR_STAMP_VALUE" > "$OTR_STAMP"
fi
OTR=$WORK/otr-out/bin/otr
[ -x "$OTR" ] || { echo "build: no compiler at $OTR" >&2; exit 1; }

# --- 5. build zoolander ---------------------------------------------------------
# The same commands as install-system.sh, debian/rules and the RPM spec, at
# the baseline CPU.
log "building zoolander $ZOO_VERSION"
(
    cd "$SRC/zoolander"
    export OTR
    make -C vendor/luajit -j"$(nproc)" BUILDMODE=static CFLAGS='-fPIC'
    mkdir -p otr-out
    cd otr-out
    "$OTR" build ../otr/native_main.otr --release --cpu baseline \
        -rpath '$ORIGIN/../lib64/zoolander' -o zoolander
    "$OTR" build ../otr/bell_player.otr ../otr/bell_audio_ffi.c --release --cpu baseline \
        --lib shared --pkg-config libpipewire-0.3 -I ../otr -o libzoolander_bell.so
    "$OTR" build ../otr/audio_visualizer/capture_lib.otr ../otr/bell_audio_ffi.c \
        ../otr/audio_visualizer/capture_ffi.c --release --cpu baseline \
        --lib shared --pkg-config libpipewire-0.3 -I ../otr \
        -o libzoolander_audio_visualizer.so
    "$OTR" build ../wsi/layer.otr --release --cpu baseline --lib shared \
        -l wayland-client -l xcb -l X11-xcb -o libVkLayer_zoolander_wsi.so
    # A full path, one manifest per architecture, like the Debian build.
    "$OTR" run ../wsi/manifest.otr -- /usr/lib64/libVkLayer_zoolander_wsi.so \
        > zoolander_wsi.json
)

# --- 6. stage zoolander ----------------------------------------------------------
# The same layout the RPM and the Debian packages install to.
log "staging zoolander into $PREFIX"
Z=$SRC/zoolander
install -Dm755 "$Z/otr-out/zoolander" \
    "$PREFIX/usr/bin/zoolander"
install -Dm755 "$Z/zoolanderctl" \
    "$PREFIX/usr/bin/zoolanderctl"
install -Dm755 "$Z/debian/zoolander-session" \
    "$PREFIX/usr/bin/zoolander-session"
install -Dm644 "$Z/otr-out/libzoolander_bell.so" \
    "$PREFIX/usr/lib64/zoolander/libzoolander_bell.so"
install -Dm644 "$Z/otr-out/libzoolander_audio_visualizer.so" \
    "$PREFIX/usr/lib64/zoolander/libzoolander_audio_visualizer.so"
install -Dm644 "$Z/otr-out/libVkLayer_zoolander_wsi.so" \
    "$PREFIX/usr/lib64/libVkLayer_zoolander_wsi.so"
install -Dm644 "$Z/otr-out/zoolander_wsi.json" \
    "$PREFIX/usr/share/vulkan/implicit_layer.d/zoolander_wsi.json"
install -d "$PREFIX/usr/share/wayland-sessions"
sed -e 's|^Exec=.*|Exec=/usr/bin/zoolander-session|' \
    -e 's|/usr/local/bin/|/usr/bin/|' \
    "$Z/zoolander.desktop" > "$PREFIX/usr/share/wayland-sessions/zoolander.desktop"
install -Dm644 "$Z/zoolander-portals.conf" \
    "$PREFIX/usr/share/xdg-desktop-portal/zoolander-portals.conf"
# Found through the binary's prefix: /usr/bin/zoolander reads
# /usr/share/zoolander/config.
#
# The starter profile alone binds no layout keys (Super+L layout cycling,
# spatial arrows, the command sheet — docs/WINDOW-LAYOUTS.md). Those live in
# the ferreo profile, which is the maintainer's own full setup: init.lua
# requires monitors/env/exec/keybinds/windows, and keybinds.lua requires
# layouts.lua + split_workspaces.lua. Install starter first, then ferreo on
# top so the full-featured set wins; amd_vm.lua is a standalone alternative
# entry point (it requires init itself), so it is deliberately skipped.
install -d "$PREFIX/usr/share/zoolander/config"
install -m644 "$Z"/config/starter/*.lua "$PREFIX/usr/share/zoolander/config/"
for f in init.lua exec.lua keybinds.lua monitors.lua windows.lua \
         env.lua layouts.lua split_workspaces.lua; do
    install -m644 "$Z/config/ferreo/$f" "$PREFIX/usr/share/zoolander/config/"
done
install -d "$PREFIX/usr/share/zoolander/sounds"
install -m644 "$Z"/share/zoolander/sounds/*.wav \
    "$PREFIX/usr/share/zoolander/sounds/"
install -Dm644 "$Z/LICENSE" "$PREFIX/usr/share/doc/zoolander/LICENSE"

# --- 7. build + stage zoolander-settings ------------------------------------------
# The package's own recipe, as zenith runs it: the deps step fetches and
# compiles otter-render's C libraries with the bundled clang, then install
# stages the app under $DESTDIR$PREFIX.
log "building zoolander-settings $ZS_VERSION"
(
    cd "$SRC/zoolander-settings"
    export OTR
    "$OTR" run otr/build.otr -- deps
    DESTDIR="$PREFIX" "$OTR" run otr/build.otr -- install --prefix /usr --cpu baseline
)

# --- 8. checks ---------------------------------------------------------------------
log "checking results"
for f in "$PREFIX/usr/bin/zoolander" "$PREFIX/usr/bin/zoolander-settings"; do
    [ -x "$f" ] || { echo "build: missing $f" >&2; exit 1; }
    file "$f"
done
for f in "$PREFIX/usr/bin/zoolander" "$PREFIX/usr/bin/zoolander-settings"; do
    missing=$(ldd "$f" 2>/dev/null | grep "not found" || true)
    if [ -n "$missing" ]; then
        echo "build: $f has unresolved libraries:" >&2
        echo "$missing" >&2
        exit 1
    fi
done
# The zoolander binary must not need otr at runtime; the toolchain stays in
# /work/otr-out.
if strings "$PREFIX/usr/bin/zoolander" | grep -q "/usr/lib/otr\|libotr"; then
    echo "build: warning: zoolander references the otr toolchain" >&2
fi

tar -C "$PREFIX" -czf "$WORK/zoolander-stack-fc45-x86_64.tar.gz" .

# Per-component tarballs for the otter-shell installer (same usr/ layout).
log "packing per-component tarballs"
mkdir -p "$WORK/components"
(
    cd "$PREFIX"
    tar -czf "$WORK/components/zoolander.tar.gz" \
        usr/bin/zoolander usr/bin/zoolanderctl usr/bin/zoolander-session \
        usr/lib64/zoolander usr/lib64/libVkLayer_zoolander_wsi.so \
        usr/share/vulkan usr/share/wayland-sessions usr/share/xdg-desktop-portal \
        usr/share/zoolander usr/share/doc/zoolander
    tar -czf "$WORK/components/zoolander-settings.tar.gz" \
        usr/bin/zoolander-settings usr/share/applications/zoolander-settings.desktop \
        usr/share/icons/hicolor/*/apps/zoolander-settings.png
)

# Version sidecar (the same file the otter-shell build writes into):
# name=version per tarball, so the installer can record what it installed.
log "writing component versions"
V="$WORK/components/versions"
VNEW=$(mktemp "$WORK/components/.versions.new.XXXXXX")
printf 'zoolander=%s\nzooland=%s\nzoolander-settings=%s\notr=%s\n' \
    "$ZOO_VERSION" "$ZOO_VERSION" "$ZS_VERSION" "$OTR_VERSION" > "$VNEW"
VMERGE=$(mktemp "$WORK/components/.versions.merge.XXXXXX")
touch "$V"
awk -F= 'NR == FNR { drop[$1] = 1; next } !($1 in drop)' \
    <(cut -d= -f1 "$VNEW") "$V" > "$VMERGE"
cat "$VNEW" "$VMERGE" > "$V"
rm -f "$VNEW" "$VMERGE"

# Make the results world-readable.
chmod -R a+rX "$WORK" 2>/dev/null || true
du -sh "$PREFIX"
log "done: staged tree in $PREFIX, tarball in $WORK/zoolander-stack-fc45-x86_64.tar.gz (took $(( ($(date +%s) - START) / 60 )) min)"