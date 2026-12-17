#! /bin/bash
# Interactive installer for the otter-shell desktop stack.
#
# Installs prebuilt component tarballs (from otter-shell-build/output and
# zoolander-build/output, or a directory you point it at) onto the system
# with sudo tar. When a tarball is missing, it offers to run the matching
# build script (zoolander-build/build.sh or otter-shell-build/build.sh)
# first and installs afterwards. Numbered choices:
#
#   1  Choose otter-shell components — checkbox list of the otter-shell apps and the
#      settings app (zoolander and the greeter are choices 2 and 4, not in
#      this list)
#   2  Zoolander + zoolander-settings
#   3  Full desktop — everything above plus the other apps and the AI extras
#      (still no display manager; that is choice 4)
#   4  Otter greeter — the display manager, installed as an optional extra
#   5  Update — check what is installed against the current train, then
#      rebuild and reinstall what moved
#
# Usage:
#   ./install.sh                 interactive menu
#   ./install.sh --list          show which components were found
#   ./install.sh --update-check  compare installed vs train, report, change nothing
#   ./install.sh --help          usage
#   ./install.sh <components-dir>   use one directory holding the tarballs
set -eu

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    cat <<'EOF'
otter-shell installer — installs the otter-shell desktop stack from
prebuilt component tarballs, or builds them on the spot when missing.

Usage:
  ./install.sh                    interactive menu
  ./install.sh --list             show which components were found
  ./install.sh --update-check     compare installed vs the current train
                                  (exits 0 when up to date, 1 when updates
                                  are available, 2 on error — changes nothing)
  ./install.sh --help             this help
  ./install.sh <components-dir>   use one directory holding the tarballs

Menu choices:
  1  Choose otter-shell components      tick what you want with space, then enter
  2  Zoolander                          desktop shell + zoolander-settings
  3  Full desktop                       everything except the display manager
  4  Otter greeter                      display manager (optional add-on)
  5  Update                             check the train, rebuild and reinstall
                                        what you have installed
  l  show what is available
  q  quit

Note: building missing components requires Fedora 45 or newer (the otr
toolchain needs glibc 2.44). Installing existing tarballs works anywhere.
EOF
    exit 0
fi

HERE="$(cd "$(dirname "$0")" && pwd)"

# --- presentation ---------------------------------------------------------------
# Colour only when stdout is a terminal; plain text when piped or redirected.
if [ -t 1 ]; then
    BOLD=$'\e[1m' DIM=$'\e[2m' CYAN=$'\e[36m' GREEN=$'\e[32m' \
          YELLOW=$'\e[33m' RED=$'\e[31m' RST=$'\e[0m'
else
    BOLD='' DIM='' CYAN='' GREEN='' YELLOW='' RED='' RST=''
fi

# --- component groups (mirroring otter-zenith's metapackages) ----------------
# Otter Shell core, from the otter-shell-core metapackage.
# (otter-rec is not listed: its NVENC writer needs NVIDIA CUDA headers,
# which Fedora does not ship, so the build script skips it.)
CORE=(
    xdg-desktop-portal-otter otter-bar otter-launcher otter-term
    otter-wallpaper otter-osd otter-notifications otter-polkit
    otter-keyring otter-keyring-gui otter-idle otter-lock otter-logout
    otter-theme-gen otter-search otter-clip otter-weather otter-screenshot
    otter-overview otter-shell-fonts
)
SETTINGS=(otter-settings)
# AI/speech extras, from the otter-shell-extras metapackage. The model files
# are not part of these tarballs and must be downloaded separately.
# (otter-assist-data needs no entry: its knowledge indexes ship inside the
# otter-assist tarball.)
EXTRAS=(otter-transcribe otter-vox otter-assist otter-assistant)
# The rest of the desktop, from the otter-shell metapackage (minus the
# greeter, which is choice 4) plus the remaining built apps.
# Not here: otter-pkg, otter-first-setup, otter-welcome, otter-kernel-manager
# and otter-device-manager — their zapt deps link the system libapt-pkg,
# which Fedora does not ship (Debian-only).
APPS_REST=(
    otter-files otter-dock otter-taskbar otter-keybindhelp
    otter-monitor otter-jade otter-clicker otter-shot otter-cal otter-calc
    otter-emoji otter-note otter-pick otter-timer otter-nightlight otter-music
    otter-video otter-image-viewer otter-edit otter-layouts otter-groove
    otter-appstream otter-shell-plugins
    otter-plugin-factory otter-bluetooth-plugin
)
GREETER=(otter-greeter)
ZOOLANDER=(zoolander zoolander-settings)

