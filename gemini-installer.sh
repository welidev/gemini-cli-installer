#!/bin/sh
set -e

REPO="google-gemini/gemini-cli"
API_URL="https://api.github.com/repos/$REPO/releases/latest"
WRAPPER_REPO="${WRAPPER_REPO:-welidev/gemini-cli-installer}"
WRAPPER_RAW_URL="${WRAPPER_RAW_URL:-https://raw.githubusercontent.com/$WRAPPER_REPO/main/gemini-installer.sh}"
INSTALL_DIR="${INSTALL_DIR:-/usr/local/bin}"
MIN_NODE_MAJOR=20

# ── Resolve script location ──────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
GEMINI_REAL="$SCRIPT_DIR/gemini-real.js"

# ── Color helpers (disabled when not a TTY) ────────────────────────────────
if [ -t 1 ]; then
  RED='\033[0;31m'; YELLOW='\033[1;33m'; GREEN='\033[0;32m'; BOLD='\033[1m'; NC='\033[0m'
else
  RED=''; YELLOW=''; GREEN=''; BOLD=''; NC=''
fi

info()  { printf "${BOLD}[info]${NC}  %s\n" "$*"; }
ok()    { printf "${GREEN}[ ok ]${NC}  %s\n" "$*"; }
warn()  { printf "${YELLOW}[warn]${NC}  %s\n" "$*" >&2; }
die()   { printf "${RED}[error]${NC} %s\n" "$*" >&2; exit 1; }

usage() {
  printf "Usage: %s [install|uninstall] [options]\n" "$(basename "$0")"
  printf "\n"
  printf "Commands:\n"
  printf "  install          Install or update the Gemini CLI (default)\n"
  printf "  update|upgrade   Aliases for 'install' (wrapper mode only)\n"
  printf "  uninstall        Remove the installed Gemini CLI and wrapper\n"
  printf "  update-wrapper   Replace the wrapper script with the latest from GitHub\n"
  printf "\n"
  printf "Options:\n"
  printf "  --force, -f   Re-install even if already up to date\n"
  printf "  --yes,   -y   Skip confirmation prompts\n"
  printf "  --help,  -h   Show this help\n"
  printf "\n"
  printf "Environment:\n"
  printf "  INSTALL_DIR               Installation directory (default: /usr/local/bin)\n"
  printf "  GEMINI_RUNTIME            JS runtime: bun|node (default: auto-detect, prefers bun)\n"
  printf "  GEMINI_UPDATE_MODE        Update mode: auto|prompt|never (default: prompt)\n"
  printf "  GEMINI_UPDATE_INTERVAL    Check interval: always|<duration> (default: 24h)\n"
  printf "                            Units: s, m, h, d, w, mo (months), y (years)\n"
  printf "  WRAPPER_REPO              GitHub repo for wrapper updates (default: welidev/gemini-cli-installer)\n"
}

# ── Confirmation prompt ────────────────────────────────────────────────────
confirm() {
  local question="$1"
  if [ "${YES:-0}" -eq 1 ]; then
    return 0
  fi
  if [ ! -t 0 ]; then
    info "Non-interactive mode — proceeding automatically."
    return 0
  fi
  printf "${BOLD}  %s${NC} [y/N] " "$question" >&2
  read -r _reply
  case "$_reply" in
    [Yy]|[Yy][Ee][Ss]) return 0 ;;
    *) info "Aborted."; return 1 ;;
  esac
}

# ── Package manager hint ───────────────────────────────────────────────────
pkg_hint() {
  local pkg="$1"
  if   command -v apt-get  >/dev/null 2>&1; then echo "sudo apt-get install -y $pkg"
  elif command -v dnf      >/dev/null 2>&1; then echo "sudo dnf install -y $pkg"
  elif command -v yum      >/dev/null 2>&1; then echo "sudo yum install -y $pkg"
  elif command -v pacman   >/dev/null 2>&1; then echo "sudo pacman -S --noconfirm $pkg"
  elif command -v zypper   >/dev/null 2>&1; then echo "sudo zypper install -y $pkg"
  elif command -v apk      >/dev/null 2>&1; then echo "sudo apk add $pkg"
  elif command -v brew     >/dev/null 2>&1; then echo "brew install $pkg"
  else echo "install '$pkg' using your system package manager"
  fi
}

