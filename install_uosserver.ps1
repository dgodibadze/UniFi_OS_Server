# ===== UniFi OS Server - Windows Installer =====
#
#   Open PowerShell as Administrator, then:
#   irm https://itsolutionsnetwork.com/uos | iex
#
# Works in Windows PowerShell 5.1 and PowerShell 7, on x64 and ARM64.
# 1. Tries winget (package Ubiquiti.UniFiOSServer), which checks the download itself.
# 2. Otherwise downloads the newest build from Ubiquiti's update feed, checks
#    its SHA-256, and runs it silently for all users (/S /allusers).
#    If the feed can't be read, a pinned release (below) is used.
# 3. Opens UniFi OS Server. It sets up WSL 2 on first start, which can ask for
#    a restart.
#
# Options, as environment variables set before running:
#   $env:UOS_DRY_RUN = 1        show what would happen, change nothing
#   $env:UOS_DOWNLOAD_ONLY = 1  download and verify only (skips winget)
#   $env:UOS_METHOD = 'direct'  skip winget;  'winget' = winget only
#   $env:UOS_PINNED = 1         skip the feed, use the pinned release
#   $env:UOS_NO_LAUNCH = 1      don't open the app afterwards
#   $env:UOS_FEED_FILE / UOS_FEED_URL   read the feed from a file / another URL
#
# Everything runs inside one script block, and uses `return` rather than
# `exit`, so piping this into iex never closes the user's PowerShell window.

