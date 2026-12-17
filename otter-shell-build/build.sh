#! /bin/bash
# Builds the otr toolchain and the otter-shell desktop applications from
# source, natively on Fedora 45 (run with sudo: the dnf step needs root).
# No containers, no packaging. Everything lands under $WORK (default /work):
#
#   /work/src           sibling checkouts (otr resolves deps by relative path)
#   /work/boot          the boot otr toolchain, unpacked from the PikaOS .deb
#   /work/otr-out       otr built from source (stage 1 + installed toolchain)
#   /work/stage/<pkg>   one staged /usr tree per component (+ etc/ when staged)
#   /work/components    one tarball per component, for the installer
#   /work/.cache        otr/LLVM/mold/libc download cache, kept between runs
#
# The build recipe mirrors otter-zenith's debian/rules: for every app, run
# its "deps" step first (if it has one), then install into a DESTDIR. The
# repo/version pins come from the zenith clone's pins.json (train 0.13.0).
set -eu
START=$(date +%s)

# Root check: the dnf step and the default $WORK (/work) both need root.
if [ "$(id -u)" -ne 0 ]; then
    echo "error: run this script with sudo (sudo bash $0)" >&2
    exit 1
fi

# --- versions ---------------------------------------------------------------
# All overridable from the environment — the installer's update option uses
# this to move the stack to a newer train: OTR_VERSION, ZOO_VERSION.
OTR_VERSION=${OTR_VERSION:-0.2.8}
# The boot .deb stays pinned to the published 0.2.8 toolchain build whatever
# OTR_VERSION says — it only has to be new enough to build the source otr.
OTR_DEB=otr_0.2.8-101pika1_amd64_ac96bc48ca88f9a4.deb
OTR_DEB_URL="https://ppa.pika-os.com/pool/o/otr/$OTR_DEB"
ZOO_VERSION=${ZOO_VERSION:-0.1.67}   # zoolander/zooland, sibling insurance for the apps
ZENITH_REPO=otter-shell/otter-zenith

# The apps to build: otter-zenith's OTR_PACKAGES minus
#   - zoolander-settings (built by ../zoolander-build instead),
#   - otter-browser (Zig/WPE, deliberately not packaged here),
#   - otter-pkg, otter-first-setup, otter-welcome, otter-kernel-manager,
#     otter-device-manager (their "zapt" deps link the system libapt-pkg,
#     which Fedora does not ship — Debian-only),
#   - otter-rec (its NVENC writer includes cuda.h/cudaGL.h; Fedora ships no
#     CUDA headers and the only Debian source is a ~900 MB toolkit deb).
APPS="
otter-bar otter-launcher otter-files xdg-desktop-portal-otter otter-dock
otter-taskbar otter-search otter-assist otter-assistant otter-notifications
otter-wallpaper otter-osd otter-logout otter-overview otter-keybindhelp
otter-settings otter-theme-gen otter-polkit otter-keyring
otter-keyring-gui otter-lock otter-idle otter-nightlight otter-monitor
otter-term otter-jade otter-screenshot otter-clicker otter-shot otter-cal
otter-calc otter-clip otter-emoji otter-note otter-pick otter-timer
otter-weather otter-transcribe otter-vox otter-groove otter-music otter-video
otter-image-viewer otter-edit otter-layouts otter-appstream otter-installer
otter-greeter otter-bluetooth-plugin otter-shell-plugins otter-plugin-factory
"

WORK=${WORK:-/work}
SRC=$WORK/src
STAGE=$WORK/stage
COMPONENTS=$WORK/components
CACHE=$WORK/cache
# otr keeps its compiler and download caches under $HOME.
export HOME=$WORK
# Same CPU level for every build and prebuilt dep (zenith uses x86_64_v3;
# baseline keeps the binaries portable, like the zoolander build).
export OTR_CPU=baseline

log() { printf '\n==> %s\n' "$*"; }