# ── Dependency check ──────────────────────────────────────────────────────
need() {
  local cmd="$1"
  command -v "$cmd" >/dev/null 2>&1 && return 0
  die "'$cmd' is required but not installed. Try: $(pkg_hint "$cmd")"
}

# ── Runtime detection ─────────────────────────────────────────────────────
# Sets RUNTIME to the best available JS runtime (bun preferred, node fallback).
# Dies with install instructions if neither is found.
detect_runtime() {
  if [ -n "${GEMINI_RUNTIME:-}" ]; then
    command -v "$GEMINI_RUNTIME" >/dev/null 2>&1 \
      || die "GEMINI_RUNTIME is set to '$GEMINI_RUNTIME' but it is not installed."
    RUNTIME="$GEMINI_RUNTIME"
    return 0
  fi

  if command -v bun >/dev/null 2>&1; then
    RUNTIME="bun"
    return 0
  fi

  if command -v node >/dev/null 2>&1; then
    local node_ver
    node_ver=$(node --version 2>/dev/null | sed 's/^v//')
    local node_major
    node_major=$(printf '%s' "$node_ver" | cut -d. -f1)
    if [ -n "$node_major" ] && [ "$node_major" -ge "$MIN_NODE_MAJOR" ] 2>/dev/null; then
      RUNTIME="node"
      return 0
    else
      warn "Node.js $node_ver found but >= $MIN_NODE_MAJOR.0.0 is required."
    fi
  fi

  printf "${RED}[error]${NC} A JavaScript runtime is required but none was found.\n" >&2
  printf "        Install one of the following:\n" >&2
  printf "          ${BOLD}bun${NC}  (recommended, ~2x faster): curl -fsSL https://bun.sh/install | bash\n" >&2
  printf "          ${BOLD}node${NC} (>=%s):                    %s\n" "$MIN_NODE_MAJOR" "$(pkg_hint nodejs)" >&2
  exit 1
}

# ── HTTP fetch wrapper (curl preferred, wget fallback) ─────────────────────
http_get() {
  local url="$1" out="${2:-}"
  if command -v curl >/dev/null 2>&1; then
    if [ -n "$out" ]; then
      curl -fSL --progress-bar "$url" -o "$out"
    else
      curl -fsSL "$url"
    fi
  else
    if [ -n "$out" ]; then
      wget -q --show-progress -O "$out" "$url"
    else
      wget -qO- "$url"
    fi
  fi
}

http_get_quiet() {
  local url="$1"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --connect-timeout 3 --max-time 5 "$url" 2>/dev/null
  elif command -v wget >/dev/null 2>&1; then
    wget -qO- --timeout=5 "$url" 2>/dev/null
  else
    return 1
  fi
}

# ── Binary probe ──────────────────────────────────────────────────────────
# Finds an existing gemini-real.js in well-known locations.
find_existing_real() {
  local bin=""
  for candidate in "$INSTALL_DIR/gemini-real.js" "$HOME/.local/bin/gemini-real.js"; do
    [ -f "$candidate" ] && { bin="$candidate"; break; }
  done
  printf '%s' "$bin"
}

# ── Config path resolution ────────────────────────────────────────────────
# Sets CONFIG_DIR (system or user, depending on install location) and
# USER_CONFIG_DIR (always per-user).
resolve_config_dirs() {
  USER_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/gemini-wrapper"
  case "$SCRIPT_DIR" in
    "$HOME"*) CONFIG_DIR="$USER_CONFIG_DIR" ;;
    *)        CONFIG_DIR="/etc/gemini-wrapper" ;;
  esac
}

