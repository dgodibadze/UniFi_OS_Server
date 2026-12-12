#!/usr/bin/env bash
# ===== UniFi OS Server — Universal Installer (Linux + macOS) =====
#
#   curl -fsSL https://itsolutionsnetwork.com/uos | sudo bash
#
# Linux : Debian/Ubuntu/Raspberry Pi OS, RHEL/Fedora/Rocky/Alma, Arch, openSUSE
#         on arm64 or x86_64. Installs Podman, then Ubiquiti's installer.
# macOS : Apple Silicon or Intel. Installs "UniFi OS Server.app" from
#         Ubiquiti's .dmg into /Applications and opens it.
# Windows: use PowerShell instead:  irm https://itsolutionsnetwork.com/uos | iex
#
# The newest release is looked up in Ubiquiti's update feed at run time and
# every download is checked against the checksum the feed publishes. If the
# feed can't be read, a pinned release (below) is used instead.
#
# Options (arguments after `bash -s --`, or environment variables):
#   --dry-run          UOS_DRY_RUN=1       show what would happen, change nothing
#   --download-only    UOS_DOWNLOAD_ONLY=1 download and verify, don't install
#   --pinned           UOS_PINNED=1        skip the feed, use the pinned release
#   --no-launch        UOS_NO_LAUNCH=1     macOS: don't open the app afterwards
#   --skip-upgrade     UOS_SKIP_UPGRADE=1  Linux: don't upgrade all OS packages
#   UOS_FEED_URL / UOS_FEED_FILE           read the feed from another URL / a file
#   UNIFI_URL_ARM64 + MD5_ARM64 (or SHA256_ARM64), UNIFI_URL_AMD64 + MD5_AMD64
#   (or SHA256_AMD64)                      install a specific build (Linux + macOS)
#
# Everything is inside main(), called on the last line, so a cut-off download
# of this script can't run half of it, and nothing reads the rest of the script
# from stdin when it is piped into bash.
# Written for bash 3.2 too, because that is what macOS ships.

set -euo pipefail

# ===== Pinned fallback release (used only when the feed can't be read) =====
# Source: https://fw-update.ui.com/api/firmware-latest?filter=eq~~product~~unifi-os-server&filter=eq~~channel~~release
# macOS hashes cross-checked against the Homebrew cask egigoka/notinbrew and
# the Nix package rcambrj/unifi-os-server.
PINNED_VERSION="6.0.24"
# pinned_release PLATFORM  ->  prints url<TAB>sha256<TAB>md5
pinned_release() {
  case "$1" in
    linux-arm64)     printf '%s\t%s\t%s\n' \
      "https://fw-download.ubnt.com/data/unifi-os-server/35c8-linux-arm64-6.0.24-9879694c-4a03-5aaf-97fd-5882a7b19704.24-arm64" \
      "" "d3e521e4bd7cf7773f42d8a80ffe3e77" ;;
    linux-x64)       printf '%s\t%s\t%s\n' \
      "https://fw-download.ubnt.com/data/unifi-os-server/e092-linux-x64-6.0.24-505c8a4f-4ea0-58f5-8d6b-51c934151388.24-x64" \
      "" "ca88bf67a2dfcf1dd13b168e9c414ba1" ;;
    macOS-dmg-arm64) printf '%s\t%s\t%s\n' \
      "https://fw-download.ubnt.com/data/unifi-os-server/fdbe-macOS-dmg-arm64-6.0.24-594c9a80-7822-5d06-b9cb-d1daf3b97721.dmg" \
      "3b8a5b481acba24be0777dc14a695cbb629c13a5221a9accbde3c67285b33800" "" ;;
    macOS-dmg-amd64) printf '%s\t%s\t%s\n' \
      "https://fw-download.ubnt.com/data/unifi-os-server/72d9-macOS-dmg-amd64-6.0.24-2d03150a-8079-5745-82b6-379d78c4c677.dmg" \
      "1019a3043a8520362bd0502ceb21f5f6b1949f3baedd45e9b4aeefd971dff3e6" "" ;;
  esac
}

FEED_URL_DEFAULT="https://fw-update.ui.com/api/firmware-latest?filter=eq~~product~~unifi-os-server&filter=eq~~channel~~release"
MAC_APP_NAME="UniFi OS Server.app"
MAC_MIN_MAJOR=12   # Monterey, per the Homebrew cask's depends_on