& {
    Set-StrictMode -Version 2.0
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is very slow with the progress bar in 5.1

    function Test-Flag([string]$Name) {
        $v = [Environment]::GetEnvironmentVariable($Name)
        return ($null -ne $v) -and ($v -match '^(1|true|yes|on)$')
    }
    function Write-Step([string]$Text) { Write-Host "[+] $Text" -ForegroundColor Green }
    function Write-Info([string]$Text) { Write-Host "[i] $Text" }
    function Write-Warn([string]$Text) { Write-Host "[!] $Text" -ForegroundColor Yellow }
    function Write-Fail([string]$Text) { Write-Host "[x] $Text" -ForegroundColor Red }

    $DryRun       = Test-Flag 'UOS_DRY_RUN'
    $DownloadOnly = Test-Flag 'UOS_DOWNLOAD_ONLY'
    $PinnedOnly   = Test-Flag 'UOS_PINNED'
    $NoLaunch     = Test-Flag 'UOS_NO_LAUNCH'
    $Method       = if ($env:UOS_METHOD) { $env:UOS_METHOD.ToLowerInvariant() } else { 'auto' }
    $FeedUrl      = if ($env:UOS_FEED_URL) { $env:UOS_FEED_URL } else {
        'https://fw-update.ui.com/api/firmware-latest?filter=eq~~product~~unifi-os-server&filter=eq~~channel~~release' }
    $WingetId     = 'Ubiquiti.UniFiOSServer'

    # Pinned fallback, same as winget manifest 6.0.24 (microsoft/winget-pkgs).
    $Pinned = @{
        Version = '6.0.24'
        'windows-x64-msi' = @{
            Url    = 'https://fw-download.ubnt.com/data/unifi-os-server/e40e-windows-x64-msi-6.0.24-e2935bd7-f760-566c-96e5-d6fdd2b07958.exe'
            Sha256 = 'D5935AB6AD28A6B1A0B53A87F0615D898999E876F99135A7D64459B0A93F788B' }
        'windows-arm64-msi' = @{
            Url    = 'https://fw-download.ubnt.com/data/unifi-os-server/499a-windows-arm64-msi-6.0.24-fab4d92b-50c9-56b0-a39f-f1837f3ffa10.exe'
            Sha256 = '7E4AD5507041D53DB1305D6CB691CB179014A2047859549DB168355C159C682C' }
    }

    Write-Host '========================================'
    Write-Host ' UniFi OS Server - Windows Installer'
    Write-Host '========================================'

    # ----- Right OS? -----
    $onWindows = ($PSVersionTable.PSVersion.Major -lt 6) -or ((Test-Path variable:IsWindows) -and $IsWindows)
    if (-not $onWindows) {
        Write-Fail 'This is the Windows installer. On Linux or macOS, run in a terminal:'
        Write-Host '    curl -fsSL https://itsolutionsnetwork.com/uos | sudo bash'
        return
    }

    # ----- Architecture (the real one, even from an emulated x64 shell on ARM) -----
    $arch = $env:PROCESSOR_ARCHITEW6432
    if (-not $arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
    switch ($arch) {
        'AMD64' { $platform = 'windows-x64-msi';   $archName = 'x64' }
        'ARM64' { $platform = 'windows-arm64-msi'; $archName = 'arm64' }
        default { Write-Fail "Unsupported CPU architecture: $arch (need x64 or ARM64)."; return }
    }

    $osBuild = [Environment]::OSVersion.Version.Build
    Write-Info "System       : Windows build $osBuild / $archName  (Ubiquiti platform: $platform)"
    if ($osBuild -lt 19041) {
        Write-Warn 'UniFi OS Server needs Windows 10 2004 (build 19041) or later for WSL 2.'
    }

    # ----- Virtualization checks (warnings only; from Ubiquiti's requirements) -----
    try {
        $cs = Get-CimInstance Win32_ComputerSystem
        if ($cs.Manufacturer -like 'Microsoft*' -and $cs.Model -like '*Virtual*') {
            Write-Warn 'This is a Hyper-V virtual machine. Ubiquiti does not support UniFi OS Server inside Hyper-V guests.'
        }
        $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
        if (-not $cs.HypervisorPresent -and -not $cpu.VirtualizationFirmwareEnabled) {
            Write-Warn 'CPU virtualization looks turned off in BIOS/UEFI. WSL 2 needs it.'
        }
    } catch {
        Write-Warn "Couldn't check virtualization support: $($_.Exception.Message)"
    }

    # ----- Admin? -----
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).
        IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin -and -not $DryRun -and -not $DownloadOnly) {
        Write-Fail 'Please run this from PowerShell opened as Administrator:'
        Write-Host '    Start menu > type PowerShell > right-click > Run as administrator, then:'
        Write-Host '    irm https://itsolutionsnetwork.com/uos | iex'
        return
    }

    # Windows PowerShell 5.1 may default to old TLS versions.
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch { Write-Verbose 'TLS 1.2 already enabled' }

    # ----- Release lookup -----
    $release = $null
    if (-not $PinnedOnly) {
        try {
            if ($env:UOS_FEED_FILE) {
                $feed = Get-Content -Raw -LiteralPath $env:UOS_FEED_FILE | ConvertFrom-Json
            } else {
                $feed = Invoke-RestMethod -Uri $FeedUrl -UseBasicParsing -TimeoutSec 60
            }
            $entry = @($feed._embedded.firmware) |
                Where-Object { $_.product -eq 'unifi-os-server' -and $_.platform -eq $platform } |
                Sort-Object version_major, version_minor, version_patch |
                Select-Object -Last 1
            if ($entry -and $entry._links.data.href -and $entry.sha256_checksum) {
                $release = [pscustomobject]@{
                    Version = ($entry.version -replace '^v', '')
                    Url     = $entry._links.data.href
                    Sha256  = $entry.sha256_checksum.ToUpperInvariant()
                    Source  = 'Ubiquiti update feed'
                }
            } else {
                Write-Warn "Ubiquiti's update feed has no usable '$platform' entry."
            }
        } catch {
            Write-Warn "Couldn't read Ubiquiti's update feed: $($_.Exception.Message)"
        }
    }
    if (-not $release) {
        $p = $Pinned[$platform]
        $release = [pscustomobject]@{ Version = $Pinned.Version; Url = $p.Url; Sha256 = $p.Sha256; Source = 'pinned fallback' }
    }
    if ($release.Url -notmatch '^https://[^/]+\.(ubnt|ui)\.com/') {
        Write-Fail "Refusing to download from an unexpected address: $($release.Url)"
        return
    }
    Write-Info "Release      : $($release.Version)  (from $($release.Source))"
    Write-Info "Download     : $($release.Url)"
    Write-Info "SHA-256      : $($release.Sha256)"
    if ($DryRun) { Write-Info 'Dry run: nothing will be changed.' }
    Write-Host ''

    # ----- Install -----
    $installed = $false
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($Method -ne 'direct' -and -not $DownloadOnly) {
        if ($winget) {
            $wingetArgs = @('install', '--id', $WingetId, '--exact', '--source', 'winget', '--scope', 'machine',
                '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
            if ($DryRun) {
                Write-Host "    (dry-run) winget $($wingetArgs -join ' ')"
                $installed = $true
            } else {
                Write-Step "Installing with winget ($WingetId)..."
                & $winget.Source @wingetArgs
                # 0 = installed; -1978335189 (0x8A15002B) = already installed, no newer version
                if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq -1978335189) {
                    $installed = $true
                } else {
                    Write-Warn "winget exited with code $LASTEXITCODE; trying Ubiquiti's download instead."
                }
            }
        } else {
            Write-Info 'winget is not available; using the direct download.'
        }
        if (-not $installed -and $Method -eq 'winget') {
            Write-Fail 'winget install failed and UOS_METHOD=winget, so stopping here.'
            return
        }
    }

    if (-not $installed) {
        $dir = if ($env:UOS_DOWNLOAD_DIR) { $env:UOS_DOWNLOAD_DIR } else { $env:TEMP }
        $file = Join-Path $dir ([IO.Path]::GetFileName(([uri]$release.Url).AbsolutePath))
        if ($DryRun) {
            Write-Host "    (dry-run) download to $file, check SHA-256, run it with /S /allusers"
        } else {
            $haveGood = (Test-Path -LiteralPath $file) -and
                ((Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash -eq $release.Sha256)
            if ($haveGood) {
                Write-Step "Using already downloaded and verified file: $file"
            } else {
                Write-Step "Downloading UniFi OS Server $($release.Version) (about 1.3 GB)..."
                $part = "$file.part"
                $bits = Get-Command Start-BitsTransfer -ErrorAction SilentlyContinue
                $downloaded = $false
                if ($bits) {
                    try { Start-BitsTransfer -Source $release.Url -Destination $part; $downloaded = $true }
                    catch { Write-Warn "BITS download failed ($($_.Exception.Message)); retrying with Invoke-WebRequest." }
                }
                if (-not $downloaded) { Invoke-WebRequest -Uri $release.Url -OutFile $part -UseBasicParsing }
                $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $part).Hash
                if ($hash -ne $release.Sha256) {
                    Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
                    Write-Fail "Download failed its SHA-256 check (expected $($release.Sha256), got $hash). Nothing was installed."
                    return
                }
                Move-Item -LiteralPath $part -Destination $file -Force
                Write-Step "Downloaded and verified: $file"
            }
            if ($DownloadOnly) { return }

            Write-Step 'Running the installer silently for all users (this can take several minutes)...'
            $proc = Start-Process -FilePath $file -ArgumentList '/S', '/allusers' -PassThru -Wait
            if ($proc.ExitCode -ne 0) {
                Write-Fail "The installer exited with code $($proc.ExitCode)."
                return
            }
            Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
        }
        $installed = $true
    }
    if ($DryRun) { return }

    # ----- Launch -----
    $exe = $null
    foreach ($root in @($env:ProgramFiles, (Join-Path $env:LOCALAPPDATA 'Programs'))) {
        if (-not $root) { continue }
        $candidate = Join-Path $root 'UniFi OS Server\UniFi OS Server.exe'
        if (Test-Path -LiteralPath $candidate) { $exe = $candidate; break }
    }
    Write-Step 'UniFi OS Server is installed.'
    if ($NoLaunch) {
        Write-Info 'Not opening it (UOS_NO_LAUNCH). Start it from the Start menu when ready.'
    } elseif ($exe) {
        Write-Step "Opening $exe..."
        Start-Process -FilePath $exe
    } else {
        Write-Info "Start 'UniFi OS Server' from the Start menu."
    }
    Write-Info 'On first start it sets up WSL 2. If Windows asks to restart, do so, then open UniFi OS Server again.'
}