# ── Parse human-readable interval to seconds ──────────────────────────────
# Accepts "always", "0", or "<number><unit>" where unit is one of:
#   s/sec/seconds, m/min/minutes, h/hr/hours, d/day/days, w/wk/weeks,
#   mo/month/months (~30d), y/yr/years (~365d)
# Compact ("24h") and spaced ("24 hours") forms both work.
parse_interval() {
  local input="$1"
  case "$input" in
    always|0) printf '0'; return ;;
  esac

  local num unit
  num=$(printf '%s' "$input" | sed 's/[^0-9]//g')
  unit=$(printf '%s' "$input" | sed 's/[0-9 ]//g' | tr '[:upper:]' '[:lower:]')

  [ -n "$num" ] || { printf '86400'; return; }

  case "$unit" in
    s|sec|secs|second|seconds)   printf '%s' "$((num))" ;;
    m|min|mins|minute|minutes)   printf '%s' "$((num * 60))" ;;
    h|hr|hrs|hour|hours)         printf '%s' "$((num * 3600))" ;;
    d|day|days)                  printf '%s' "$((num * 86400))" ;;
    w|wk|wks|week|weeks)         printf '%s' "$((num * 604800))" ;;
    mo|month|months)             printf '%s' "$((num * 2592000))" ;;
    y|yr|yrs|year|years)         printf '%s' "$((num * 31536000))" ;;
    *)                           printf '86400' ;;
  esac
}

# ── Load wrapper config ───────────────────────────────────────────────────
# Reads config files and applies environment variable overrides.
# Sets UPDATE_MODE and UPDATE_INTERVAL.
load_config() {
  UPDATE_MODE="prompt"
  UPDATE_INTERVAL="24h"

  resolve_config_dirs

  if [ "$CONFIG_DIR" != "$USER_CONFIG_DIR" ] && [ -f "$CONFIG_DIR/config" ]; then
    . "$CONFIG_DIR/config" || true
  fi

  if [ -f "$USER_CONFIG_DIR/config" ]; then
    . "$USER_CONFIG_DIR/config" || true
  fi

  UPDATE_MODE="${GEMINI_UPDATE_MODE:-$UPDATE_MODE}"
  UPDATE_INTERVAL="${GEMINI_UPDATE_INTERVAL:-$UPDATE_INTERVAL}"
}

# ── Create default config file ────────────────────────────────────────────
create_default_config() {
  resolve_config_dirs
  local cfg_file="$CONFIG_DIR/config"

  [ -f "$cfg_file" ] && return 0

  if [ ! -d "$CONFIG_DIR" ]; then
    if [ -w "$(dirname "$CONFIG_DIR")" ] || [ "$CONFIG_DIR" = "$USER_CONFIG_DIR" ]; then
      mkdir -p "$CONFIG_DIR"
    elif command -v sudo >/dev/null 2>&1; then
      sudo mkdir -p "$CONFIG_DIR" 2>/dev/null || { warn "Cannot create config directory: $CONFIG_DIR"; return 0; }
    else
      warn "Cannot create config directory: $CONFIG_DIR"
      return 0
    fi
  fi

  local config_content
  config_content=$(cat <<'CFGEOF'
# Gemini wrapper configuration
#
# RUNTIME: bun | node  (default: auto-detect, prefers bun)
#   The JavaScript runtime used to execute gemini-real.js.
#   Can also be set via the GEMINI_RUNTIME environment variable.
# RUNTIME=bun
#
# UPDATE_MODE: auto | prompt | never  (default: prompt)
#   auto   - upgrade automatically without asking
#   prompt - ask before upgrading (TTY only)
#   never  - never check for updates
# UPDATE_MODE=prompt
#
# UPDATE_INTERVAL: always | <N><unit>  (default: 24h)
#   Units: s, m, h, d, w, mo (months), y (years)
#   Examples: 24h, 30m, 7d, 1w, 3mo, 1y, "24 hours", "1 month"
# UPDATE_INTERVAL=24h
CFGEOF
)

  if [ -w "$CONFIG_DIR" ]; then
    printf '%s\n' "$config_content" > "$cfg_file"
  elif command -v sudo >/dev/null 2>&1; then
    printf '%s\n' "$config_content" | sudo tee "$cfg_file" >/dev/null 2>&1 || true
  fi
}

# ── Get version from gemini-real.js ───────────────────────────────────────
get_gemini_version() {
  local js_file="$1" rt="${2:-$RUNTIME}"
  "$rt" "$js_file" --version 2>/dev/null | awk '{print $NF}'
}

