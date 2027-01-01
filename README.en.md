# windows-to-mac-rdp

![macOS](https://img.shields.io/badge/macOS-Apple%20Silicon%20(arm64)-000000?logo=apple)
![FreeRDP](https://img.shields.io/badge/FreeRDP-3.35.1--dev0%20Custom-0078D4)
![Client](https://img.shields.io/badge/Client-Windows%20mstsc-0078D6?logo=windows)
![License](https://img.shields.io/badge/License-Apache--2.0-green)

[한국어](README.md) | **English**

A custom RDP server based on FreeRDP `3.35.1-dev0` (commit [`8f9b706`](https://github.com/FreeRDP/FreeRDP/commit/8f9b706b36396b012128da5f82bdd4ef53b8a658)) for connecting from Windows Remote Desktop (`mstsc`) to Apple Silicon (`arm64`) macOS,  
built for **low latency, sharp text, and dynamic multi-monitor** support.

![macOS desktop in Windows mstsc](docs/images/screenshot.jpg)

*macOS desktop in a full-screen Windows Remote Desktop (`mstsc`) session*

## Table of Contents

- [Features](#features)
- [Requirements](#requirements)
- [Quick Start](#quick-start)
- [Service Management (`rdpctl.sh`)](#service-management-rdpctlsh)
- [Performance Benchmarks](#performance-benchmarks)
- [Configuration (`config/local.conf`)](#configuration-configlocalconf)
- [Shortcuts and Clipboard](#shortcuts-and-clipboard)
- [Security and PF Firewall](#security-and-pf-firewall)
- [Troubleshooting](#troubleshooting)
- [License](#license)

---

## Features

| Area | Details |
|---|---|
| **Low-Latency & High-Clarity Encoding** | Default **RFX Progressive 30fps** (`ScreenCaptureKit` FPS sync, ARM64 NEON, `GFX_FRAMES_IN_FLIGHT=2`)<br>Optional VideoToolbox **H.264 hardware encoding** / **lossless Planar** |
| **Dynamic Multi-Monitor** | Automatically creates and arranges macOS `CGVirtualDisplay` instances matching Windows `mstsc` ("Use all my monitors")<br>Per-monitor independent GFX surfaces (`MULTIMON=auto` by default) |
| **Audio Forwarding** | 44.1kHz stereo audio streaming via `ScreenCaptureKit` + `RDPSND` (converted from the 48kHz capture so sound does not drift behind in `mstsc`, with automatic lag correction) |
| **Keyboard Mapping** | Keeps `Ctrl` as macOS `Control` (`Ctrl+C` terminal interrupt)<br>Swaps `Left Alt` ↔ `Command` and maps Windows `Hangul` key to macOS input-source switching |
| **Bidirectional Clipboard** | Copy/paste for text, images, and regular files (`FileGroupDescriptorW` / `FileContents`, up to 512 MB) |
| **Security & Always-On** | NLA (CredSSP) ID/PW authentication<br>macOS `LaunchAgent` auto-start/restart and PF firewall brute-force rate limiting |

---

## Requirements

- **Server**: Apple Silicon (`arm64`) Mac, macOS 12.3+ (`ScreenCaptureKit` and `CGVirtualDisplay` support)
- **Package Manager**: [Homebrew](https://brew.sh)
- **Client**: Native Windows Remote Desktop (`mstsc`) or an RDP 10+ compatible client

---

## Quick Start

On the target Mac, clone the repository and run `./install.sh` once to install dependencies, patch and build FreeRDP, configure NLA credentials, and register the always-on LaunchAgent.

```bash
git clone https://github.com/parkboat/windows-to-mac-rdp.git
cd windows-to-mac-rdp && ./install.sh
```

> [!IMPORTANT]
> On first launch, grant **Screen & System Audio Recording** and **Accessibility** permissions in **System Settings > Privacy & Security** to the built binary path below so screen capture and mouse/keyboard control work:
> ```text
> build/freerdp-custom/server/shadow/cli/freerdp-shadow-cli
> ```

---

## Service Management (`rdpctl.sh`)

| Command | Description |
|---|---|
| `./rdpctl.sh status` | Show service status, codec/FPS, CPU/memory usage, and active connections |
| `./rdpctl.sh codec <rfx\|h264\|planar>` | Switch video codec and automatically restart the service |
| `./rdpctl.sh fps <15~60>` | Change capture/stream FPS and automatically restart |
| `./rdpctl.sh profile <lan\|wan>` | Switch network profile (`lan`: RFX 30fps / `wan`: H.264 8 Mbps) |
| `./rdpctl.sh multimon <auto\|off\|status>` | Toggle dynamic multi-monitor virtual displays |
| `./rdpctl.sh passwd` | Create or update NLA login credentials (`config/SAM`, `chmod 600`) |
| `./rdpctl.sh logs [lines]` | View recent service logs (default: 50 lines) |
| `./rdpctl.sh restart` | Restart service (`start` / `stop` / `run` also supported) |
| `./uninstall.sh` | Remove LaunchAgent and build artifacts (`--purge` also removes config/logs) |

---

## Performance Benchmarks

Measured on an Apple M4 Mac mini (10-core CPU / 16 GB RAM, `1920x1080` single display) for the `freerdp-shadow-cli` process across `RFX`, `H.264`, and `Planar` modes.  
*(macOS reports CPU per core, where `100%` = 1 core; system-wide percentage across all 10 cores is shown alongside.)*

### 1) Codec Comparison (`RFX` / `H.264` / `Planar`, active screen updates)

| Codec Mode | `freerdp-shadow-cli` CPU | Share of 10 Cores | System Idle | Memory (`RSS`) | Characteristics |
|---|---|---|---|---|---|
| **`RFX 30fps` (Default, `lan`)** | `117% ~ 120%` | ~`12%` | `71.4%` | `~110 MB` | Sharpest icons/text<br>Fastest window drag response |
| **`H.264 CQP qp:14` (VideoToolbox HW)** | `27% ~ 37%` | ~`3.5%` | `82.0%` | `176 ~ 235 MB` | Lowest CPU via hardware encoding, ideal for WAN<br>Slight buffer lag on drag |
| **`GFX Planar 60fps`** | `56% ~ 67%` | ~`6%` | `81.5%` | `126 ~ 188 MB` | Lossless quality<br>High bandwidth during complex wallpaper/window moves |
| `RFX 60fps` (before FPS sync patch) | `218% ~ 220%` | ~`22%` | `54.9%` | `~113 MB` | `ScreenCaptureKit` 30fps sync cut CPU usage by ~47% |

### 2) Default Mode (`RFX + 30fps`) CPU & Memory by State

| State | `freerdp-shadow-cli` CPU | Share of 10 Cores | Memory (`top` / `RSS`) | System Idle |
|---|---|---|---|---|
| **Disconnected (Idle)** | `0.4% ~ 0.5%` | ~`0.05%` | `23 MB` / `96 MB` (`0.6%`) | `94.1%` |
| **Connected (Static Screen)** | `15% ~ 23%` | `1.5% ~ 2.3%` | `65 MB` / `113 MB` (`0.7%`) | `88.5%` |
| **Connected (Heavy Window Drag)** | `117% ~ 120%` | ~`12%` | `62 MB` / `110 MB` (`0.7%`) | `71.4%` |

> `top MEM` approximates private process memory excluding shared frameworks, while `RSS` includes shared macOS libraries (`ScreenCaptureKit`, `OpenSSL`, etc.) mapped into physical RAM.

### 3) NEON-Accelerated RFX Encoding

CPU time to encode one `1920x1080` frame with RFX. The output is bit-identical to the previous encoder.

| Screen | Before | After | Reduction |
|---|---|---|---|
| **Desktop screenshot** | `28.6 ms` | `15.6 ms` | `46%` |
| **Text-heavy screen** | `32.7 ms` | `20.2 ms` | `38%` |
| **Random noise (worst case)** | `94.6 ms` | `81.4 ms` | `14%` |

> These numbers cover the encoding step only, not the CPU usage of the whole server. The RFX figures in 1) and 2) were measured before this optimization.

---

## Configuration (`config/local.conf`)

| Option | Default | Description |
|---|---|---|
| `PORT` | `3389` | RDP listening TCP port |
| `PROFILE` | `lan` | `lan` (RFX 30fps) or `wan` (H.264 VBR 8 Mbps 30fps) |
| `CODEC_MODE` | `rfx` | `rfx` / `h264` / `planar` |
| `FPS` | `30` | Capture and streaming FPS cap (`15~60`) |
| `MULTIMON` | `auto` | `auto` (match client monitors via virtual displays) / `off` (single primary display) |
| `VDISPLAY_PERSIST` | `1` | Keep virtual displays alive briefly after disconnect for faster reconnects (`0`: clear immediately) |
| `AUTH_MODE` | `nla` | `nla` (CredSSP ID/PW auth, default from `install.sh`) / `none` |

<details>
<summary>View full <code>config/local.conf</code> example and manual commands</summary>

```ini
PORT=3389
PROFILE=lan
CODEC_MODE=rfx
FPS=30
GFX_FRAMES_IN_FLIGHT=2
SWAP_ALT_CMD=1
SWAP_CTRL_CMD=0
KOREAN_RALT=1
AUTH_MODE=nla
SAM_FILE="config/SAM"
MULTIMON=auto
VDISPLAY_PERSIST=1
```

```bash
# Foreground test run (stop with Ctrl+C)
./scripts/service.sh run

# Manual LaunchAgent install / uninstall / restart
./scripts/install_launchagent.sh
./scripts/uninstall_launchagent.sh
launchctl kickstart -k gui/$(id -u)/com.windows-to-mac-rdp.shadow
```

</details>

---

## Shortcuts and Clipboard

| Action | Windows (`mstsc`) Input |
|---|---|
| Terminal interrupt / control | `Ctrl + C` / `D` / `Z` |
| Copy / Paste / Save | `Left Alt + C` / `V` / `S` |
| Korean/English input switch | `Hangul` key (Right Alt) |
| File copy (Windows → Mac) | Windows Explorer `Ctrl+C` → Mac Finder `Alt+V` (regular files up to 512 MB) |
| File copy (Mac → Windows) | Mac Finder `Alt+C` → Windows Explorer `Ctrl+V` |

---

## Security and PF Firewall

- When forwarding ports on a router for external access, use a non-standard 5-digit external port (e.g. `43389` → Mac `3389`) instead of exposing `3389` directly.
- Installing the PF rate-limit LaunchDaemon (`>15` connections within `60s` blocked automatically, private LAN subnets exempted) persists protection across reboots.

```bash
# Install / uninstall persistent PF LaunchDaemon
sudo ./scripts/install_pf_daemon.sh
sudo ./scripts/uninstall_pf_daemon.sh
```

<details>
<summary>View IP block inspection, unblocking, and manual PF commands</summary>

```bash
# Apply once manually
sudo pfctl -a com.apple/rdp_ratelimit -f ./ops/pf_rdp_ratelimit.conf
sudo pfctl -e

# Inspect active rules and blocked IPs
sudo pfctl -a com.apple/rdp_ratelimit -sr
sudo pfctl -a com.apple/rdp_ratelimit -t rdp_bruteforce -T show

# Unblock a specific IP / flush all blocked IPs / disable rules
sudo pfctl -a com.apple/rdp_ratelimit -t rdp_bruteforce -T delete <blocked_ip>
sudo pfctl -a com.apple/rdp_ratelimit -t rdp_bruteforce -T flush
sudo pfctl -a com.apple/rdp_ratelimit -F all
```

</details>

---

## Troubleshooting

- **Connected, but screen is black or clicks do not work**<br>Verify `freerdp-shadow-cli` is allowed under **System Settings > Privacy & Security > Screen & System Audio Recording** and **Accessibility**, then run `./rdpctl.sh restart`.

- **Multi-monitor opens as a single screen**<br>Check `./rdpctl.sh multimon status` is `auto`, and ensure **Display > Use all my monitors for the remote session** is checked in Windows `mstsc`.

- **Accidentally locked out over WAN**<br>Run `sudo pfctl -a com.apple/rdp_ratelimit -t rdp_bruteforce -T flush` on the Mac to clear the block table.

---

## License

- This project is built upon [FreeRDP](https://github.com/FreeRDP/FreeRDP) `3.35.1-dev0` (commit [`8f9b706`](https://github.com/FreeRDP/FreeRDP/commit/8f9b706b36396b012128da5f82bdd4ef53b8a658), Apache License 2.0) with custom macOS Shadow server patches and dynamic virtual multi-monitor modules.
- See [LICENSE](LICENSE) and [NOTICE](NOTICE) for details.