# ===== Small helpers =====
say()  { echo "[+] $*" >&2; }
info() { echo "[i] $*" >&2; }
warn() { echo "[!] $*" >&2; }
die()  { echo "[x] $*" >&2; exit 1; }

is_true() {
  case "${1:-}" in 1|true|yes|TRUE|YES|on) return 0 ;; *) return 1 ;; esac
}

# Run a command, or only print it in dry-run mode.
run() {
  if is_true "$DRY_RUN"; then
    echo "    (dry-run) $*" >&2
  else
    "$@"
  fi
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run)       DRY_RUN=1 ;;
      --download-only) DOWNLOAD_ONLY=1 ;;
      --pinned)        PINNED_ONLY=1 ;;
      --no-launch)     NO_LAUNCH=1 ;;
      --skip-upgrade)  SKIP_UPGRADE=1 ;;
      -h|--help)
        sed -n '2,30p' "${BASH_SOURCE[0]:-/dev/null}" 2>/dev/null | sed 's/^# \{0,1\}//' >&2 || true
        exit 0 ;;
      *) die "Unknown option: $1 (try --help)" ;;
    esac
    shift
  done
}

# ===== Platform detection =====
detect_os() {
  case "$(uname -s)" in
    Linux)  printf 'linux\n' ;;
    Darwin) printf 'macos\n' ;;
    MINGW*|MSYS*|CYGWIN*)
      die "This looks like Windows. Open PowerShell as Administrator and run:
    irm https://itsolutionsnetwork.com/uos | iex" ;;
    *) die "Unsupported operating system: $(uname -s). Supported: Linux, macOS, Windows (PowerShell)." ;;
  esac
}

detect_arch() {
  local m
  m="$(uname -m)"
  # A shell running under Rosetta on Apple Silicon reports x86_64; ask the hardware.
  if [ "$OS" = macos ] && [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ]; then
    m=arm64
  fi
  case "$m" in
    aarch64|arm64) printf 'arm64\n' ;;
    x86_64|amd64)  printf 'amd64\n' ;;
    *) die "Unsupported CPU architecture: $m. Supported: arm64 (aarch64), amd64 (x86_64)." ;;
  esac
}

# Ubiquiti's platform names in the update feed.
feed_platform() {
  case "$OS-$ARCH" in
    linux-arm64) printf 'linux-arm64\n' ;;
    linux-amd64) printf 'linux-x64\n' ;;
    macos-arm64) printf 'macOS-dmg-arm64\n' ;;
    macos-amd64) printf 'macOS-dmg-amd64\n' ;;
  esac
}