# ── Upgrade gemini-real.js in place ───────────────────────────────────────
do_upgrade() {
  local tag="$1" latest_ver="$2" current_ver="$3"

  local url="https://github.com/$REPO/releases/download/$tag/gemini.js"
  local tmpfile
  tmpfile=$(mktemp) || return 1

  info "Downloading gemini-cli $latest_ver …"
  if ! http_get "$url" "$tmpfile"; then
    rm -f "$tmpfile"
    warn "Download failed."
    return 1
  fi

  if [ ! -s "$tmpfile" ]; then
    rm -f "$tmpfile"
    warn "Downloaded file is empty."
    return 1
  fi

  local target_dir
  target_dir=$(dirname "$GEMINI_REAL")
  if [ -w "$target_dir" ]; then
    mv "$tmpfile" "$GEMINI_REAL"
  elif command -v sudo >/dev/null 2>&1; then
    if [ -t 0 ]; then
      info "Writing to $target_dir requires elevated privileges…"
      sudo mv "$tmpfile" "$GEMINI_REAL" || { rm -f "$tmpfile"; return 1; }
    elif sudo -n mv "$tmpfile" "$GEMINI_REAL" 2>/dev/null; then
      :
    else
      rm -f "$tmpfile"; return 1
    fi
  else
    rm -f "$tmpfile"; return 1
  fi

  ok "Updated gemini-cli $current_ver → $latest_ver"
}

# ── Self-update the wrapper script ────────────────────────────────────────
do_update_wrapper() {
  info "Fetching latest wrapper from github.com/$WRAPPER_REPO …"

  local tmpfile
  tmpfile=$(mktemp) || die "Failed to create temp file."

  if ! http_get "$WRAPPER_RAW_URL" "$tmpfile"; then
    rm -f "$tmpfile"
    die "Download failed. Check your internet connection."
  fi

  if [ ! -s "$tmpfile" ] || ! head -1 "$tmpfile" | grep -q '^#!/bin/sh'; then
    rm -f "$tmpfile"
    die "Downloaded file does not appear to be a valid wrapper script."
  fi

  chmod +x "$tmpfile"

  local target="$SCRIPT_DIR/gemini"
  local target_dir="$SCRIPT_DIR"
  if [ -w "$target_dir" ]; then
    mv "$tmpfile" "$target"
  elif command -v sudo >/dev/null 2>&1; then
    if [ -t 0 ]; then
      info "Writing to $target_dir requires elevated privileges…"
      sudo mv "$tmpfile" "$target" || { rm -f "$tmpfile"; die "Failed to update wrapper."; }
    elif sudo -n mv "$tmpfile" "$target" 2>/dev/null; then
      :
    else
      rm -f "$tmpfile"
      die "Cannot write to $target_dir (directory not writable and passwordless sudo unavailable)."
    fi
  else
    rm -f "$tmpfile"
    die "Cannot write to $target_dir (directory not writable and sudo not available)."
  fi

  ok "Wrapper updated from $WRAPPER_REPO."
}