# --- 0. clean previous results, keep the download cache -----------------------
# Sources and the otr toolchain ($WORK/otr-out) are kept on purpose: both
# build scripts share them, and the otr section below reuses or rebuilds it.
rm -rf "$STAGE" "$WORK/FAILED" "$WORK/CLONE_FAILED"
mkdir -p "$SRC" "$STAGE" "$COMPONENTS" "$CACHE"

# --- 1. tools ----------------------------------------------------------------
log "installing build tools"
# Core set: everything the otr toolchain and the otr app builds need.
dnf install -y -q \
    git curl tar xz gzip zstd binutils findutils which file diffutils patch \
    gcc gcc-c++ make cmake ninja-build pkgconf-pkg-config python3 \
    glslc glslang spirv-headers-devel libzstd-devel \
    >/dev/null
# Optional set: system libraries individual apps may link against. dnf fails
# the whole transaction on one unknown name, so install these one at a time.
OPTIONAL_TOOLS="
libdrm-devel mesa-libgbm-devel mesa-libEGL-devel mesa-libGLES-devel
vulkan-loader-devel vulkan-headers
libinput-devel libseat-devel systemd-devel pam-devel libcap-devel
libxcb-devel libX11-devel libXext-devel libXcursor-devel libXrandr-devel
freetype-devel harfbuzz-devel fontconfig-devel fribidi-devel
pipewire-devel
libxkbcommon-devel wayland-devel
openssl-devel sqlite-devel libsecret-devel libsoup3-devel glib2-devel
libssh-devel libmtp-devel libwebp-devel libjpeg-turbo-devel libpng-devel
libtiff-devel libass-devel libheif-devel libavif-devel libjxl-devel LibRaw-devel
libei-devel libeis-devel libva-devel enchant2-devel libarchive-devel
alsa-lib-devel libsndfile-devel
libavcodec-free-devel libavformat-free-devel libavutil-free-devel
libswresample-free-devel libswscale-free-devel libavfilter-free-devel
"
for p in $OPTIONAL_TOOLS; do
    dnf install -y -q "$p" >/dev/null 2>&1 \
        || log "note: $p not available in this Fedora release, skipped"
done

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

# Zig >= 0.17: the shared deps for PipeWire (otter-desktop), ghostty-vt
# (otter-term) and zapt build with zig. Fedora's zig package lags behind, so
# take the ziglang.org tarball (checksum-pinned) and point ZIG/PATH at it.
ZIG_VERSION=0.17.1
ZIG_SHA256=3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a
if [ ! -x "$WORK/zig/zig" ]; then
    log "installing zig $ZIG_VERSION"
    curl -sfL -o "$CACHE/zig.tar.xz" \
        "https://ziglang.org/download/$ZIG_VERSION/zig-x86_64-linux-$ZIG_VERSION.tar.xz"
    echo "$ZIG_SHA256  $CACHE/zig.tar.xz" | sha256sum -c -
    mkdir -p "$WORK/zig"
    tar -xJf "$CACHE/zig.tar.xz" -C "$WORK/zig" --strip-components=1
fi
export ZIG="$WORK/zig/zig"
export PATH="$WORK/zig:$PATH"

# --- 2. sources ---------------------------------------------------------------
# otr resolves package dependencies by relative path (../../<repo>/otr), so
# every repo lands as a sibling of the ones that depend on it, under /work/src.
clone() { # <gitea-path> <ref> <dest> — never fatal; records CLONE_FAILED
    if [ -d "$3/.git" ]; then
        # Reuse the clone only when it already sits at the wanted ref — a
        # different one (an update moved the pins) means re-clone at the tag.
        if [ "$(cat "$3/.cloned-at" 2>/dev/null)" = "$2" ]; then
            return 0
        fi
        log "note: re-cloning $(basename "$3") at $2 (was $(cat "$3/.cloned-at" 2>/dev/null))"
        rm -rf "$3"
    fi
    if git clone -q --depth 1 -b "$2" "https://git.pika-os.com/$1.git" "$3" 2>/dev/null; then
        printf '%s\n' "$2" > "$3/.cloned-at"
        return 0
    fi
    log "warning: no tag '$2' for $1, falling back to the default branch"
    if git clone -q --depth 1 "https://git.pika-os.com/$1.git" "$3" 2>/dev/null; then
        printf 'default-branch\n' > "$3/.cloned-at"
        return 0
    fi
    log "CLONE FAILED: $1 (missing or private?)"
    rm -rf "$3"
    echo "$1" >> "$WORK/CLONE_FAILED"
    return 0
}

