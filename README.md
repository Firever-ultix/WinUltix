<div align="center">
  <img src="assets/logo.png" alt="WinUltix Logo" width="128" height="128" />
  <h1>WinUltix 3.33</h1>
  <p><b>Lightweight, Transparent Windows 11 &amp; 10 Hardware Tuner, Debloater, and Repair Toolkit</b></p>
  <p><i>10 standalone utilities in one fast, reversible, zero-install dark interface.</i></p>
</div>

> 🔗 **Part of the Ultix Ecosystem:**
> Clean, pre-debloated Windows 11 ISO deployment → **[AutoUltixed](https://github.com/Firever-ultix/AutoUltixed)**
> Live post-install hardware, gaming &amp; OS tuning → **[WinUltix](https://github.com/Firever-ultix/WinUltix)**

Most Windows optimization tools force a bad compromise: bloated background apps that eat RAM, or reckless "black-box" scripts that silently break Windows Update, Microsoft Store, or Xbox/Steam logins.

I built **WinUltix** to be the exact opposite—a **fast, portable, 100% open-source toolkit** for Windows 11 (24H2–26H2) and Windows 10 that puts you in full control. It replaces **10 separate utilities** (*DriverStore Explorer, PatchCleaner, MSI Utility, Process Lasso, LatencyMon, USB Tree Viewer, TimerResolution, Autoruns, TCP Optimizer, and Debloaters*) without installing a single background service.

![WinUltix Main Interface](assets/1.png)

---

### ⚡ Quick Start

Run directly in memory from an **Administrator** PowerShell / Windows Terminal window:

```powershell
irm https://raw.githubusercontent.com/Firever-ultix/WinUltix/main/build/WinUltix_Monolith.ps1 | iex
```

**Prefer a standalone app?** Download `WinUltix.exe` (`1010KB`) from **[Releases](https://github.com/Firever-ultix/WinUltix/releases)**.
* **`WinUltix.exe` (v3.33) SHA-256:** `1005515529358DE29D54806BBFF09C7479BEEE534A7BC105F8E6B52C7E94F029`

---

### 🛡️ Safe & Transparent by Design

Worried about breaking your PC? Every part of WinUltix is built around safety and reversibility:
* **Nothing Runs Blindly:** Hover over any button for a plain-English explanation. Every tool opens an interactive checklist with live search (`Ctrl+F`) so you choose exactly what gets changed.
* **Daily-Use Features Protected:** Anything that touches your Microphone, Camera, Printer, Bluetooth, Xbox, USB drives, or VBS security is marked `[ OPTIONAL ]` and **unchecked by default**.
* **1-Click Revert & Portable Backups:** Nearly every tweak supports clean restoration back to Windows defaults. You can also export your setup to a JSON profile and selectively import it on another PC.
* **Zero Silent Fails (`[ Expert: OFF/ON ]`):** Toggle the dedicated dark Live Expert Console to watch every exact command and exit code in real time, even while modal checklists are open. If Windows blocks a change or requires a restart, WinUltix tells you honestly—never fake `[OK]` messages—and tracks pending reboots quietly in the title bar.

---

### 🔥 Standout Features

* **Find the Fastest USB Ports (USB Topology Mapper):** Automatically maps which USB ports connect **directly to your CPU** vs. through the motherboard chipset. Shows real speeds (USB 2.0 / 3.0 / 10–20 Gbps / USB4), spots USB 3.x drives stuck at USB 2.0 speeds, and warns if your gaming mouse shares a controller with a USB DAC or external SSD.
* **Fix Audio Crackles & 1% Low Stutter (IRQ Offload + Live Latency Monitor):** Move heavy GPU and network interrupts away from CPU Core 0, while watching live driver latency spikes (`nvlddmkm.sys`, `amdkmdag.sys`, `USBXHCI.sys`, `tcpip.sys`) in real time.
* **Instant Hardware & RAM Speed Check:** On startup, WinUltix prints your OS build, motherboard, CPU layout (including AMD X3D / Intel Hybrid), GPU PCIe link speed, and actual RAM speed—automatically alerting you if a BIOS reset dropped XMP/EXPO back to slow defaults.
* **Gaming & Privacy Without Breaking Windows:** Remove OneDrive, Windows Recall, Copilot AI, and 68 bloatware apps while strictly protecting Microsoft Store, WinGet, Steam, and Xbox Gaming Services. Switch to a clean 3-icon Start Menu, apply live 1:1 raw mouse input, or enable encrypted/parental DNS (DoH) in one click.

![WinUltix USB](assets/usb.png)

![WinUltix DPC](assets/dpc.png)

---

### 🧰 7 Tabs, 64 Tools — At a Glance

Buttons are color-coded for fast scanning: **Slate** = Standard Action · **Steel Blue** = Interactive Inspector · **Crimson** = Aggressive / Lockdown · **Gray** = Read-Only Audit.

| Tab | Tools | What You Can Do |
| :--- | :---: | :--- |
| 🧹 **Cleanup** | 9 | Safely wipe old graphics/device drivers, dead Windows Installer files, broken registry leftovers (with backup/restore), ghost services, shader caches, Event Logs, and Recycle Bins. |
| 🗑️ **Debloat** | 9 | Remove OneDrive, Windows Recall, Copilot AI, and up to 68 bloatware apps + unneeded optional components—plus 4 searchable tables to inspect and manage packages manually. |
| ⚡ **Tweaks** | 7 | Clean up the Taskbar and Windows 11 Start Menu (3-icon preset with full backup), disable Bing search/Widgets, stop USB power-dropouts & OLED brightness dimming, apply live 1:1 raw mouse input, and tune gaming settings. |
| ⚙️ **Services** | 6 | Apply reversible **Office (12)** or **Gaming (60)** service presets, disable telemetry tasks, and use dark, searchable replacements for Services, Task Scheduler, and Startup managers. |
| 🛡️ **Security** | 13 | Lock down USB drives (Read-Only, Block `.exe`, Full Block, Lock-Screen BadUSB guard), apply 53 privacy rules, block unwanted `.exe` files, and pick from **16 Encrypted & Parental Control DNS (DoH)** profiles (Quad9, Cloudflare, AdGuard, DNS4EU, Control D, CleanBrowsing, OpenDNS). |
| 🚑 **Integrity** | 9 | Run quick OS health checks, compress old Windows Update files (reclaim 5–15 GB), and run 1-click fixes for Windows Update, Network Stack, Print Spooler, Icon Cache, Clock Sync, WMI, and Microsoft Store / Xbox. |
| 🔧 **Hardware** | 11 | Pin background apps away from gaming cores (AMD X3D & Intel Hybrid aware), unlock hidden CPU power states with a boot-safe failsafe, create a desktop **Pre-Flight Game Mode** shortcut, tune network/NVMe/timer latency, map USB ports, profile DPC latency, and decode CPU/RAM overclocking errors (WHEA). |

![WinUltix all](assets/all.png)

![WinUltix 7](assets/7.png)
 
<details>
<summary><b>📋 Full Feature Breakdown by Tab (Click to Expand)</b></summary>

#### 🧹 1. `Cleanup` (9 Tools)
* **Orphan Sweepers:** Purge superseded `oemXX.inf` drivers (DriverStore), dead `.msi`/`.msp` installer payloads, broken registry paths (with async JSON backup/restore), and ghost 3rd-party services—with critical OS, active hardware, and print drivers locked in red.
* **Cache & System Cleaners:** Clean Windows Update/CBS, multi-profile Temp/Dumps, Browser/Discord/Steam/Spotify caches, **DirectX / NVIDIA / AMD shader caches**, Event Logs, and NTFS Recycle Bins with exact deleted vs. locked file tracking.

#### 🗑️ 2. `Debloat` (9 Tools)
* **OneDrive & 68 Bloatware Targets:** Multi-profile OneDrive removal (keeping `sfc /scannow` intact) and single-pass removal of 68 publisher-anchored UWP apps, **Windows Recall**, and **Copilot AI**, with guaranteed deprovisioning locks and an anchored Windows 11 24H2–26H2 protection whitelist (Store, WinGet, Steam, Xbox Gaming Services, Core Shell/OOBE).
* **FOD, Stubs & 4 Inspector Grids:** Strip unneeded Features on Demand (20 targets, protecting active inbox Wi-Fi/Ethernet drivers and legacy `VBSCRIPT` dependencies), clean CBS stubs and orphaned UWP frameworks, or manually manage User Appx, Provisioned Appx, FODs, and Optional Features in searchable grids.

#### ⚡ 3. `Tweaks` (7 Tools)
* **Shell & 26H2 Start Menu:** Left taskbar, clock seconds, classic context menu, no Bing search/Widgets (with live Windows 11 `UCPD.sys` filter detection), unpinned OneDrive, and a **1-click Clean 3-Icon Start Menu** with Classic Alphabetical All-Apps List and full backup/revert.
* **Power, Display & Gaming:** Disable Hibernation, HDD sleep, **USB Selective Suspend** (stops DAC/8KHz mouse drops), and OLED/IPS CABC brightness shifting. Apply **live 1:1 Raw Mouse Input** without logging out, disable MPO/GameDVR, enable HAGS/Flip Model, and tune MMCSS/VBS.

#### ⚙️ 4. `Services` (6 Tools)
* **Reversible Profiles & Telemetry Tasks:** Apply **Office (12 services)** or **Gaming (up to 60 services)** profiles (safely handling Per-User `0x40` templates and PPL-protected services) and disable 8 telemetry scheduled task branches—all 1-click reversible.
* **3 Interactive Managers:** Dark, searchable replacements for `services.msc` (with live `Start / Stop / Auto / Manual / Disabled` controls and `TrustedInstaller` unlock), Scheduled Tasks Inspector (flags broken `[GHOST]` tasks and TrustedInstaller locks), and multi-profile Deep Startup Manager.

#### 🛡️ 5. `Security` (13 Tools)
* **4-Layer USB & BadUSB Perimeter Guard:** Independently toggle USB/MTP Read-Only, USB `.exe` Execute-Deny, full USB storage blackout (`USBSTOR` + `UASPStor`), and Lock-Screen BadUSB/DMA protection.
* **Privacy, Kernel Locks & Encrypted / Parental DNS:** 53 Privacy/AppPrivacy rules, UEFI WPBT block, SvcHost consolidation, dual-layer **`SRP + scoped IFEO`** execution locks (telemetry or custom `.exe` paths), **16 Hardened & Parental Control DNS + Native DoH profiles** (Quad9, Cloudflare Standard/Security/Family, AdGuard Standard/Family, DNS4EU Protective/AdBlock/Child/Child+Ads, Control D Ads+Malware/Family, CleanBrowsing Family, OpenDNS Standard/FamilyShield, Google over IPv4/IPv6 with automatic IPv6 leak prevention), plus 8 classic Win32 Control Panel applets.

#### 🚑 6. `Integrity` (9 Tools)
* **OS Health & WinSxS Compression:** Fast `<3s` `DISM /CheckHealth` + NTFS dirty-bit audit, automated `ChkDisk + DISM + SFC` repair console with independent reboot (`3010`) vs. error tracking, and `DISM /ResetBase` to reclaim 5–15 GB of superseded update files.
* **1-Click First-Aid Suite:** Repair WMI Repository, Windows Update & `CryptSvc`, Network Stack, Print Spooler, Shell Icon/Thumbnail Cache, NTP Clock Sync, and offline-resilient **Microsoft Store / WinGet / Xbox Gaming Services**.

#### 🔧 7. `Hardware` (11 Tools)
* **CPU Affinity Lasso, CPPC & Pre-Flight Mode:** Auto-detects **AMD 3D V-Cache** and **Intel Hybrid (P + E + LP-E)** CPUs to pin background apps away from gaming cores, unlocks hidden **CPPC P-States** with a verified boot-safe Dead Man's Switch, and generates a desktop **Pre-Flight Game Mode** toggle.
* **Bus, Storage, Network & Diagnostics:** Cleanly separated into reversible **CPU, Timer, Bus & Network Tuners** (MSI & IRQ Affinity Enforcer with atomic backups, Live `Win32PrioritySeparation` Quantum Scheduler, 0.5ms TSC Timer, NVMe APST / PCIe ASPM / MMAgent, and dual-path NetAdapterCx/WDF + NDIS Network Latency Tuner) and **Read-Only Hardware Diagnostics** (USB XHCI Topology Map, 1Hz Live DPC Monitor, and 64-thread **WHEA OC Error Decoder** mapping raw `APIC IDs` to physical cores).

</details>

---

### 💾 Portable Profiles & UI Comfort

* **Export / Selective Import JSON Profiles:** Save your active Registry tweaks, Start Menu state, DNS/DoH provider, Scheduler preset, Power/Display settings, USB Guard, SRP locks, Services, Hardware locks, and Affinity Lasso list—then inspect and cherry-pick individual categories in a 2-pane preview window before importing.
* **Live Font Scaling (`[ A- ]` / `[ A+ ]`):** Scale interface typography on the fly for 1440p / 4K high-DPI displays without restarting.

---

<details>
<summary><b>🔬 Under the Hood: Architecture &amp; Win32 Internals (For Engineers)</b></summary>
* **Modular & 100% Zero-WMI:** Built across 15 modular PowerShell scripts (`Core_Runtime`, `Core_Engine`, `Core_UI`, `Core_Profiles`, `Z1`–`Z6`, and the split `Z7_Hardware`, `Z7A_PreFlight`, `Z7B_Diagnostics`, `Z7C_BusNetwork`, `Z7D_UsbClassifier`) compiled via native PowerShell AST (`Parser::ParseInput`) into a 100% 7-bit ASCII monolith. Replaces slow WMI/CIM calls and localized CLI parsing with direct `.NET` `Microsoft.Win32.Registry` access, binary `HKLM:\BCD00000000` inspection, well-known SIDs (`*S-1-5-32-544`), `GlobalMemoryStatusEx`, `QueryFullProcessImageNameW`, `FSCTL_IS_VOLUME_DIRTY`, and `GetSystemFirmwareTable('RSMB')` (SMBIOS Type 17 SPD decoding).
* **Zero Silent Fails, Dedicated STA Console & Deterministic Resource Hygiene:** Every system-modifying call routes through unified audit wrappers (`Set-UltixRegValue`, `Remove-UltixRegItem`, `Invoke-UltixExe`, `Invoke-UltixStep`, `Set-ProtectedServiceStart`, `Stop-UltixService`, `Stop-UltixProcess`) streaming lock-free via `ConcurrentQueue` into a dedicated STA WinForms Expert Console (zero `AllocConsole`, native `uxtheme.dll` dark scrollbars). Non-terminating Runspace errors, real exit codes, and `3010` reboot flags surface cleanly, with deterministic `.Dispose()` / `FinalReleaseComObject()` cleanup for all GDI `HFONT`, COM, `RegistryKey`, `ServiceController`, and `Process` handles.
* **Native `CfgMgr32`, USB IOCTL & Dual-Path NIC Power Management:** Walks the PnP tree (`CM_Locate_DevNodeW`, `CM_Get_Parent`, `CM_Get_Child`, `CM_Get_DevNode_Status`), queries `IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2` (`UsbSuperSpeedPlus`) and `DEVPKEY_Device_BusReportedDeviceDesc` directly from `USBHUB3.sys`, and auto-detects modern **NetAdapterCx/WDF** (`IdleInWorkingState`) vs. legacy **NDIS 6.x** (`PnPCapabilities`) power management paths.
* **Lock-Free Atomic Kernel ETW Profiler:** Runs a live `StartTraceW` / `ProcessTrace` session (`[WinUltix.DpcDriverProfiler]`) backed by immutable `Volatile` session snapshots, resolving ISR/DPC pointers against `NtQuerySystemInformation(SystemModuleInformation)` with atomic `Interlocked` counters.
* **Targeted Privilege Escalation & Live SCM Sync:** Acquires `SeTakeOwnershipPrivilege` / `SeRestorePrivilege` strictly on targeted `TrustedInstaller` registry keys and live SCM service object DACLs (`SetServiceObjectSecurity`) without token impersonation, updates and cleans live `services.exe` state via `ChangeServiceConfigW`, verified `StartServiceW`, and native `DeleteService` (with recursive registry ACL fallback), rebuilds `start2.bin` via COM `IApplicationActivationManager`, and pairs Safer API policies with scoped `FilterFullPath` (`UseFilter = 1`) IFEO filters.

</details>

---

### 🛡️ Antivirus False Positives & Transparency

Because WinUltix is unsigned, requests Administrator rights, and modifies system registry keys, hardware power states, and OS services, heuristic antivirus scanners can occasionally flag the compiled `.exe`:
* **100% Open Source & Clean Hygiene:** Every single line is readable in `/src/Modules` (with zero obfuscation, zero `AllocConsole` hooks, and zero unnecessary `-WindowStyle Hidden` flags). You can audit the code, run directly from memory (`irm ... | iex`), inspect every executed command live with **`[ Expert: ON ]`**, or compile your own `.exe` using `Compile-WinUltix.ps1` (which includes an automatic post-build Windows Defender `MpCmdRun.exe` check).

---

### ⚖️ License & Support

* Licensed under the **MIT License** (*provided "AS IS"—creating a System Restore Point before heavy OS or hardware changes is always recommended*).
* WinUltix is—and will always be—100% free, open-source, and ad-free. If it saved you time or smoothed out your frametimes, you can buy me a coffee:

👉 **[https://buymeacoffee.com/firever](https://buymeacoffee.com/firever)**