# ── Check for updates (cached) and act based on UPDATE_MODE ───────────────
check_and_update() {
  [ "$UPDATE_MODE" != "never" ] || return 0

  local interval_secs
  interval_secs=$(parse_interval "$UPDATE_INTERVAL")

  local cache_file="$USER_CONFIG_DIR/last_check"
  if [ "$interval_secs" -gt 0 ] && [ -f "$cache_file" ]; then
    local last_check now elapsed
    last_check=$(cat "$cache_file" 2>/dev/null || printf '0')
    case "$last_check" in *[!0-9]*) last_check=0 ;; esac
    now=$(date +%s)
    elapsed=$((now - last_check))
    [ "$elapsed" -ge "$interval_secs" ] || return 0
  fi

  mkdir -p "$USER_CONFIG_DIR" 2>/dev/null || true
  date +%s > "$cache_file" 2>/dev/null || true

  command -v jq >/dev/null 2>&1 || return 0

  local release_json tag latest_ver current_ver
  release_json=$(http_get_quiet "$API_URL") || return 0
  tag=$(printf '%s' "$release_json" | jq -r '.tag_name // empty' 2>/dev/null) || return 0
  [ -n "$tag" ] || return 0

  latest_ver="${tag#v}"

  current_ver=$(get_gemini_version "$GEMINI_REAL") || return 0
  [ -n "$current_ver" ] || return 0
  [ "$current_ver" != "$latest_ver" ] || return 0

  if [ "$UPDATE_MODE" = "auto" ]; then
    do_upgrade "$tag" "$latest_ver" "$current_ver"
  elif [ -t 1 ] && [ -t 0 ]; then
    printf "${BOLD}[gemini-wrapper]${NC} Update available: %s → %s\n" "$current_ver" "$latest_ver" >&2
    printf "${BOLD}  Upgrade?${NC} [y/N] " >&2
    read -r _reply
    case "$_reply" in
      [Yy]|[Yy][Ee][Ss]) do_upgrade "$tag" "$latest_ver" "$current_ver" ;;
    esac
  fi
}

# ── Uninstall ──────────────────────────────────────────────────────────────
do_uninstall() {
  YES=0
  for arg in "$@"; do
    case "$arg" in
      --yes|-y)  YES=1 ;;
      --help|-h) usage; exit 0 ;;
    esac
  done

  local wrapper_bin="$SCRIPT_DIR/gemini"
  local real_bin="$GEMINI_REAL"

  if [ ! -f "$real_bin" ]; then
    real_bin=$(find_existing_real)
    if [ -n "$real_bin" ]; then
      wrapper_bin="$(dirname "$real_bin")/gemini"
    fi
  fi

  local found=0
  [ -f "$wrapper_bin" ] && found=1
  [ -f "$real_bin" ]    && found=1

  if [ "$found" -eq 0 ]; then
    warn "gemini does not appear to be installed."
    exit 0
  fi

  info "Found files to remove:"
  [ -f "$wrapper_bin" ] && info "  $wrapper_bin"
  [ -f "$real_bin" ]    && info "  $real_bin"

  local installed_dir
  installed_dir=$(dirname "${real_bin:-$wrapper_bin}")
  local saved_dir="$SCRIPT_DIR"
  SCRIPT_DIR="$installed_dir"
  resolve_config_dirs
  SCRIPT_DIR="$saved_dir"

  local has_config=0
  if [ -d "$CONFIG_DIR" ] || [ -d "$USER_CONFIG_DIR" ]; then
    has_config=1
    [ -d "$CONFIG_DIR" ] && info "  $CONFIG_DIR/"
    [ -d "$USER_CONFIG_DIR" ] && [ "$USER_CONFIG_DIR" != "$CONFIG_DIR" ] && info "  $USER_CONFIG_DIR/"
  fi

  printf "\n"
  confirm "Remove gemini?" || exit 0

  _rm_file() {
    local f="$1"
    [ -f "$f" ] || return 0
    local d
    d=$(dirname "$f")
    if [ -w "$d" ]; then
      rm "$f"
    elif command -v sudo >/dev/null 2>&1; then
      if [ -t 0 ]; then
        info "Removing $f requires elevated privileges…"
        sudo rm "$f"
      elif sudo -n rm "$f" 2>/dev/null; then
        :
      else
        warn "Cannot remove $f (directory not writable and passwordless sudo unavailable)."
        return 1
      fi
    else
      warn "Cannot remove $f (directory not writable and sudo not available)."
      return 1
    fi
  }

  _rm_file "$real_bin" || true
  _rm_file "$wrapper_bin" || true

  if [ "$has_config" -eq 1 ]; then
    printf "\n"
    if confirm "Also remove configuration?"; then
      if [ -d "$CONFIG_DIR" ]; then
        if [ -w "$CONFIG_DIR" ] || [ -w "$(dirname "$CONFIG_DIR")" ]; then
          rm -rf "$CONFIG_DIR"
        elif command -v sudo >/dev/null 2>&1; then
          sudo rm -rf "$CONFIG_DIR" 2>/dev/null || true
        fi
      fi
      if [ -d "$USER_CONFIG_DIR" ] && [ "$USER_CONFIG_DIR" != "$CONFIG_DIR" ]; then
        rm -rf "$USER_CONFIG_DIR" 2>/dev/null || true
      fi
      ok "Configuration removed."
    fi
  fi

  ok "Gemini CLI has been uninstalled."
  exit 0
}