# --- locate the tarballs -------------------------------------------------------
SEARCH_DIRS=()
if [ $# -ge 1 ] && [ "$1" != "--list" ] && [ -d "$1" ]; then
    SEARCH_DIRS=("$1")
else
    SEARCH_DIRS=(
        "$HERE/components"
        "/work/components"
        "$HERE/output/components"
        "$HERE/otter-shell-build/output/components"
        "$HERE/zoolander-build/output/components"
    )
fi

# resolve <component> -> path of its tarball, or nothing
resolve() {
    local d
    for d in "${SEARCH_DIRS[@]}"; do
        [ -f "$d/$1.tar.gz" ] && { printf '%s' "$d/$1.tar.gz"; return 0; }
    done
    return 1
}

list_components() {
    local seen=" " name d found=0
    for d in "${SEARCH_DIRS[@]}"; do
        [ -d "$d" ] || continue
        echo "components in $d:"
        for f in "$d"/*.tar.gz; do
            [ -f "$f" ] || continue
            name=$(basename "$f" .tar.gz)
            case "$seen" in *" $name "*) continue ;; esac
            seen+="$name "
            printf '  %-28s %s%s%s\n' "$name" "$DIM" "$(du -h "$f" | cut -f1)" "$RST"
            found=1
        done
    done
    [ "$found" = 1 ] || echo "  (none found — run the build scripts first)"
}

if [ "${1:-}" = "--list" ]; then
    list_components
    exit 0
fi

# --- sudo handling ---------------------------------------------------------------
SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    command -v sudo >/dev/null 2>&1 || { echo "error: need root or sudo" >&2; exit 1; }
    SUDO="sudo"
fi

# Everything the installer does — builds and installs — is appended here so a
# failed run can be diagnosed after the fact.
INSTALL_LOG=${OTTER_INSTALL_LOG:-/var/lib/otter-shell-installer.log}

INSTALLED=()
MISSING=()
FAILED=()

# --- installed-state ---------------------------------------------------------------
# Every successful install records name=version into the state DB, so the
# update option (menu 5 / --update-check) can compare what is on the system
# against the current train. Versions come from the `versions` sidecar the
# build scripts write next to the tarballs; installs from before that show
# up as "unknown". The DB is world-readable so the check needs no root.
STATE_DIR=${OTTER_STATE_DIR:-/var/lib/otter-shell-installer}
STATE_DB=$STATE_DIR/installed

# component_version <name> — the version listed for <name> in the versions
# sidecar of whichever search dir has one, else "unknown".
component_version() {
    local d v=""
    for d in "${SEARCH_DIRS[@]}"; do
        [ -f "$d/versions" ] || continue
        v=$(awk -F= -v n="$1" '$1 == n {print $2; exit}' "$d/versions")
        [ -n "$v" ] && break
    done
    printf '%s' "${v:-unknown}"
}

# record_installed <name> <version> — idempotent upsert into the state DB.
record_installed() {
    local name=$1 ver=$2 tmp
    $SUDO mkdir -p "$STATE_DIR"
    $SUDO touch "$STATE_DB"
    tmp=$($SUDO mktemp "$STATE_DIR/.installed.XXXXXX") || return 1
    {
        awk -F= -v n="$name" '$1 != n' "$STATE_DB" 2>/dev/null || true
        printf '%s=%s\n' "$name" "$ver"
    } | $SUDO tee "$tmp" >/dev/null
    $SUDO mv "$tmp" "$STATE_DB"
    $SUDO chmod 0644 "$STATE_DB"
}

# --- AI model downloads --------------------------------------------------------
# The AI apps need model files that are not part of the component tarballs.
# After installing one of them, the installer offers to fetch the right
# file. The destinations are where the built apps look for them.
MODELS_DIR=/usr/share/otter-shell/models

fetch_model() { # fetch_model <url> <destination> — downloads as root
    local url=$1 dest=$2
    $SUDO mkdir -p "$(dirname "$dest")"
    if ! $SUDO curl -fL --progress-bar -o "$dest" "$url"; then
        $SUDO rm -f "$dest"
        echo "  download failed: $url" >&2
        return 1
    fi
}

offer_model() { # offer_model <component> — offer that app's model download
    local app=$1 dest n=0 base
    case "$app" in
        otter-assist)
            dest="$MODELS_DIR/assist/otter-assist-LFM2.5-2.6B-v2-userservice-IQ4_XS.gguf"
            [ -f "$dest" ] && { echo "  model already present"; return 0; }
            confirm "Download the assistant model now? (~1.6 GB — the public LFM2.5 2.6B; the fine-tuned original is not published)" || return 0
            fetch_model "https://huggingface.co/LiquidAI/LFM2.5-2.6B-GGUF/resolve/main/LFM2.5-2.6B-Q4_0.gguf" "$dest"
            ;;
        otter-transcribe)
            dest="$MODELS_DIR/transcribe/tdt_ctc-110m-f16.gguf"
            [ -f "$dest" ] && { echo "  model already present"; return 0; }
            confirm "Download the transcription model now? (~255 MB)" || return 0
            fetch_model "https://git.pika-os.com/api/v1/repos/otter-shell/otter-transcribe/raw/models/transcribe/tdt_ctc-110m-f16.gguf" "$dest"
            ;;
        otter-vox)
            base="https://git.pika-os.com/api/v1/repos/otter-shell/otter-vox/raw/models/audio8"
            dest="$MODELS_DIR/vox/audio8/audio8-q5_0.gguf"
            [ -f "$dest" ] && { echo "  model already present"; return 0; }
            confirm "Download the speech model now? (~650 MB, plus two small voice files)" || return 0
            for f in audio8-q5_0.gguf tokenizer.json audio8-en-calm.codes fer.codes; do
                fetch_model "$base/$f" "$MODELS_DIR/vox/audio8/$f" || return 1
            done
            ;;
        *) return 0 ;;
    esac
}

# install_one <component> — never aborts the run on a bad tarball; the
# failure is collected and reported in the summary.
install_one() {
    local name=$1 path
    if ! path=$(resolve "$name"); then
        echo "  skip $name: no tarball found"
        MISSING+=("$name")
        return 0
    fi
    echo "  install $name ..."
    if $SUDO tar -xzf "$path" -C /; then
        INSTALLED+=("$name")
        # Record what went in, for reference.
        echo "$(date -Is) install $name $path" \
            | $SUDO tee -a "$INSTALL_LOG" >/dev/null
        # Remember the version for the update check (menu 5).
        record_installed "$name" "$(component_version "$name")" || true
        # AI apps need their model files too — offer to fetch them.
        case "$name" in
            otter-assist|otter-transcribe|otter-vox) offer_model "$name" || true ;;
        esac
    else
        printf '  %sFAILED%s  %s: could not extract %s\n' \
            "$RED$BOLD" "$RST" "$name" "$path" >&2
        FAILED+=("$name")
    fi
}

confirm() { # confirm <prompt> -> exit 0 on yes
    local ans=""
    read -r -p "$1 [y/N] " ans || true
    case "$ans" in [Yy]|[Yy][Ee][Ss]) return 0 ;; *) return 1 ;; esac
}

ask_part() { # ask_part <component> [n/total] -> exit 0 when the user says yes
    local name=$1 tag=${2:+[$2] } ans="" note=""
    resolve "$name" >/dev/null 2>&1 || note=" (tarball missing — will be built)"
    read -r -p "  ${tag}install $name$note? [y/N] " ans || true
    case "$ans" in [Yy]|[Yy][Ee][Ss]) return 0 ;; *) return 1 ;; esac
}

# --- interactive multi-select -------------------------------------------------
# select_items <item...>: a checkbox list that fills the terminal — the list
# scrolls when there are more items than fit on screen. Arrows (or PgUp/PgDn)
# move, space toggles, enter accepts (results land in SELECTED), q cancels.
# Returns 0 on accept, 1 on cancel, and 2 when stdin is not a terminal —
# then the caller falls back to the per-item y/n questions.
SELECTED=()
select_items() {
    [ $# -gt 0 ] && [ -t 0 ] || return 2
    local -a items=("$@") on
    local i n=${#items[@]} cur=0 top=0 key seq c term_h term_w name_w hint sz
    local page_rows lines_drawn
    for ((i = 0; i < n; i++)); do on[i]=0; done
    # The frame owns the whole screen: clear first and pin the frame to the
    # top. Drawing it wherever the cursor happened to sit made every redraw
    # that reached the bottom edge scroll the screen — that was the smearing.
    printf '\033[2J\033[H'
    while :; do
        # --- re-measure the screen every frame so a mid-session resize
        # just re-fits instead of wrapping lines out of shape
        sz=$(stty size 2>/dev/null)
        if [[ $sz =~ ^[0-9]+\ +[0-9]+$ ]]; then
            term_h=${sz%% *}; term_w=${sz##* }
        else
            term_h=24; term_w=80
        fi
        page_rows=$(( term_h - 2 ))
        (( page_rows < 1 )) && page_rows=1
        (( page_rows > n )) && page_rows=$n
        lines_drawn=$(( page_rows + 1 ))    # title row + item rows
        # keep every line a column short of the edge so nothing can wrap
        name_w=$(( term_w - 9 ))
        (( name_w < 1 )) && name_w=1
        # --- keep the cursor visible; scroll the window when needed
        if (( cur < top )); then
            top=$cur
        elif (( cur >= top + page_rows )); then
            top=$(( cur - page_rows + 1 ))
        fi
        # --- draw one frame; every row is erased before it is drawn
        hint="  space=toggle  up/down=scroll  enter=ok  q=cancel  [$(( cur + 1 ))/$n]"
        printf '\r\033[K%s\n' "${hint:0:$(( term_w - 1 ))}"
        for ((i = 0; i < page_rows; i++)); do
            local idx=$(( top + i ))
            printf '\r\033[K'
            if (( idx < n )); then
                if (( idx == cur )); then
                    printf '  %s>%s ' "$CYAN$BOLD" "$RST"
                else
                    printf '    '
                fi
                if (( on[idx] )); then
                    printf '%s[x]%s ' "$GREEN$BOLD" "$RST"
                else
                    printf '%s[ ]%s ' "$DIM" "$RST"
                fi
                printf '%s\n' "${items[idx]:0:$name_w}"
            else
                printf '\n'   # padding keeps the frame height constant
            fi
        done
        # park the cursor back on the title row; the next frame redraws over
        # the same rows, so the screen never scrolls
        printf '\033[%dA\r' "$lines_drawn"
        # --- wait for one key
        IFS= read -rsn1 key || { printf '\033[%dB\r' "$lines_drawn"; printf '\n'; return 1; }
        case "$key" in
            " ") on[cur]=$(( 1 - on[cur] )) ;;
            "")
                # enter — step below the frame and report the picks
                printf '\033[%dB\r' "$lines_drawn"
                SELECTED=()
                for ((i = 0; i < n; i++)); do
                    if (( on[i] )); then SELECTED+=("${items[i]}"); fi
                done
                return 0 ;;
            $'\x1b')
                # read the escape sequence a byte at a time: arrows end after
                # two bytes ("[A"/"[B"), PgUp/PgDn after three ("[5~"/"[6~") —
                # a fixed-length read would wait for a byte that never comes
                # and swallow the next real keypress.
                seq=""; c=""
                IFS= read -rsn1 -t 0.5 c || c=""
                seq="$c"
                if [ -n "$c" ] && [ "$c" != "~" ]; then
                    IFS= read -rsn1 -t 0.5 c || c=""
                    seq="$seq$c"
                fi
                if [ "$seq" = "[5" ] || [ "$seq" = "[6" ]; then
                    IFS= read -rsn1 -t 0.5 c || c=""
                    seq="$seq$c"
                fi
                case "$seq" in
                    # arrows in both normal ("[A"/"[B") and application mode
                    # ("OA"/"OB") encodings — some terminals send the latter
                    "[A"|OA) if (( cur > 0 )); then cur=$((cur - 1)); fi ;;
                    "[B"|OB) if (( cur < n - 1 )); then cur=$((cur + 1)); fi ;;
                    "[5~") cur=$(( cur - page_rows )); if (( cur < 0 )); then cur=0; fi ;;
                    "[6~") cur=$(( cur + page_rows )); if (( cur > n - 1 )); then cur=$(( n - 1 )); fi ;;
                esac ;;
            q|Q|$'\x03') printf '\033[%dB\r' "$lines_drawn"; printf '\n'; return 1 ;;
        esac
    done
}

# Fedora 44 and newer are supported: on glibc < 2.44 (F44/Nobara) the build
# scripts rebuild the boot LLVMgold.so against the host glibc. Warn only for
# anything older, where the build is not expected to work.
check_build_host() {
    if [ -r /etc/os-release ] \
       && ! grep -Eq '^VERSION_ID="?(4[4-9]|[5-9][0-9])' /etc/os-release; then
        echo
        echo "warning: the build scripts are written for Fedora 44 or newer" >&2
        echo "warning: (the otr toolchain is built for recent glibc); the build" >&2
        echo "warning: is not expected to work on this system." >&2
    fi
}

# Build script for a component, when its tarball has to be created.
build_script_for() {
    case "$1" in
        zoolander|zoolander-settings) printf '%s' "$HERE/zoolander-build/build.sh" ;;
        *)                            printf '%s' "$HERE/otter-shell-build/build.sh" ;;
    esac
}

# ensure_built <component...>: build whatever tarballs are missing, then
# re-check. The otter-shell build script builds the whole app set in one go
# (it shares deps steps), so one run covers any number of its components.
ensure_built() {
    local names=("$@") missing=() n s ran=""
    for n in "${names[@]}"; do
        resolve "$n" >/dev/null 2>&1 || missing+=("$n")
    done
    [ ${#missing[@]} -eq 0 ] && return 0
    echo
    echo "No tarballs found yet for: ${missing[*]}"
    confirm "Build them now? (the first build also builds the otr toolchain — later builds reuse it)" || return 1
    check_build_host
    for n in "${missing[@]}"; do
        s=$(build_script_for "$n")
        case " $ran " in *" $s "*) continue ;; esac
        ran+=" $s"
        if [ ! -f "$s" ]; then
            echo "error: build script not found: $s" >&2
            return 1
        fi
        # run_build_logged keeps the full build output in the log; its return
        # code is the build script's own (PIPESTATUS-based, not tee's).
        run_build_logged "$s" || {
            echo "error: $s failed (see $INSTALL_LOG)" >&2
            return 1
        }
    done
    for n in "${missing[@]}"; do
        resolve "$n" >/dev/null 2>&1 || {
            echo "error: still no tarball for $n after building" >&2
            return 1
        }
    done
    return 0
}

install_set() { # install_set <name...> — with one confirmation
    local names=("$@") n
    INSTALLED=(); MISSING=(); FAILED=()
    echo
    echo "The following components will be extracted onto / :"
    for n in "${names[@]}"; do
        if resolve "$n" >/dev/null; then
            printf '  + %s\n' "$n"
        else
            printf '  - %s (tarball missing, will be skipped)\n' "$n"
            MISSING+=("$n")
        fi
    done
    echo
    echo "Note: extraction overwrites existing files at these paths."
    confirm "Proceed?" || { echo "aborted."; return 1; }
    for n in "${names[@]}"; do
        resolve "$n" >/dev/null && install_one "$n"
    done
    # otter-lock needs a PAM service file that upstream does not ship
    if printf '%s\n' "${INSTALLED[@]}" | grep -qx otter-lock; then
        lock_pam_setup
    fi
    echo
    printf '  %sinstalled %s of %s component(s)%s\n' \
        "$GREEN$BOLD" "${#INSTALLED[@]}" "${#names[@]}" "$RST"
    if [ ${#FAILED[@]} -gt 0 ]; then
        printf '  %sfailed:%s   %s%s  (see the error above)%s\n' \
            "$RED$BOLD" "$RST" "$RST" "${FAILED[*]}" "$RST" >&2
    fi
    if [ ${#MISSING[@]} -gt 0 ]; then
        printf '  %smissing:%s  %s%s  (no tarball found — rerun and choose to\n' \
            "$YELLOW" "$RST" "$RST" "${MISSING[*]}" >&2
        printf '           build, or download the tarballs first)%s\n' "$RST" >&2
    fi
    if [ ${#FAILED[@]} -eq 0 ] && [ ${#INSTALLED[@]} -gt 0 ]; then
        echo
        echo "Log out and pick a session at your login screen to use it."
    fi
    return 0
}

# --- greeter-specific setup (ports zenith's otter-greeter.postinst) ------------
greeter_setup() {
    [ -d /usr/share/otter-greeter/skel ] || return 0
    if ! getent group otter-greeter >/dev/null; then
        $SUDO groupadd -r otter-greeter
    fi
    if ! getent passwd otter-greeter >/dev/null; then
        $SUDO useradd -r -d /var/lib/otter-greeter -g otter-greeter \
            -G video,render -s /usr/sbin/nologin otter-greeter
    else
        $SUDO usermod -aG video,render otter-greeter 2>/dev/null || true
    fi
    $SUDO install -d -o otter-greeter -g otter-greeter -m 0750 \
        /var/lib/otter-greeter
    # Seed the wallpaper-reactive theme config, keeping anything already there.
    local f
    for f in theme.conf otter-theme-gen.conf generated-colors.conf; do
        [ -f "/usr/share/otter-greeter/skel/otter-shell/$f" ] \
            && $SUDO test -e "/var/lib/otter-greeter/.config/otter-shell/$f" \
            || $SUDO install -D -o otter-greeter -g otter-greeter -m 0644 \
                 "/usr/share/otter-greeter/skel/otter-shell/$f" \
                 "/var/lib/otter-greeter/.config/otter-shell/$f" 2>/dev/null || true
    done
    for f in layouts/current.conf spacing/standard.conf; do
        [ -f "/usr/share/otter-greeter/skel/otter-shell/$f" ] \
            && $SUDO test -e "/var/lib/otter-greeter/.config/otter-shell/$f" \
            || $SUDO install -D -o otter-greeter -g otter-greeter -m 0644 \
                 "/usr/share/otter-greeter/skel/otter-shell/$f" \
                 "/var/lib/otter-greeter/.config/otter-shell/$f" 2>/dev/null || true
    done
    $SUDO chown -R otter-greeter:otter-greeter /var/lib/otter-greeter \
        2>/dev/null || true
}

# --- otter-lock PAM service ----------------------------------------------------
# Upstream (git.pika-os.com/otter-shell/otter-lock) ships no PAM service file:
# pam_start("otter-lock") then falls back to /etc/pam.d/other, a deny stack,
# so every password is rejected and the lockscreen can never be unlocked.
# Field-verified fix, same include pattern as the greeter's shipped data/pam
# files. Only written when missing — never overwrites a local one.
lock_pam_setup() {
    [ -e /etc/pam.d/otter-lock ] && return 0
    $SUDO tee /etc/pam.d/otter-lock >/dev/null <<'EOF'
#%PAM-1.0
# otter-lock: session lockscreen unlock.
auth       include      system-auth
account    include      system-auth
password   include      system-auth
session    include      system-auth
EOF
    echo "$(date -Is) install /etc/pam.d/otter-lock" \
        | $SUDO tee -a "$INSTALL_LOG" >/dev/null
    echo "  wrote /etc/pam.d/otter-lock (PAM service for otter-lock)"
}

greeter_notes() {
    cat <<'EOF'

Otter greeter installed. To make it your display manager:

  1. Disable your current one (for GNOME: sudo systemctl disable --now gdm)
  2. Enable the greeter:      sudo systemctl enable --now otter-greeter.service

PAM configuration is in /etc/pam.d/otter-greeter*; fingerprint support needs
fprintd. The greeter runs the zoolander session for the logged-in user.
EOF
}

# --- update: compare installed vs train, rebuild, reinstall -------------------------
# Policy: follow the curated train. zenith's pins.json (fetched fresh on every
# check) is the source of truth for the otter components and zoolander-settings.
# The zoolander/zooland repos are not curated by zenith, so their own newest
# release tag is the reference for those. The check itself changes nothing — it
# just compares what is recorded as installed against the train and prints a
# report. The apply step re-runs the build scripts (which re-fetch and re-clone
# whatever moved) and reinstalls everything recorded.

GITEA_API=${OTTER_GITEA_API:-https://git.pika-os.com/api/v1}
ZENITH_PATH=otter-shell/otter-zenith

# Results of the last successful update_check.
UPDATE_ROWS=()          # "name<TAB>installed<TAB>target<TAB>verdict"
UPDATE_TRAIN=""
UPDATE_ZOO_LATEST=""
UPDATE_OTR_LATEST=""
UPDATE_OTR_BUILT=""
UPDATE_BEHIND=0
UPDATE_UNKNOWN=0
UPDATE_WARNINGS=()

update_need_tools() {
    command -v curl >/dev/null 2>&1 \
        || { echo "error: the update check needs curl" >&2; return 1; }
    command -v python3 >/dev/null 2>&1 \
        || { echo "error: the update check needs python3" >&2; return 1; }
}

# update_fetch_pins <outfile> — zenith's pins.json, validated, or nothing.
update_fetch_pins() {
    local out=$1
    if ! curl -sfL --max-time 30 "$GITEA_API/repos/$ZENITH_PATH/raw/pins.json" -o "$out" \
       || ! python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$out" 2>/dev/null; then
        # The contents endpoint is the fallback (it base64-encodes the file).
        curl -sfL --max-time 30 "$GITEA_API/repos/$ZENITH_PATH/contents/pins.json" 2>/dev/null \
            | python3 -c 'import base64,json,sys
try:
    sys.stdout.write(base64.b64decode(json.load(sys.stdin)["content"]).decode())
except Exception:
    sys.exit(1)' > "$out" 2>/dev/null
    fi
    python3 - "$out" <<'PYEOF' 2>/dev/null
import json, sys
d = json.load(open(sys.argv[1]))
pkgs = d.get("packages")
assert isinstance(pkgs, dict) and pkgs, "pins.json has no packages"
PYEOF
}

# update_latest_tag <gitea-path> — the newest version tag (v stripped), else nothing.
update_latest_tag() {
    local path=$1 page=1 body names n_tags
    names=$(mktemp) || return 1
    while [ "$page" -le 5 ]; do
        body=$(mktemp) || { rm -f "$names"; return 1; }
        curl -sfL --max-time 30 \
            "$GITEA_API/repos/$path/tags?per_page=100&page=$page" -o "$body" || break
        python3 - "$body" >> "$names" <<'PYEOF' 2>/dev/null || true
import json, sys
try:
    for t in json.load(open(sys.argv[1])):
        n = str(t.get("name", ""))
        if n[:1] == "v" and n[1:2].isdigit():
            print(n[1:])
except Exception:
    pass
PYEOF
        # Fewer than a full page means every tag has been seen.
        n_tags=$(python3 -c 'import json,sys
try:
    print(len(json.load(open(sys.argv[1]))))
except Exception:
    print(0)' "$body" 2>/dev/null) || n_tags=0
        rm -f "$body"
        [ "$n_tags" -lt 100 ] && break
        page=$(( page + 1 ))
    done
    rm -f "$body" 2>/dev/null || true
    sort -V "$names" | tail -1
    rm -f "$names"
}

# update_pin <pins-file> <repo> — the pinned version, or nothing.
update_pin() {
    python3 -c 'import json,sys
try:
    print(json.load(open(sys.argv[1]))["packages"].get(sys.argv[2], ""))
except Exception:
    pass' "$1" "$2"
}

# ver_lt <A> <B> — true (0) when A < B, compared as versions.
ver_lt() {
    [ "$1" = "$2" ] && return 1
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -1)" = "$1" ]
}

# update_installed_names — one recorded name per line.
update_installed_names() {
    [ -s "$STATE_DB" ] && awk -F= '{print $1}' "$STATE_DB" | sort -u
    return 0
}

# update_installed_ver <name> — recorded version, else "unknown".
update_installed_ver() {
    local v=""
    if [ -s "$STATE_DB" ]; then
        v=$(awk -F= -v n="$1" '$1 == n {print $2; exit}' "$STATE_DB")
    fi
    printf '%s' "${v:-unknown}"
}

update_check() {
    local dir pins names n inst target verdict d
    UPDATE_ROWS=(); UPDATE_BEHIND=0; UPDATE_UNKNOWN=0; UPDATE_WARNINGS=()
    dir=$(mktemp -d) || return 1
    pins=$dir/pins.json
    if ! update_fetch_pins "$pins"; then
        echo "error: could not fetch the current train (zenith pins.json) — check the network" >&2
        rm -rf "$dir"
        return 1
    fi
    UPDATE_TRAIN=$(python3 -c 'import json,sys
try:
    print(json.load(open(sys.argv[1])).get("train", ""))
except Exception:
    pass' "$pins")
    UPDATE_ZOO_LATEST=$(update_latest_tag otter-shell/zoolander)
    UPDATE_OTR_LATEST=$(update_latest_tag general-packages/otr)
    [ -n "$UPDATE_ZOO_LATEST" ] \
        || UPDATE_WARNINGS+=("could not determine the latest zoolander release")
    [ -n "$UPDATE_OTR_LATEST" ] \
        || UPDATE_WARNINGS+=("could not determine the latest otr release")
    # otr version from the most recent build, for the toolchain note.
    for d in "${SEARCH_DIRS[@]}"; do
        [ -f "$d/versions" ] || continue
        UPDATE_OTR_BUILT=$(awk -F= '$1 == "otr" {print $2; exit}' "$d/versions")
        [ -n "$UPDATE_OTR_BUILT" ] && break
    done
    names=$(update_installed_names)
    [ -n "$names" ] || { rm -rf "$dir"; return 0; }
    while IFS= read -r n; do
        [ -n "$n" ] || continue
        inst=$(update_installed_ver "$n")
        case "$n" in
            zoolander|zooland) target=${UPDATE_ZOO_LATEST:-} ;;
            otter-shell-fonts) target=zenith ;;
            *)                 target=$(update_pin "$pins" "$n") ;;
        esac
        if [ -z "$target" ]; then
            verdict=unpinned
        elif [ "$inst" = "unknown" ]; then
            verdict=unknown
            UPDATE_UNKNOWN=$(( UPDATE_UNKNOWN + 1 ))
        elif [ "$inst" = "$target" ]; then
            verdict=up-to-date
        elif ver_lt "$inst" "$target"; then
            verdict=behind
            UPDATE_BEHIND=$(( UPDATE_BEHIND + 1 ))
        else
            verdict=ahead
        fi
        UPDATE_ROWS+=("$(printf '%s\t%s\t%s\t%s' "$n" "$inst" "${target:--}" "$verdict")")
    done <<< "$names"
    rm -rf "$dir"
    return 0
}

update_report() {
    local row name inst target verdict color w
    echo
    printf '  %sUpdate check%s\n' "$BOLD" "$RST"
    printf '  current train:      %s\n' "${UPDATE_TRAIN:-unknown}"
    printf '  zoolander latest:   %s\n' "${UPDATE_ZOO_LATEST:-unknown}"
    printf '  otr toolchain:      built %s, upstream latest %s\n' \
        "${UPDATE_OTR_BUILT:-unknown}" "${UPDATE_OTR_LATEST:-unknown}"
    for w in "${UPDATE_WARNINGS[@]+"${UPDATE_WARNINGS[@]}"}"; do
        printf '  %swarning:%s %s\n' "$YELLOW" "$RST" "$w"
    done
    if [ ${#UPDATE_ROWS[@]} -eq 0 ]; then
        echo
        echo "  No installed components are recorded yet — this system was set up"
        echo "  before version tracking started. Install through the menu from now"
        echo "  on and everything will be recorded and comparable."
        return 0
    fi
    echo
    printf '  %-26s %-11s %-11s %s\n' "COMPONENT" "INSTALLED" "TRAIN" "STATE"
    printf '  %-26s %-11s %-11s %s\n' \
        "------------------------" "-----------" "-----------" "-----"
    for row in "${UPDATE_ROWS[@]}"; do
        IFS=$'\t' read -r name inst target verdict <<< "$row"
        case "$verdict" in
            behind)     color=$YELLOW ;;
            unknown)    color=$CYAN ;;
            up-to-date) color=$GREEN ;;
            *)          color=$DIM ;;
        esac
        printf '  %-26s %-11s %-11s %s%s%s\n' \
            "$name" "$inst" "$target" "$color" "$verdict" "$RST"
    done
    echo
    printf '  %s behind the train, %s not version-recorded\n' \
        "$UPDATE_BEHIND" "$UPDATE_UNKNOWN"
    printf '  %s(not version-recorded = installed before tracking; a train\n' "$DIM"
    printf '   update will sync them too)%s\n' "$RST"
    return 0
}

# run_build_logged <script> [ENV=val...] — run a build script under sudo,
# full output into $INSTALL_LOG, the script's exit code as the return code.
run_build_logged() {
    local s=$1; shift
    echo "running $s $* (this takes a while) ..."
    echo "$(date -Is) build start $s $*" | $SUDO tee -a "$INSTALL_LOG" >/dev/null
    local rc
    if [ "$#" -gt 0 ]; then
        $SUDO env "$@" bash "$s" 2>&1 | $SUDO tee -a "$INSTALL_LOG"
    else
        $SUDO bash "$s" 2>&1 | $SUDO tee -a "$INSTALL_LOG"
    fi
    rc=${PIPESTATUS[0]}
    echo "$(date -Is) build end $s rc=$rc" | $SUDO tee -a "$INSTALL_LOG" >/dev/null
    return "$rc"
}

update_apply() {
    # Rebuild with the current train, then reinstall everything recorded.
    local names n d x y dup
    names=$(update_installed_names)
    if [ -z "$names" ]; then
        echo "error: nothing is recorded as installed — use the menu first" >&2
        return 1
    fi
    # Rebuild only the sides that actually have something to update —
    # incremental: an up-to-date component never triggers a build.
    local need_otter=0 need_zoo=0
    local row rn verdict
    for row in "${UPDATE_ROWS[@]}"; do
        IFS=$'\t' read -r rn _ _ verdict <<< "$row"
        case "$verdict" in
            behind|unknown)
                case "$rn" in
                    zoolander|zooland|zoolander-settings) need_zoo=1 ;;
                    *)                                    need_otter=1 ;;
                esac ;;
        esac
    done

    # Fetch the train once more so the build inputs match what was reported.
    local pins dir
    dir=$(mktemp -d) || return 1
    pins=$dir/pins.json
    if ! update_fetch_pins "$pins"; then
        echo "error: could not fetch the current train — aborting before any build" >&2
        rm -rf "$dir"
        return 1
    fi

    if [ "$need_otter" = 1 ]; then
        echo
        echo "Rebuilding the otter components (otr is reused unless its version changed) ..."
        if ! run_build_logged "$HERE/otter-shell-build/build.sh"; then
            rm -rf "$dir"
            echo "error: the otter build failed — nothing was reinstalled (see $INSTALL_LOG)" >&2
            return 1
        fi
    fi
    if [ "$need_zoo" = 1 ]; then
        # zenith does not curate zoolander/zooland: their own latest release
        # tag is the reference. zoolander-settings and its dependency closure
        # follow the zenith pins.
        local -a zoo_env=()
        local zs deps="" r ver
        [ -n "$UPDATE_ZOO_LATEST" ] && zoo_env+=(ZOO_VERSION="$UPDATE_ZOO_LATEST")
        zs=$(update_pin "$pins" zoolander-settings)
        [ -n "$zs" ] && zoo_env+=(ZS_VERSION="$zs")
        for r in otter-geo otter-utils otter-conf otter-theme otter-render \
                 otter-wayland otter-ui otter-desktop; do
            ver=$(update_pin "$pins" "$r")
            [ -n "$ver" ] && deps+="$r=$ver "
        done
        [ -n "$deps" ] && zoo_env+=(SETTINGS_DEPS="${deps% }")
        echo
        echo "Rebuilding zoolander (${UPDATE_ZOO_LATEST:-script default}) ..."
        if ! run_build_logged "$HERE/zoolander-build/build.sh" \
                ${zoo_env[@]+"${zoo_env[@]}"}; then
            rm -rf "$dir"
            echo "error: the zoolander build failed — nothing was reinstalled (see $INSTALL_LOG)" >&2
            return 1
        fi
    fi
    rm -rf "$dir"

    # Fresh tarballs land in the build output dirs — put those first so
    # resolve() prefers them over older copies elsewhere.
    local -a fresh=() merged=()
    for d in /work/components \
             "$HERE/otter-shell-build/output/components" \
             "$HERE/zoolander-build/output/components"; do
        [ -d "$d" ] && fresh+=("$d")
    done
    for x in "${fresh[@]}" "${SEARCH_DIRS[@]}"; do
        dup=0
        for y in "${merged[@]+"${merged[@]}"}"; do
            [ "$y" = "$x" ] && dup=1 && break
        done
        [ "$dup" = 0 ] && merged+=("$x")
    done
    SEARCH_DIRS=("${merged[@]}")

    echo
    echo "Reinstalling what was updated ..."
    INSTALLED=(); MISSING=(); FAILED=()
    local -a upd_arr=()
    for row in "${UPDATE_ROWS[@]}"; do
        IFS=$'\t' read -r rn _ _ verdict <<< "$row"
        case "$verdict" in
            behind|unknown) upd_arr+=("$rn") ;;
        esac
    done
    for n in "${upd_arr[@]}"; do
        install_one "$n"
    done
    if printf '%s\n' "${INSTALLED[@]}" | grep -qx otter-lock; then
        lock_pam_setup
    fi
    echo "$(date -Is) update: reinstalled ${#INSTALLED[@]}, failed ${#FAILED[@]}" \
        | $SUDO tee -a "$INSTALL_LOG" >/dev/null
    echo
    printf '  %supdated %s component(s)%s\n' \
        "$GREEN$BOLD" "${#INSTALLED[@]}" "$RST"
    if [ ${#FAILED[@]} -gt 0 ]; then
        printf '  %sfailed:%s %s  (see the error above)\n' \
            "$RED$BOLD" "$RST" "${FAILED[*]}" >&2
        return 1
    fi
    return 0
}

# --- menu ------------------------------------------------------------------------
update_flow() { # menu 5: check, report, confirm, apply
    update_need_tools || return 1
    echo
    echo "Checking what is new ..."
    if ! update_check; then
        echo "update check failed — nothing was changed" >&2
        return 1
    fi
    update_report
    [ ${#UPDATE_ROWS[@]} -eq 0 ] && return 0
    if [ "$UPDATE_BEHIND" -eq 0 ] && [ "$UPDATE_UNKNOWN" -eq 0 ]; then
        echo
        echo "  Everything recorded is up to date — nothing to do."
        return 0
    fi
    echo
    if confirm "Rebuild with the current train and reinstall these components?"; then
        update_apply
    else
        echo "  skipped — nothing was changed."
    fi
    return 0
}

main() {
    local bar
    bar=$(printf '%.0s─' $(seq 1 35))
    printf '  %s%s%s\n' "$CYAN$BOLD" "╭$bar╮" "$RST"
    printf '  %s%s%s\n' "$CYAN$BOLD" \
        "$(printf '│%*s%s%*s│' 1 '' 'otter-shell installer · 2026-12-17h' 1 '')" "$RST"
    printf '  %s%s%s\n' "$CYAN$BOLD" "╰$bar╯" "$RST"
    printf '  %s%s%s\n' "$DIM" "build 2026-12-17h — update option: check, rebuild, reinstall" "$RST"
    for d in "${SEARCH_DIRS[@]}"; do
        [ -d "$d" ] && printf '  %s%s%s\n' "$DIM" "$d" "$RST"
    done
    echo
    cat <<EOF
  ${YELLOW}Note:${RST} on the first build the ${BOLD}otr${RST} toolchain is
  ${YELLOW}downloaded and built first${RST} — it takes a while. That happens
  automatically before any other build step, and later
  builds reuse it instead of doing it again.

EOF
    while :; do
        # choices: number, label, blurb — labels are padded to one column so
        # every blurb starts at the same place whatever the label length
        printf '\n  %sWhat do you want to install?%s\n\n' "$BOLD" "$RST"
        local -a c_labels=("Choose otter-shell components" "Zoolander" "Full desktop" "Otter greeter" "Update installed components")
        local -a c_blurbs=("select the parts that you want for otter-shell with space, confirm with enter"
                           "desktop shell + zoolander-settings"
                           "everything except the display manager"
                           "display manager — optional add-on"
                           "check what is new, rebuild and reinstall what you have")
        local ci
        for ci in 0 1 2 3 4; do
            local pad
            pad=$(printf '%*s' "$(( 31 - ${#c_labels[ci]} ))" '')
            printf '   %s%s%s) %s%s%s  %s\n' \
                "$GREEN$BOLD" "$(( ci + 1 ))" "$RST" \
                "$BOLD${c_labels[ci]}$RST" "$pad" "" "${c_blurbs[ci]}"
        done
        printf '\n   %sl) show what is available      q) quit%s\n\n' "$DIM" "$RST"
        read -r -p "  ${BOLD}>${RST} " choice || break
        case "$choice" in
            1)
                echo
                local picked=() part i=0 rc=0
                # zoolander/zoolander-settings and otter-greeter are choices 2
                # and 4 — they stay out of this list on purpose
                local parts=("${CORE[@]}" "${SETTINGS[@]}" "${APPS_REST[@]}"
                              "${EXTRAS[@]}")
                local total=${#parts[@]}
                select_items "${parts[@]}" || rc=$?
                if [ "$rc" -eq 0 ]; then
                    picked=("${SELECTED[@]}")
                elif [ "$rc" -eq 2 ]; then
                    # not a terminal (piped input) — ask per part instead
                    echo "Choose otter-shell components — answer per part:"
                    for part in "${parts[@]}"; do
                        i=$((i + 1))
                        if ask_part "$part" "$i/$total"; then picked+=("$part"); fi
                    done
                else
                    echo "cancelled — nothing selected."
                fi
                if [ ${#picked[@]} -gt 0 ]; then
                    ensure_built "${picked[@]}" && install_set "${picked[@]}" || true
                else
                    echo "nothing selected."
                fi
                ;;
            2)
                ensure_built "${ZOOLANDER[@]}" && install_set "${ZOOLANDER[@]}" || true
                ;;
            3)
                ensure_built "${ZOOLANDER[@]}" "${CORE[@]}" "${SETTINGS[@]}" \
                             "${EXTRAS[@]}" "${APPS_REST[@]}" \
                    && install_set "${ZOOLANDER[@]}" "${CORE[@]}" "${SETTINGS[@]}" \
                                   "${EXTRAS[@]}" "${APPS_REST[@]}" || true
                ;;
            4)
                if confirm "Install the otter greeter (display manager)?"; then
                    if ensure_built "${GREETER[@]}" && install_set "${GREETER[@]}"; then
                        if printf '%s\n' "${INSTALLED[@]}" | grep -qx otter-greeter; then
                            greeter_setup
                            greeter_notes
                        fi
                    fi
                fi
                ;;
            5)
                update_flow
                ;;
            l|L)
                list_components
                ;;
            q|Q)
                break
                ;;
            *)
                echo "  unknown choice — pick 1-5, l or q"
                ;;
        esac
        INSTALLED=()
    done
    echo
    echo "done."
}

# When this file is sourced (for tests or reuse), only the functions above are
# defined — the menu and CLI dispatch below run only when executed directly.
if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
    if [ "${1:-}" = "--update-check" ]; then
        update_need_tools || exit 2
        update_check || exit 2
        update_report
        if [ "$UPDATE_BEHIND" -gt 0 ] || [ "$UPDATE_UNKNOWN" -gt 0 ]; then
            exit 1
        fi
        exit 0
    fi
    main "$@"
fi