# ===== Release lookup =====
# Prints one line: version<TAB>url<TAB>sha256<TAB>md5  (from a feed JSON file)
# UOS_PARSER=jq|jxa|python forces one parser (used by the tests).
parse_feed() {
  local file="$1" platform="$2" parser="${UOS_PARSER:-}"
  if [ -z "$parser" ]; then
    if command -v jq >/dev/null 2>&1; then parser=jq
    elif [ "$OS" = macos ]; then parser=jxa
    elif command -v python3 >/dev/null 2>&1; then parser=python
    else return 1; fi
  fi
  if [ "$parser" = jq ]; then
    jq -r --arg p "$platform" '
      [._embedded.firmware[]?
        | select(.product == "unifi-os-server" and .platform == $p)]
      | sort_by(.version_major, .version_minor, .version_patch) | last
      | if . == null then empty else
          [(.version | ltrimstr("v")), ._links.data.href,
           (.sha256_checksum // ""), (.md5 // "")] | @tsv end' "$file"
  elif [ "$parser" = jxa ]; then
    # JavaScript for Automation ships with every macOS; python3 may only be a
    # stub that pops up an Xcode tools dialog, so don't call it here.
    osascript -l JavaScript - "$file" "$platform" <<'JXA'
ObjC.import('Foundation');
function run(argv) {
  var s = $.NSString.stringWithContentsOfFileEncodingError(argv[0], $.NSUTF8StringEncoding, null).js;
  var list = ((JSON.parse(s)._embedded || {}).firmware || []).filter(function (f) {
    return f.product === 'unifi-os-server' && f.platform === argv[1];
  });
  if (!list.length) return '';
  list.sort(function (a, b) {
    return (a.version_major - b.version_major) || (a.version_minor - b.version_minor) || (a.version_patch - b.version_patch);
  });
  var f = list[list.length - 1];
  return [String(f.version).replace(/^v/, ''), f._links.data.href, f.sha256_checksum || '', f.md5 || ''].join('\t');
}
JXA
  elif [ "$parser" = python ]; then
    python3 -I - "$file" "$platform" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
fw = [f for f in d.get("_embedded", {}).get("firmware", [])
      if f.get("product") == "unifi-os-server" and f.get("platform") == sys.argv[2]]
if fw:
    f = max(fw, key=lambda f: (f.get("version_major", 0), f.get("version_minor", 0), f.get("version_patch", 0)))
    print("\t".join([str(f["version"]).lstrip("v"), f["_links"]["data"]["href"],
                     f.get("sha256_checksum") or "", f.get("md5") or ""]))
PY
  else
    return 1
  fi
}

use_pinned() {
  local line
  line="$(pinned_release "$PLATFORM")"
  REL_VERSION="$PINNED_VERSION"
  REL_URL="$(printf '%s' "$line" | cut -f1)"
  REL_SHA256="$(printf '%s' "$line" | cut -f2)"
  REL_MD5="$(printf '%s' "$line" | cut -f3)"
  REL_SOURCE="pinned fallback"
}

resolve_release() {
  # 1) Explicit build from the environment (kept from earlier versions of this script).
  local env_url env_md5 env_sha
  case "$ARCH" in
    arm64) env_url="${UNIFI_URL_ARM64:-}"; env_md5="${MD5_ARM64:-}"; env_sha="${SHA256_ARM64:-}" ;;
    amd64) env_url="${UNIFI_URL_AMD64:-}"; env_md5="${MD5_AMD64:-}"; env_sha="${SHA256_AMD64:-}" ;;
  esac
  if [ -n "$env_url" ]; then
    [ -n "$env_md5$env_sha" ] || die "UNIFI_URL_$(printf %s "$ARCH" | tr "[:lower:]" "[:upper:]") is set, but no MD5_/SHA256_ checksum for it."
    REL_VERSION="${UNIFI_VERSION:-custom}"; REL_URL="$env_url"
    REL_SHA256="$env_sha"; REL_MD5="$env_md5"; REL_SOURCE="environment override"
    return
  fi

  # 2) Ubiquiti's update feed.
  if ! is_true "$PINNED_ONLY"; then
    local feed line
    feed="$TMP_DIR/feed.json"
    if [ -n "${UOS_FEED_FILE:-}" ]; then
      cp "$UOS_FEED_FILE" "$feed"
    elif ! curl -fsSL --retry 2 --connect-timeout 10 --max-time 60 -o "$feed" "${UOS_FEED_URL:-$FEED_URL_DEFAULT}"; then
      warn "Couldn't reach Ubiquiti's update feed."
      rm -f "$feed"
    fi
    if [ -s "$feed" ]; then
      line="$(parse_feed "$feed" "$PLATFORM" 2>/dev/null || true)"
      if [ -n "$line" ]; then
        REL_VERSION="$(printf '%s' "$line" | cut -f1)"
        REL_URL="$(printf '%s' "$line" | cut -f2)"
        REL_SHA256="$(printf '%s' "$line" | cut -f3)"
        REL_MD5="$(printf '%s' "$line" | cut -f4)"
        REL_SOURCE="Ubiquiti update feed"
      else
        warn "Ubiquiti's update feed has no '$PLATFORM' entry (or no JSON parser found)."
      fi
    fi
  fi

  # 3) Pinned fallback.
  if [ -z "${REL_URL:-}" ]; then
    use_pinned
    warn "Using the pinned release $REL_VERSION."
  fi

  case "$REL_URL" in
    https://*.ubnt.com/*|https://*.ui.com/*) ;;
    *) die "Refusing to download from an unexpected address: $REL_URL" ;;
  esac
  [ -n "$REL_SHA256$REL_MD5" ] || die "No checksum available for $REL_URL; refusing to install it unverified."
}