# ── Installer main ────────────────────────────────────────────────────────
installer_main() {
  FORCE=0
  YES=0
  for arg in "$@"; do
    case "$arg" in
      --force|-f) FORCE=1 ;;
      --yes|-y)   YES=1 ;;
      --help|-h)  usage; exit 0 ;;
      *) die "Unknown argument: $arg  (try --help)" ;;
    esac
  done

  if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
    die "'curl' or 'wget' is required. Try: $(pkg_hint curl)"
  fi
  need jq
  detect_runtime

  info "Runtime: $RUNTIME"
  info "Fetching latest release from github.com/$REPO …"
  RELEASE_JSON=$(http_get "$API_URL") \
    || die "Failed to reach GitHub API. Check your internet connection."

  TAG=$(printf '%s' "$RELEASE_JSON" | jq -r '.tag_name // empty')
  [ -n "$TAG" ] || die "Could not parse the latest release tag from GitHub."

  LATEST_VER="${TAG#v}"

  CURRENT_VER=""
  EXISTING_BIN=$(find_existing_real)

  if [ -n "$EXISTING_BIN" ]; then
    CURRENT_VER=$(get_gemini_version "$EXISTING_BIN" || true)
    if [ -n "$CURRENT_VER" ] && [ "$CURRENT_VER" = "$LATEST_VER" ]; then
      if [ "$FORCE" -eq 0 ]; then
        ok "Already up to date: gemini-cli $CURRENT_VER  ($EXISTING_BIN)"
        exit 0
      else
        info "Already at $CURRENT_VER — re-installing because --force was passed."
      fi
    else
      info "Updating gemini-cli ${CURRENT_VER:-<unknown>} → $LATEST_VER"
    fi
  fi

  URL="https://github.com/$REPO/releases/download/$TAG/gemini.js"

  if [ -n "$CURRENT_VER" ] && [ "$CURRENT_VER" != "$LATEST_VER" ]; then
    _action="Update  gemini-cli $CURRENT_VER → $LATEST_VER"
  elif [ "$FORCE" -eq 1 ]; then
    _action="Re-install gemini-cli $LATEST_VER"
  else
    _action="Install gemini-cli $LATEST_VER"
  fi

  printf "\n"
  printf "  ${BOLD}Action  :${NC} %s\n" "$_action"
  printf "  ${BOLD}Runtime :${NC} %s\n" "$RUNTIME"
  printf "  ${BOLD}Target  :${NC} %s  ${YELLOW}(falls back to ~/.local/bin if not writable)${NC}\n" "$INSTALL_DIR"
  printf "  ${BOLD}Source  :${NC} %s\n" "$URL"
  printf "\n"
  unset _action

  confirm "Proceed with installation?" || exit 0

  WORKDIR=$(mktemp -d)
  trap 'rm -rf "$WORKDIR"' EXIT

  DOWNLOAD="$WORKDIR/gemini.js"
  info "Downloading…"
  if ! http_get "$URL" "$DOWNLOAD"; then
    die "Download failed.\nCheck available assets at: https://github.com/$REPO/releases/tag/$TAG"
  fi

  [ -s "$DOWNLOAD" ] || die "Downloaded file is empty."

  try_install() {
    local dir="$1"
    [ -d "$dir" ] || return 1
    if [ -w "$dir" ]; then
      cp "$DOWNLOAD" "$dir/gemini-real.js" && return 0
    fi
    if command -v sudo >/dev/null 2>&1; then
      if [ -t 0 ]; then
        info "Writing to $dir requires elevated privileges…"
        sudo cp "$DOWNLOAD" "$dir/gemini-real.js" && return 0
      elif sudo -n cp "$DOWNLOAD" "$dir/gemini-real.js" 2>/dev/null; then
        return 0
      fi
    fi
    return 1
  }

  install_wrapper() {
    local dir="$1"
    local src tmpwrapper=""
    src=$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")

    # When piped (curl | sh), $0 is "sh" — download the wrapper instead.
    if [ ! -f "$src" ] || ! head -1 "$src" 2>/dev/null | grep -q '^#!/bin/sh'; then
      tmpwrapper=$(mktemp) || return 1
      info "Downloading wrapper script …"
      if ! http_get "$WRAPPER_RAW_URL" "$tmpwrapper"; then
        rm -f "$tmpwrapper"
        warn "Failed to download wrapper from $WRAPPER_RAW_URL"
        return 1
      fi
      src="$tmpwrapper"
    fi

    local ok=0
    if [ -w "$dir" ]; then
      cp "$src" "$dir/gemini" && chmod +x "$dir/gemini" && ok=1
    elif command -v sudo >/dev/null 2>&1; then
      if [ -t 0 ]; then
        sudo cp "$src" "$dir/gemini" && sudo chmod 755 "$dir/gemini" && ok=1
      elif sudo -n cp "$src" "$dir/gemini" 2>/dev/null; then
        sudo -n chmod 755 "$dir/gemini" 2>/dev/null
        ok=1
      fi
    fi

    [ -n "$tmpwrapper" ] && rm -f "$tmpwrapper"
    [ "$ok" -eq 1 ] && return 0
    return 1
  }

  INSTALLED_DIR=""
  if try_install "$INSTALL_DIR"; then
    INSTALLED_DIR="$INSTALL_DIR"
    ok "Installed gemini-real.js → $INSTALLED_DIR/gemini-real.js"
  else
    LOCAL_BIN="$HOME/.local/bin"
    warn "Cannot write to $INSTALL_DIR (not writable or sudo requires a TTY)."
    warn "Falling back to $LOCAL_BIN"
    mkdir -p "$LOCAL_BIN"
    try_install "$LOCAL_BIN" || die "Could not install to $LOCAL_BIN either."
    INSTALLED_DIR="$LOCAL_BIN"
    ok "Installed gemini-real.js → $INSTALLED_DIR/gemini-real.js"
    case ":$PATH:" in
      *":$LOCAL_BIN:"*) ;;
      *) warn "$LOCAL_BIN is not in your \$PATH."
         warn "Add this to your shell profile (~/.bashrc, ~/.zshrc, etc.):"
         warn "  export PATH=\"\$HOME/.local/bin:\$PATH\""
         ;;
    esac
  fi

  install_wrapper "$INSTALLED_DIR" \
    || die "Could not install wrapper to $INSTALLED_DIR."
  ok "Installed wrapper → $INSTALLED_DIR/gemini"

  local saved_dir="$SCRIPT_DIR"
  SCRIPT_DIR="$INSTALLED_DIR"
  create_default_config
  SCRIPT_DIR="$saved_dir"

  VERSION=$(get_gemini_version "$INSTALLED_DIR/gemini-real.js" || true)
  if [ -n "$CURRENT_VER" ] && [ -n "$VERSION" ]; then
    ok "Updated gemini-cli $CURRENT_VER → $VERSION"
  else
    [ -n "$VERSION" ] && ok "Version: $VERSION"
    ok "Done! Run 'gemini' to get started."
  fi
}

# ── Wrapper main ──────────────────────────────────────────────────────────
wrapper_main() {
  load_config
  detect_runtime
  check_and_update || true
  exec "$RUNTIME" "$GEMINI_REAL" "$@"
}

# ── Mode detection & dispatch ─────────────────────────────────────────────
if [ -f "$GEMINI_REAL" ]; then
  case "${1:-}" in
    install|update|upgrade) shift; installer_main "$@" ;;
    uninstall)              shift; do_uninstall "$@" ;;
    update-wrapper)         shift; do_update_wrapper "$@" ;;
    *)                      wrapper_main "$@" ;;
  esac
else
  case "${1:-}" in
    uninstall) shift; do_uninstall "$@" ;;
    install)   shift; installer_main "$@" ;;
    *)         installer_main "$@" ;;
  esac
fi