log "cloning the zenith packaging repo (pins + fonts)"
# zenith carries the train — always take a fresh copy so pins.json is current.
rm -rf "$SRC/otter-zenith"
clone "$ZENITH_REPO" main "$SRC/otter-zenith"

# Clone every pinned repo at its pinned tag. pins.json holds {"packages":
# {repo: version}} for train 0.13.0; the tags are v<version>. otter-browser
# is skipped (not built here).
log "cloning pinned sources"
python3 - "$SRC/otter-zenith/pins.json" <<'PYEOF' > "$WORK/clone-list.txt"
import json, sys
pins = json.load(open(sys.argv[1]))
# otter-browser: Zig/WPE build, deliberately skipped.
# otter-assist-data: no repo of its own — it is a data split; its files
# (lib/otter-assist/indexes, share/otter-shell/zidx) are staged by
# otter-assist's own otr install step.
skip = {"otter-browser", "otter-assist-data"}
for repo, ver in sorted(pins["packages"].items()):
    if repo not in skip:
        print(f"{repo} {ver}")
PYEOF
while read -r repo ver; do
    # otter-bluetooth-plugin lives in a differently named repo (zenith's
    # main.sh maps it); clone it under the package name.
    src_repo=$repo
    [ "$repo" = "otter-bluetooth-plugin" ] && src_repo="bluetooth-applet-plugin"
    clone "otter-shell/$src_repo" "v$ver" "$SRC/$repo"
done < "$WORK/clone-list.txt"
# zoolander/zooland are not zenith pins but some apps may reference them as
# siblings; cheap insurance.
clone otter-shell/zoolander "v$ZOO_VERSION" "$SRC/zoolander"
clone otter-shell/zooland   "v$ZOO_VERSION" "$SRC/zooland"
clone general-packages/otr  "v$OTR_VERSION" "$SRC/otr"

# The live Debian pool has dropped glibc 2.44-3 (it carries 2.44-5 now), so
# the two arm64 debs bundle.sh pins 404 there. The snapshot archive still has
# them, byte-identical (checksums are pinned upstream in bundle.sh).
sed -i -e 's|\$debian/g/glibc/libc6_2\.44-3_arm64\.deb|$debian_snapshot/20261201T000000Z/pool/main/g/glibc/libc6_2.44-3_arm64.deb|' \
       -e 's|\$debian/g/glibc/libc6-dev_2\.44-3_arm64\.deb|$debian_snapshot/20261201T000000Z/pool/main/g/glibc/libc6-dev_2.44-3_arm64.deb|' \
    "$SRC/otr/tools/libc/bundle.sh"
grep -q '20261201T000000Z/pool/main/g/glibc' "$SRC/otr/tools/libc/bundle.sh" \
    || { echo "build: could not patch bundle.sh for the Debian snapshot" >&2; exit 1; }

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
    otr_build() {
        (
            cd "$SRC/otr"
            "$BOOT" run build.otr -- install --out "$WORK/otr-out" --boot "$BOOT"
        )
    }
    if ! otr_build; then
        # bundle.sh pulls Debian packages from pika-os.com and snapshot.debian.org;
        # those hosts hiccup now and then, and the retry usually rides it out.
        log "otr build failed — retrying once (transient downloads are the usual cause)"
        otr_build
    fi
    echo "$OTR_STAMP_VALUE" > "$OTR_STAMP"
fi
OTR=$WORK/otr-out/bin/otr
export OTR
[ -x "$OTR" ] || { echo "build: no compiler at $OTR" >&2; exit 1; }

