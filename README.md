# windows-to-mac-rdp

![macOS](https://img.shields.io/badge/macOS-Apple%20Silicon%20(arm64)-000000?logo=apple)
![FreeRDP](https://img.shields.io/badge/FreeRDP-3.35.1--dev0%20Custom-0078D4)
![Client](https://img.shields.io/badge/Client-Windows%20mstsc-0078D6?logo=windows)
![License](https://img.shields.io/badge/License-Apache--2.0-green)

**한국어** | [English](README.en.md)

Windows 기본 원격 데스크톱(`mstsc`)에서 Apple Silicon(arm64) macOS로 접속하는  
**저지연 · 고화질 · 동적 다중 모니터** FreeRDP `3.35.1-dev0` (커밋 [`8f9b706`](https://github.com/FreeRDP/FreeRDP/commit/8f9b706b36396b012128da5f82bdd4ef53b8a658)) 기반 커스텀 RDP 서버 프로젝트입니다.

![Windows mstsc로 접속한 macOS 데스크톱](docs/images/screenshot.jpg)

*Windows 원격 데스크톱(`mstsc`) 전체 화면으로 macOS에 접속한 모습*

## 목차

- [주요 기능](#주요-기능)
- [요구 사항](#요구-사항)
- [빠른 설치](#빠른-설치)
- [서비스 관리 (`rdpctl.sh`)](#서비스-관리-rdpctlsh)
- [성능 측정 결과](#성능-측정-결과)
- [설정 가이드 (`config/local.conf`)](#설정-가이드-configlocalconf)
- [단축키 및 클립보드](#단축키-및-클립보드)
- [보안 및 PF 방화벽](#보안-및-pf-방화벽)
- [트러블슈팅](#트러블슈팅)
- [라이선스](#라이선스)

---

## 주요 기능

| 영역 | 내용 |
|---|---|
| **저지연·고화질 인코딩** | 기본 **RFX Progressive 30fps** (`ScreenCaptureKit` FPS 연동, ARM64 NEON, `GFX_FRAMES_IN_FLIGHT=2`)<br>VideoToolbox **H.264 하드웨어 인코딩** / **Planar 무손실** 선택 지원 |
| **동적 다중 모니터** | Windows `mstsc`의 "모든 모니터 사용" 레이아웃에 맞춰 macOS `CGVirtualDisplay` 자동 생성·배치<br>모니터별 독립 GFX 서피스 출력 (`MULTIMON=auto` 기본) |
| **오디오 포워딩** | `ScreenCaptureKit` + `RDPSND` 기반 44.1kHz 스테레오 오디오 전송 (`mstsc`에서 소리가 점점 밀리지 않도록 48kHz 캡처를 변환, 지연 자동 보정) |
| **키보드 매핑** | `Ctrl` → macOS `Control` 유지 (`Ctrl+C` 터미널 중단)<br>`왼쪽 Alt` ↔ `Command` 스왑 / Windows `한/영` 키 입력 소스 전환 |
| **양방향 클립보드** | 텍스트, 이미지, 일반 파일 복사·붙여넣기 (`FileGroupDescriptorW` / `FileContents`, 최대 512MB) |
| **보안 & 상시 구동** | NLA(CredSSP) ID/PW 인증<br>macOS `LaunchAgent` 자동 시작·재시작 및 PF 방화벽 브루트포스 자동 차단 |

---

## 요구 사항

- **서버**: Apple Silicon (`arm64`) Mac, macOS 12.3+ (`ScreenCaptureKit` / `CGVirtualDisplay` 지원)
- **패키지 관리자**: [Homebrew](https://brew.sh)
- **클라이언트**: Windows 기본 원격 데스크톱 (`mstsc`) 또는 RDP 10+ 지원 클라이언트

---

## 빠른 설치

대상 Mac에서 클론 후 `./install.sh` 한 번으로 의존성 설치, FreeRDP 패치 빌드, NLA 계정 설정, LaunchAgent 상시 구동까지 완료됩니다.

```bash
git clone https://github.com/parkboat/windows-to-mac-rdp.git
cd windows-to-mac-rdp && ./install.sh
```

> [!IMPORTANT]
> 최초 실행 시 macOS **시스템 설정 > 개인정보 보호 및 보안**에서 아래 경로에 **화면 및 시스템 오디오 녹음**과 **손쉬운 사용** 권한을 허용해야 화면 출력과 마우스/키보드 제어가 동작합니다.
> ```text
> build/freerdp-custom/server/shadow/cli/freerdp-shadow-cli
> ```

---

## 서비스 관리 (`rdpctl.sh`)

| 명령어 | 설명 |
|---|---|
| `./rdpctl.sh status` | 실행 상태, 코덱/FPS, CPU/메모리, 현재 접속 수 확인 |
| `./rdpctl.sh codec <rfx\|h264\|planar>` | 비디오 코덱 전환 후 자동 재시작 |
| `./rdpctl.sh fps <15~60>` | 캡처·전송 FPS 변경 후 자동 재시작 |
| `./rdpctl.sh profile <lan\|wan>` | 네트워크 프로파일 전환 (`lan`: RFX 30fps / `wan`: H.264 8Mbps) |
| `./rdpctl.sh multimon <auto\|off\|status>` | 동적 다중 모니터 가상 디스플레이 설정 전환 |
| `./rdpctl.sh passwd` | NLA 접속용 ID/PW 생성 및 변경 (`config/SAM`, `chmod 600`) |
| `./rdpctl.sh logs [줄수]` | 최근 서비스 로그 확인 (기본 50줄) |
| `./rdpctl.sh restart` | 서비스 재시작 (`start` / `stop` / `run` 지원) |
| `./uninstall.sh` | LaunchAgent 및 빌드 제거 (`--purge` 시 설정·로그 포함 삭제) |

---

## 성능 측정 결과

Apple M4 Mac mini (10코어 CPU / 16GB RAM, `1920x1080` 단일 디스플레이)에서 `RFX` / `H.264` / `Planar` 코덱별 `freerdp-shadow-cli` 프로세스를 실측한 결과입니다.  
*(macOS CPU 표기 기준 `100%` = 1코어, 전체 10코어 대비 비율 병기)*

### 1) 코덱별 성능 비교 (`RFX` / `H.264` / `Planar`, 활발한 화면 갱신 기준)

| 코덱 모드 | `freerdp-shadow-cli` CPU | 전체 10코어 대비 | 시스템 Idle | 메모리 (`RSS`) | 특징 |
|---|---|---|---|---|---|
| **`RFX 30fps` (기본, `lan`)** | `117% ~ 120%` | 약 `12%` | `71.4%` | `~110 MB` | 선명한 아이콘·텍스트<br>가장 빠른 드래그 반응 |
| **`H.264 CQP qp:14` (VideoToolbox 하드웨어)** | `27% ~ 37%` | 약 `3.5%` | `82.0%` | `176 ~ 235 MB` | 하드웨어 인코딩으로 CPU 최소·외부망 적합<br>드래그 시 약간의 버퍼 지연 |
| **`GFX Planar 60fps`** | `56% ~ 67%` | 약 `6%` | `81.5%` | `126 ~ 188 MB` | 무손실 원본 화질<br>복잡한 배경·창 이동 시 대역폭 급증 |
| `RFX 60fps` (캡처 FPS 연동 전 참고) | `218% ~ 220%` | 약 `22%` | `54.9%` | `~113 MB` | `ScreenCaptureKit` 30fps 연동으로 CPU 약 47% 절감 |

### 2) 기본 모드 (`RFX + 30fps`) 상태별 CPU / 메모리 실측

| 상태 | `freerdp-shadow-cli` CPU | 전체 10코어 대비 | 메모리 (`top` / `RSS`) | 시스템 Idle |
|---|---|---|---|---|
| **미접속 (대기)** | `0.4% ~ 0.5%` | 약 `0.05%` | `23 MB` / `96 MB` (`0.6%`) | `94.1%` |
| **접속 중 (정지 화면)** | `15% ~ 23%` | `1.5% ~ 2.3%` | `65 MB` / `113 MB` (`0.7%`) | `88.5%` |
| **접속 중 (격한 창 드래그)** | `117% ~ 120%` | 약 `12%` | `62 MB` / `110 MB` (`0.7%`) | `71.4%` |

> `top MEM`은 공유 라이브러리를 제외한 순수 점유 메모리에 가까운 수치이며, `RSS`는 `ScreenCaptureKit`·`OpenSSL` 등 시스템 공유 라이브러리를 포함한 실제 물리 RAM 상주 크기입니다.

### 3) RFX 인코딩 NEON 가속

`1920x1080` 화면 한 장을 RFX로 인코딩하는 데 든 CPU 시간입니다. 출력은 적용 전과 비트 단위로 동일합니다.

| 화면 | 적용 전 | 적용 후 | 감소 |
|---|---|---|---|
| **바탕화면 스크린샷** | `28.6 ms` | `15.6 ms` | `46%` |
| **글자가 많은 화면** | `32.7 ms` | `20.2 ms` | `38%` |
| **무작위 잡음 (최악의 경우)** | `94.6 ms` | `81.4 ms` | `14%` |

> 인코딩 단계만 측정한 값으로, 서버 전체 CPU 감소율이 아닙니다. 위 1), 2)의 RFX 수치는 이 최적화를 적용하기 전에 측정했습니다.

---

## 설정 가이드 (`config/local.conf`)

| 항목 | 기본값 | 설명 |
|---|---|---|
| `PORT` | `3389` | RDP 리스닝 포트 |
| `PROFILE` | `lan` | `lan` (RFX 30fps) 또는 `wan` (H.264 VBR 8Mbps 30fps) |
| `CODEC_MODE` | `rfx` | `rfx` / `h264` / `planar` |
| `FPS` | `30` | `ScreenCaptureKit` 캡처 및 전송 상한 FPS (`15~60`) |
| `MULTIMON` | `auto` | `auto` (클라이언트 모니터 수·배치에 맞춰 가상 디스플레이 생성) / `off` (단일 디스플레이) |
| `VDISPLAY_PERSIST` | `1` | 연결 해제 후 가상 디스플레이를 잠시 유지해 재접속 속도 향상 (`0`: 즉시 해제) |
| `AUTH_MODE` | `nla` | `nla` (CredSSP ID/PW 인증, `install.sh` 기본) / `none` |

<details>
<summary><code>config/local.conf</code> 전체 예시 및 수동 실행 명령어 보기</summary>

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
# 포그라운드 테스트 실행 (종료: Ctrl+C)
./scripts/service.sh run

# LaunchAgent 수동 설치 / 제거 / 재시작
./scripts/install_launchagent.sh
./scripts/uninstall_launchagent.sh
launchctl kickstart -k gui/$(id -u)/com.windows-to-mac-rdp.shadow
```

</details>

---

## 단축키 및 클립보드

| 동작 | Windows (`mstsc`) 입력 |
|---|---|
| 터미널 중단 / 제어 | `Ctrl + C` / `D` / `Z` |
| 복사 / 붙여넣기 / 저장 | `왼쪽 Alt + C` / `V` / `S` |
| 한/영 전환 | `한/영` 키 (오른쪽 Alt) |
| 파일 복사 (Windows → Mac) | Windows 탐색기 `Ctrl+C` → Mac Finder `Alt+V` (일반 파일 최대 512MB) |
| 파일 복사 (Mac → Windows) | Mac Finder `Alt+C` → Windows 탐색기 `Ctrl+V` |

---

## 보안 및 PF 방화벽

- 외부 인터넷 접속 시 공유기 포트포워딩은 `3389` 대신 비표준 5자리 포트(예: `43389` → Mac `3389`)를 권장합니다.
- PF 방화벽 Rate Limit(`60초 내 15회 초과 연결 시 자동 차단`, 사설 LAN 대역 예외)을 LaunchDaemon으로 등록하면 재부팅 후에도 자동 유지됩니다.

```bash
# 부팅 시 자동 적용되는 PF LaunchDaemon 설치 / 해제
sudo ./scripts/install_pf_daemon.sh
sudo ./scripts/uninstall_pf_daemon.sh
```

<details>
<summary>IP 차단 확인 · 특정 IP 해제 · 수동 적용 명령어 보기</summary>

```bash
# 수동 1회 적용
sudo pfctl -a com.apple/rdp_ratelimit -f ./ops/pf_rdp_ratelimit.conf
sudo pfctl -e

# 적용된 규칙 / 차단된 IP 목록 확인
sudo pfctl -a com.apple/rdp_ratelimit -sr
sudo pfctl -a com.apple/rdp_ratelimit -t rdp_bruteforce -T show

# 특정 IP만 차단 해제 / 전체 초기화 / 규칙 비활성화
sudo pfctl -a com.apple/rdp_ratelimit -t rdp_bruteforce -T delete <차단된_IP>
sudo pfctl -a com.apple/rdp_ratelimit -t rdp_bruteforce -T flush
sudo pfctl -a com.apple/rdp_ratelimit -F all
```

</details>

---

## 트러블슈팅

- **접속은 되는데 화면이 검거나 클릭이 안 될 때**<br>**시스템 설정 > 개인정보 보호 및 보안 > 화면 및 시스템 오디오 녹음 / 손쉬운 사용**에 `freerdp-shadow-cli`가 허용되어 있는지 확인한 뒤 `./rdpctl.sh restart`를 실행하세요.

- **다중 모니터가 단일 화면으로 나올 때**<br>`./rdpctl.sh multimon status`가 `auto`인지 확인하고, Windows `mstsc`의 **디스플레이 > 원격 세션에 내 모든 모니터 사용** 옵션이 체크되어 있는지 확인하세요.

- **외부 접속 중 본인 IP가 오차단되었을 때**<br>Mac에서 `sudo pfctl -a com.apple/rdp_ratelimit -t rdp_bruteforce -T flush`로 차단 목록을 초기화하세요.

---

## 라이선스

- 본 프로젝트는 [FreeRDP](https://github.com/FreeRDP/FreeRDP) `3.35.1-dev0` (커밋 [`8f9b706`](https://github.com/FreeRDP/FreeRDP/commit/8f9b706b36396b012128da5f82bdd4ef53b8a658), Apache License 2.0)을 기반으로 macOS Shadow 서버 패치 및 가상 다중 모니터 모듈을 추가한 프로젝트입니다.
- 자세한 내용은 [LICENSE](LICENSE) 및 [NOTICE](NOTICE)를 참고하세요.
