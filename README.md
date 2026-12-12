# UniFi OS Server Installer (Universal)

**One link for every system UniFi OS Server officially runs on:** `itsolutionsnetwork.com/uos`

| Your computer | Open | Paste |
|---|---|---|
| **Linux** (x86_64 or ARM64) | a terminal | `curl -fsSL https://itsolutionsnetwork.com/uos \| sudo bash` |
| **macOS** (Apple Silicon or Intel, 12 Monterey+) | Terminal | `curl -fsSL https://itsolutionsnetwork.com/uos \| sudo bash` |
| **Windows 10/11** (x64 or ARM64) | PowerShell **as Administrator** | `irm https://itsolutionsnetwork.com/uos \| iex` |

The link hands each tool the right script: PowerShell gets `install_uosserver.ps1`,
`curl`/`wget` get `install_uosserver.sh`, and a web browser lands on this page.

Every run asks Ubiquiti's update feed for the newest release, downloads the build for your
OS and CPU, and checks it against the checksum Ubiquiti publishes before installing anything.
If the feed can't be reached, a pinned release (6.0.24) is used.

**Supported Linux distros:** Debian / Ubuntu / Raspberry Pi OS (apt), RHEL / Fedora / CentOS / Rocky / Alma (dnf/yum),
Arch / Manjaro (pacman), openSUSE (zypper).

---

## What the scripts do

**Linux** (`install_uosserver.sh`)
- Updates & upgrades the OS (skip with `--skip-upgrade`)
- Installs curl and Podman
- Downloads and verifies Ubiquiti's installer, runs it without prompts
- Adds the invoking user to the `uosserver` group

**macOS** (`install_uosserver.sh`)
- Downloads and verifies Ubiquiti's `.dmg` for your Mac's chip
- Copies **UniFi OS Server.app** into `/Applications` (replacing an older copy) and opens it

**Windows** (`install_uosserver.ps1`)
- Installs with `winget` (`Ubiquiti.UniFiOSServer`) when available
- Otherwise downloads Ubiquiti's installer, checks its SHA-256 and runs it silently for all users
- Opens UniFi OS Server, which sets up WSL 2 on first start (Windows may ask to restart).
  Hyper-V virtual machines are not supported by Ubiquiti.

### Options
Linux / macOS: add them after `bash -s --`, e.g. `curl -fsSL https://itsolutionsnetwork.com/uos | sudo bash -s -- --dry-run`

| Option | Effect |
|---|---|
| `--dry-run` | show which build would be installed, change nothing |
| `--download-only` | download and verify only |
| `--pinned` | ignore the feed, use the pinned release |
| `--skip-upgrade` | Linux: don't upgrade all OS packages first |
| `--no-launch` | macOS: don't open the app afterwards |

Windows: set before running, e.g. `$env:UOS_DRY_RUN=1; irm https://itsolutionsnetwork.com/uos | iex`
(`UOS_DRY_RUN`, `UOS_DOWNLOAD_ONLY`, `UOS_PINNED`, `UOS_NO_LAUNCH`, `UOS_METHOD=direct|winget`).

---

## Other ways to run it

### wget instead of curl (Linux)
```bash
wget -qO- https://itsolutionsnetwork.com/uos | sudo bash
```

### Windows straight from GitHub
```powershell
irm https://raw.githubusercontent.com/dgodibadze/UniFi_OS_Server/main/install_uosserver.ps1 | iex
```

### Linux / macOS straight from GitHub
```bash
curl -fsSL https://raw.githubusercontent.com/dgodibadze/UniFi_OS_Server/main/install_uosserver.sh | sudo bash
# or
wget -qO-  https://raw.githubusercontent.com/dgodibadze/UniFi_OS_Server/main/install_uosserver.sh | sudo bash
```

### Download the script, then run it
```bash
wget https://raw.githubusercontent.com/dgodibadze/UniFi_OS_Server/main/install_uosserver.sh -O install_uosserver.sh
sudo bash install_uosserver.sh
```

### Git clone
```bash
git clone https://github.com/dgodibadze/UniFi_OS_Server.git
cd UniFi_OS_Server
sudo bash install_uosserver.sh
```

> ℹ️ If you truly have none of `curl`, `wget`, or `git`, install one first:
> ```bash
> sudo apt update && sudo apt install -y curl
> ```
> then use the one-liner.  

---

## Post-installation (Linux)

- Your user is automatically added to the `uosserver` group.  
- You must **log out and back in** (or reboot) for group changes to apply.  

Verify membership:
```bash
id <your-username>
# look for ... groups=...,<gid>(uosserver)
```

---

## Troubleshooting

- **APT lock held / unattended-upgrades running**  
  If you see:
  ```
  Could not get lock /var/lib/dpkg/lock-frontend
  ```
  it means background updates are running.  
  Wait a few minutes and re-run, or stop the service:
  ```bash
  sudo systemctl stop unattended-upgrades
  sudo dpkg --configure -a
  ```

- **Podman not found**
  On older Ubuntu (20.04), Podman may not be in default repos — the script will
  attempt to add the upstream libcontainers repository automatically.
  On other distros, ensure your repos are up to date.  

---

## Notes

- Automated checks (GitHub Actions, `.github/workflows/installers.yml`) run every script on
  Linux x64/ARM64, macOS Apple Silicon/Intel and Windows x64/ARM64, weekly and on every change.
- You can force a specific Linux/macOS build with env vars (`SHA256_*` works too):
  ```bash
  sudo UNIFI_URL_ARM64="<url>" MD5_ARM64="<md5>"        UNIFI_URL_AMD64="<url>" MD5_AMD64="<md5>"        bash -c "$(curl -fsSL https://davidgodibadze.com/uos)"
  ```

---

## License
MIT — use at your own risk.