# ===== Download + verify =====
file_hash() {  # file_hash sha256|md5 FILE
  case "$1" in
    sha256)
      if command -v sha256sum >/dev/null 2>&1; then sha256sum "$2" | awk '{print $1}'
      else shasum -a 256 "$2" | awk '{print $1}'; fi ;;
    md5)
      if command -v md5sum >/dev/null 2>&1; then md5sum "$2" | awk '{print $1}'
      else md5 -q "$2"; fi ;;
  esac
}

verify_file() {  # returns 0 if FILE matches the expected checksum
  local file="$1" algo expected actual
  if [ -n "$REL_SHA256" ]; then algo=sha256; expected="$REL_SHA256"; else algo=md5; expected="$REL_MD5"; fi
  actual="$(file_hash "$algo" "$file")"
  expected="$(printf '%s' "$expected" | tr 'A-F' 'a-f')"
  if [ "$actual" = "$expected" ]; then
    return 0
  fi
  warn "$algo mismatch for $file (expected $expected, got $actual)"
  return 1
}

download_release() {
  local file
  file="$DOWNLOAD_DIR/$(basename "$REL_URL")"
  if [ -s "$file" ] && verify_file "$file" 2>/dev/null; then
    say "Using already downloaded and verified file: $file"
    printf '%s\n' "$file"; return
  fi
  say "Downloading UniFi OS Server $REL_VERSION ($PLATFORM):"
  info "  $REL_URL"
  curl -fL --retry 3 --connect-timeout 15 -o "$file.part" "$REL_URL" </dev/null
  mv -f "$file.part" "$file"
  verify_file "$file" || { rm -f "$file"; die "Download failed its checksum check; nothing was installed."; }
  say "Downloaded and verified: $file"
  printf '%s\n' "$file"
}

# ===== Linux =====
detect_pkg_manager() {
  local pm
  for pm in apt-get dnf yum pacman zypper; do
    if command -v "$pm" >/dev/null 2>&1; then
      [ "$pm" = apt-get ] && pm=apt
      printf '%s\n' "$pm"; return
    fi
  done
  die "No supported package manager found. Supported: apt, dnf, yum, pacman, zypper."
}

pkg_update() {
  say "Updating package index…"
  case "$PKG_MGR" in
    apt)     export DEBIAN_FRONTEND=noninteractive; run apt-get update ;;
    dnf)     run dnf check-update || true ;;
    yum)     run yum check-update || true ;;
    pacman)  run pacman -Sy --noconfirm ;;
    zypper)  run zypper --non-interactive refresh ;;
  esac
}

pkg_upgrade() {
  say "Upgrading system packages…"
  case "$PKG_MGR" in
    apt)     run apt-get upgrade -y ;;
    dnf)     run dnf upgrade -y ;;
    yum)     run yum upgrade -y ;;
    pacman)  run pacman -Syu --noconfirm ;;
    zypper)  run zypper --non-interactive update ;;
  esac
}

pkg_install() {
  say "Installing $1…"
  case "$PKG_MGR" in
    apt)     run apt-get install -y "$1" ;;
    dnf)     run dnf install -y "$1" ;;
    yum)     run yum install -y "$1" ;;
    pacman)  run pacman -S --noconfirm --needed "$1" ;;
    zypper)  run zypper --non-interactive install "$1" ;;
  esac
}

install_podman() {
  if command -v podman >/dev/null 2>&1; then
    say "Podman is already installed: $(podman --version)"
    return
  fi
  say "Installing Podman…"
  if [ "$PKG_MGR" = apt ] && ! is_true "$DRY_RUN"; then
    if ! apt-get install -y podman 2>/dev/null; then
      warn "Podman not in default repos. Adding upstream libcontainers repo…"
      local version_id="22.04"
      if [ -f /etc/os-release ]; then version_id="$(# shellcheck disable=SC1091
        . /etc/os-release && echo "${VERSION_ID:-22.04}")"; fi
      echo "deb http://download.opensuse.org/repositories/devel:/kubic:/libcontainers:/stable/xUbuntu_${version_id}/ /" \
        > /etc/apt/sources.list.d/devel:kubic:libcontainers:stable.list
      curl -fsSL "https://download.opensuse.org/repositories/devel:/kubic:/libcontainers:/stable/xUbuntu_${version_id}/Release.key" \
        | apt-key add - >/dev/null 2>&1 || true
      apt-get update
      apt-get install -y podman
    fi
  else
    pkg_install podman
  fi
}