# --- 5. fonts component (otter-shell-fonts) -----------------------------------
log "staging otter-shell-fonts"
mkdir -p "$STAGE/otter-shell-fonts/usr/share/fonts/otter-shell"
cp "$SRC/otter-zenith"/fonts/*.ttf "$STAGE/otter-shell-fonts/usr/share/fonts/otter-shell/"

# --- 5b. ggml-vulkan shader-gen fixup --------------------------------------------
# Fedora 45's glslc (spirv-tools 2026.4) spirv-opt mis-optimizes the cooperative
# matrix 2 (_cm2) compute shaders that otter-assist / otter-vox / otter-transcribe
# vendor from ggml and aborts their deps step with:
#   shaderc: internal error: compilation succeeded but failed to optimize:
#   Invalid capability operand: 5447
# Upstream already skips spirv-opt (-O) for the cm1 / bf16 / rope / dot2 shader
# families for the same class of spirv-opt bugs but forgets the _cm2 family.
# Extend that guard so _cm2 shaders compile without -O (still valid SPIR-V, just
# unoptimized). Idempotent: the sed anchor disappears once the file is patched.
# otter-assist vendors llama.cpp as a git *submodule*, which the plain clone
# above leaves empty; otr's deps step (section 6) would otherwise populate it
# only after this fixup has run. Initialise every submodule now (shallow,
# non-fatal) so the generator sources exist and get patched below.
for repo in "$SRC"/*/; do
    [ -f "${repo}.gitmodules" ] || continue
    ( cd "$repo" && git submodule update --init --depth 1 ) 2>/dev/null \
        || log "note: submodule init failed in $(basename "$repo"); deps step will retry"
done

gen_files=$(find "$SRC" -path '*/ggml-vulkan/vulkan-shaders/vulkan-shaders-gen.cpp' 2>/dev/null || true)
if [ -n "$gen_files" ]; then
    log "patching vendored ggml-vulkan shader generators (skip spirv-opt for _cm2)"
    echo "$gen_files" | while read -r f; do
        sed -i 's/if (!coopmat && name.find("bf16")/if (!coopmat \&\& name.find("_cm2") == std::string::npos \&\& name.find("bf16")/' "$f"
        log "  patched: ${f#"$SRC"/}"
    done
fi

# --- 6. deps steps ---------------------------------------------------------------
# Zenith runs every deps step before any install, one at a time: several
# apps share otter-lua's, otter-desktop's and otter-render's builds, and
# dep() serialises them with flock anyway.
log "running deps steps"
: > "$WORK/FAILED"
for app in $APPS; do
    [ -d "$SRC/$app" ] || { log "MISSING source tree: $app"; echo "$app source" >> "$WORK/FAILED"; continue; }
    if grep -q '"deps"' "$SRC/$app/otr/build.otr" 2>/dev/null; then
        log "deps: $app"
        ( cd "$SRC/$app" && "$OTR" run otr/build.otr -- deps ) \
            || { log "FAILED: deps $app"; echo "$app deps" >> "$WORK/FAILED"; }
    fi
done

# --- 7. install steps -------------------------------------------------------------
log "installing components"
for app in $APPS; do
    [ -d "$SRC/$app" ] || continue
    if grep -q "^$app \(deps\|source\)" "$WORK/FAILED" 2>/dev/null; then
        log "skipping $app (its deps step failed)"; continue
    fi
    log "install: $app"
    if ! ( cd "$SRC/$app" \
           && DESTDIR="$STAGE/$app" "$OTR" run otr/build.otr -- install --prefix /usr --cpu baseline ) \
       ; then
        log "FAILED: install $app"
        echo "$app install" >> "$WORK/FAILED"
        rm -rf "$STAGE/$app"
    fi
done

# --- 8. per-component fixups ------------------------------------------------------
# Zenith moves anything otr staged under usr/etc to the real /etc; replicate
# that so the tarballs extract straight onto the root.
for d in "$STAGE"/*/; do
    if [ -d "$d/usr/etc" ]; then
        mkdir -p "$d/etc"
        cp -a "$d/usr/etc/." "$d/etc/"
        rm -rf "$d/usr/etc"
    fi
done
# The greeter's tmpfiles drop-in, as zenith's rules install it.
if [ -d "$STAGE/otter-greeter" ] \
   && [ -f "$SRC/otter-zenith/debian/otter-greeter.service.d/tmpfiles.conf" ]; then
    install -Dm644 "$SRC/otter-zenith/debian/otter-greeter.service.d/tmpfiles.conf" \
        "$STAGE/otter-greeter/usr/lib/systemd/system/otter-greeter.service.d/tmpfiles.conf"
fi
# No model packages here: drop any staged model blobs (the AI apps need their
# models downloaded separately; see the README).
nmodels=$(find "$STAGE" -name '*.gguf' 2>/dev/null | wc -l)
if [ "$nmodels" -gt 0 ]; then
    log "dropping $nmodels staged model file(s) (download separately)"
    find "$STAGE" -name '*.gguf' -delete
fi

# --- 9. checks ---------------------------------------------------------------------
log "checking results"
BINFAIL=0
for f in "$STAGE"/*/usr/bin/*; do
    [ -f "$f" ] || continue
    file -L "$f" | grep -q ELF || { echo "check: $f is not an ELF binary" >&2; BINFAIL=1; }
    missing=$(ldd "$f" 2>/dev/null | grep "not found" || true)
    if [ -n "$missing" ]; then
        echo "check: $f has unresolved libraries:" >&2
        echo "$missing" >&2
        BINFAIL=1
    fi
done
[ "$BINFAIL" = 0 ] || echo "build: warning: some binaries failed the checks" >&2

# --- 10. component tarballs --------------------------------------------------------
log "packing component tarballs"
: > "$COMPONENTS/MANIFEST"
for d in "$STAGE"/*/; do
    pkg=$(basename "$d")
    [ -d "$d/usr" ] || [ -d "$d/etc" ] || { log "empty stage for $pkg, skipped"; continue; }
    parts=usr
    [ -d "$d/etc" ] && parts="usr etc"
    tar -C "$d" -czf "$COMPONENTS/$pkg.tar.gz" $parts
    size=$(du -h "$COMPONENTS/$pkg.tar.gz" | cut -f1)
    files=$(tar -tzf "$COMPONENTS/$pkg.tar.gz" | wc -l)
    printf '%-28s %8s  %4s files\n' "$pkg" "$size" "$files" >> "$COMPONENTS/MANIFEST"
done
cat "$COMPONENTS/MANIFEST"

# Version sidecar: name=version per tarball, written next to them so the
# installer can record what it installed and the update check can compare it
# against the train. Merged into any existing versions file — zoolander-build
# writes its own entries (zoolander, zoolander-settings, ...) into the same
# file; only the entries this run produced are replaced.
log "writing component versions"
V="$COMPONENTS/versions"
VNEW=$(mktemp "$COMPONENTS/.versions.new.XXXXXX")
: > "$VNEW"
for d in "$STAGE"/*/; do
    pkg=$(basename "$d")
    [ -f "$COMPONENTS/$pkg.tar.gz" ] || continue
    case "$pkg" in
        otter-shell-fonts) ver=zenith ;;   # staged from the zenith clone, not versioned
        *) ver=$(awk -v p="$pkg" '$1 == p {print $2}' "$WORK/clone-list.txt" | head -1) ;;
    esac
    printf '%s=%s\n' "$pkg" "${ver:-unknown}" >> "$VNEW"
done
printf 'otr=%s\n' "$OTR_VERSION" >> "$VNEW"
VMERGE=$(mktemp "$COMPONENTS/.versions.merge.XXXXXX")
touch "$V"
awk -F= 'NR == FNR { drop[$1] = 1; next } !($1 in drop)' \
    <(cut -d= -f1 "$VNEW") "$V" > "$VMERGE"
cat "$VNEW" "$VMERGE" > "$V"
rm -f "$VNEW" "$VMERGE"

# Make the results world-readable.
chmod -R a+rX "$WORK" 2>/dev/null || true

if [ -s "$WORK/FAILED" ]; then
    echo >&2
    echo "build: FAILED components:" >&2
    cat "$WORK/FAILED" >&2
    exit 1
fi
log "done: component tarballs in $COMPONENTS (took $(( ($(date +%s) - START) / 60 )) min)"