cleanup_packages() {
  say "Cleaning up unused packages…"
  case "$PKG_MGR" in
    apt)     run apt-get autoremove -y || true; run apt-get autoclean -y || true ;;
    dnf)     run dnf autoremove -y || true ;;
    yum)     run yum autoremove -y || true ;;
    pacman)  run pacman -Sc --noconfirm || true ;;
    zypper)  run zypper --non-interactive clean || true ;;
  esac
}

run_linux_installer() {
  local file="$1" help_text
  chmod +x "$file"
  say "Running UniFi OS Server installer (no prompts)…"
  # The binary takes no "install" subcommand (issue #2). 6.x builds offer
  # --non-interactive; older ones prompt, so answer "y" for them.
  help_text="$("$file" --help 2>&1 </dev/null || true)"
  case "$help_text" in
    *--non-interactive*) "$file" --non-interactive </dev/null ;;
    *) yes y | "$file" ;;
  esac
}

add_user_to_group() {
  local invoking_user="${SUDO_USER:-${USER:-root}}"
  if [ "$invoking_user" = root ]; then
    info "Running as root without a sudo user; skipping 'uosserver' group membership."
    return
  fi
  say "Adding '$invoking_user' to the 'uosserver' group…"
  if run usermod -aG uosserver "$invoking_user"; then
    info "Log out and back in (or reboot) for the group change to apply."
  else
    warn "Couldn't add '$invoking_user' to 'uosserver' (the group may not exist yet)."
  fi
}

install_linux() {
  PKG_MGR="$(detect_pkg_manager)"
  info "Package mgr  : $PKG_MGR"
  if ! is_true "$DRY_RUN" && ! is_true "$DOWNLOAD_ONLY" && [ "$(id -u)" -ne 0 ]; then
    die "Please run as root, for example:  curl -fsSL https://itsolutionsnetwork.com/uos | sudo bash"
  fi

  if ! is_true "$DOWNLOAD_ONLY"; then
    pkg_update
    if is_true "$SKIP_UPGRADE"; then info "Skipping full OS upgrade (--skip-upgrade)."; else pkg_upgrade; fi
    command -v curl >/dev/null 2>&1 || pkg_install curl
    install_podman
    cleanup_packages
  fi

  if is_true "$DRY_RUN"; then
    echo "    (dry-run) download $REL_URL, verify, run it with --non-interactive" >&2
    return
  fi
  local file
  file="$(download_release)"
  is_true "$DOWNLOAD_ONLY" && return
  run_linux_installer "$file"
  add_user_to_group
  say "UniFi OS Server installation complete."
}

# ===== macOS =====
install_macos() {
  local os_ver major
  os_ver="$(sw_vers -productVersion 2>/dev/null || echo 0)"
  major="${os_ver%%.*}"
  info "macOS        : $os_ver"
  [ "$major" -ge "$MAC_MIN_MAJOR" ] 2>/dev/null \
    || die "UniFi OS Server needs macOS $MAC_MIN_MAJOR (Monterey) or later; this Mac has $os_ver."

  local apps_dir="/Applications" dest
  dest="$apps_dir/$MAC_APP_NAME"
  if ! is_true "$DRY_RUN" && ! is_true "$DOWNLOAD_ONLY" && [ ! -w "$apps_dir" ]; then
    die "Can't write to $apps_dir. Re-run with sudo:  curl -fsSL https://itsolutionsnetwork.com/uos | sudo bash"
  fi

  if is_true "$DRY_RUN"; then
    echo "    (dry-run) download $REL_URL, verify, mount it, copy '$MAC_APP_NAME' to $apps_dir, open it" >&2
    return
  fi

  local dmg mnt app owner
  dmg="$(download_release)"
  is_true "$DOWNLOAD_ONLY" && return

  mnt="$TMP_DIR/mnt"
  mkdir -p "$mnt"
  say "Mounting the disk image…"
  # "y" accepts a licence prompt if the image has one, as Homebrew does.
  printf 'y\n' | hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$mnt" "$dmg" >/dev/null
  MOUNTED="$mnt"

  app="$mnt/$MAC_APP_NAME"
  if [ ! -d "$app" ]; then
    app="$(find "$mnt" -maxdepth 1 -type d -name '*.app' | head -n 1)"
    [ -n "$app" ] || die "No .app found inside the disk image."
    warn "Expected '$MAC_APP_NAME', found '$(basename "$app")'; installing that."
    dest="$apps_dir/$(basename "$app")"
  fi

  if pgrep -f "$(basename "$dest" .app).app/Contents/MacOS" >/dev/null 2>&1; then
    say "Quitting the running UniFi OS Server so it can be replaced…"
    osascript -e "quit app \"$(basename "$dest" .app)\"" >/dev/null 2>&1 || true
    sleep 5
  fi

  say "Copying $(basename "$app") to $apps_dir…"
  rm -rf "$dest.new"
  ditto "$app" "$dest.new"
  rm -rf "$dest"
  mv "$dest.new" "$dest"
  xattr -dr com.apple.quarantine "$dest" 2>/dev/null || true
  owner="${SUDO_USER:-}"
  if [ -n "$owner" ] && [ "$(id -u)" -eq 0 ]; then
    chown -R "$owner":admin "$dest" 2>/dev/null || chown -R "$owner" "$dest" || true
  fi

  hdiutil detach "$mnt" -quiet || hdiutil detach "$mnt" -force -quiet || true
  MOUNTED=""

  say "Installed: $dest"
  if is_true "$NO_LAUNCH"; then
    info "Not opening the app (--no-launch). Open it from Applications when ready."
  elif [ -n "${SUDO_USER:-}" ] && [ "$(id -u)" -eq 0 ]; then
    say "Opening it as $SUDO_USER…"
    launchctl asuser "$(id -u "$SUDO_USER")" sudo -u "$SUDO_USER" open "$dest" \
      || warn "Couldn't open it automatically; open '$(basename "$dest")' from Applications."
  else
    say "Opening it…"
    open "$dest" || warn "Couldn't open it automatically; open '$(basename "$dest")' from Applications."
  fi
  info "Finish setup in the UniFi OS Server window. The first start can take a few minutes."
}

# ===== Main =====
cleanup() {
  if [ -n "${MOUNTED:-}" ]; then hdiutil detach "$MOUNTED" -force -quiet 2>/dev/null || true; fi
  if [ -n "${TMP_DIR:-}" ] && [ -d "$TMP_DIR" ]; then rm -rf "$TMP_DIR"; fi
}

main() {
  DRY_RUN="${UOS_DRY_RUN:-0}"
  DOWNLOAD_ONLY="${UOS_DOWNLOAD_ONLY:-0}"
  PINNED_ONLY="${UOS_PINNED:-0}"
  NO_LAUNCH="${UOS_NO_LAUNCH:-0}"
  SKIP_UPGRADE="${UOS_SKIP_UPGRADE:-0}"
  REL_VERSION=""; REL_URL=""; REL_SHA256=""; REL_MD5=""; REL_SOURCE=""; MOUNTED=""
  parse_args "$@"

  TMP_DIR="$(mktemp -d 2>/dev/null || mktemp -d -t uos)"
  trap cleanup EXIT
  # Downloads go to the current folder (as before) so a re-run can reuse them;
  # fall back to the temp folder if it isn't writable.
  DOWNLOAD_DIR="${UOS_DOWNLOAD_DIR:-$(pwd)}"
  [ -w "$DOWNLOAD_DIR" ] || DOWNLOAD_DIR="$TMP_DIR"

  echo "========================================" >&2
  echo " UniFi OS Server — Universal Installer" >&2
  echo "========================================" >&2
  OS="$(detect_os)"
  ARCH="$(detect_arch)"
  PLATFORM="$(feed_platform)"
  info "System       : $OS / $ARCH  (Ubiquiti platform: $PLATFORM)"

  resolve_release
  info "Release      : $REL_VERSION  (from $REL_SOURCE)"
  info "Download     : $REL_URL"
  if [ -n "$REL_SHA256" ]; then info "SHA-256      : $REL_SHA256"; else info "MD5          : $REL_MD5"; fi
  is_true "$DRY_RUN" && info "Dry run: nothing will be changed."
  echo "" >&2

  case "$OS" in
    linux) install_linux ;;
    macos) install_macos ;;
  esac
}

main "$@"
