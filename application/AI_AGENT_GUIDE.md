# Sovereign Application Platform (SAP / "AP") — Comprehensive AI Agent Architectural Guide

> **Target Audience:** Autonomous AI Agents, LLM Code Assistants, Automated Auditing Systems, and Core Systems Engineers.  
> **Repository Subsystem:** [`application/`](file:///home/alpha/fkgugal/application)  
> **Status:** Canonical Living Specification (v1.0.0-sovereign)  
> **Primary Languages:** Rust (2021 Edition), C (C11/POSIX.1-2008), Cap'n Proto, Shell  

---

## 1. Executive Mission & Nomenclature

### 1.1 What is "AP" / "SAP"?
In this repository, **"AP"** refers to the **Sovereign Application Platform (SAP)** located in [`application/`](file:///home/alpha/fkgugal/application). It is an independent, non-monopolistic, capability-secured application runtime and platform designed to fully supersede legacy Android (AOSP + ART + Google Mobile Services) for the 2026–2040+ computing era.

### 1.2 Core Architectural Axioms
1. **Zero Ambient Authority (Pure Object Capabilities):** Processes possess zero baseline privileges. Access to any system resource (camera, microphone, filesystem, network socket, sensor) requires holding an unforgeable, cryptographically signed capability token (`CapHandle`).
2. **Local-First Sovereign AI:** High-level user intent, semantic search, vector context indexing, and speech recognition execute 100% on-device via local NPU/GPU hardware acceleration. Zero neural telemetry egress is allowed.
3. **Triple-Layer Confinement:** Every unprivileged application is sandboxed via Linux namespaces (7 layers), cgroups v2 resource ceilings, Seccomp-BPF dynamic syscall filters, and Landlock LSM filesystem boundary enforcement.
4. **Active Defense & Telemetry Neutralization:** Outbound surveillance beacons (Firebase, Meta Graph, AppsFlyer) are intercepted and poisoned with randomized high-entropy synthetic data. Sensor denials yield synthetic dummy streams (pitch-black video, white noise, coordinate jitter) rather than crashes.
5. **Universal Fluid Convergence:** A single, sub-30MB Rust Wayland compositor seamlessly shifts layout across Handsets, Foldables, Tablets, and Workstation Desktop docks without session restarts.
6. **Deterministic Bit-for-Bit Packaging:** Applications are distributed as `.sap` (Sovereign Application Package) bundles featuring timestamp normalization, SPDX SBOMs, and post-quantum multisignatures.

---

## 2. High-Level System Architecture

```
┌────────────────────────────────────────────────────────────────────────────────────────┐
│                              USER APPLICATION RUNTIME LAYER                            │
│  Native Rust/C Binaries (.sap)  │  Modular WASI/Wasm  │  Quarantined Android (Waydroid) │
└───────────────────────────────────────────┬────────────────────────────────────────────┘
                                            │ Cap'n Proto RPC (Domain Sockets + SO_PEERCRED)
                                            │ High-Bandwidth SHM Ring Buffers (Zero-Copy)
┌───────────────────────────────────────────▼────────────────────────────────────────────┐
│                        CORE APPLICATION RUNTIME (`core/`)                              │
│  ┌──────────────────────┐  ┌──────────────────────┐  ┌───────────────────────────────┐ │
│  │ Capability Engine    │  │ Lifecycle Supervisor │  │ Multi-Tier Sandbox            │ │
│  │ - 256-bit CapHandle  │  │ - Created / Active   │  │ - Landlock LSM FS Sandbox     │ │
│  │ - Ephemeral Leases   │  │ - Frozen (0% CPU)    │  │ - Seccomp-BPF Syscall Filter  │ │
│  │ - Monotonic Atten.   │  │ - PSI OOM Prevention │  │ - cgroups v2 Memory/CPU Caps  │ │
│  └──────────────────────┘  └──────────────────────┘  └───────────────────────────────┘ │
└───────────────────────────────────────────┬────────────────────────────────────────────┘
                                            │
┌───────────────────────────────────────────▼────────────────────────────────────────────┐
│                     SOVEREIGN LOCAL AI SUBSYSTEM (`ai/`)                               │
│  ┌──────────────────────┐  ┌──────────────────────┐  ┌───────────────────────────────┐ │
│  │ Hardware NPU HAL     │  │ Quantized SLM Runner │  │ Encrypted Vector Context      │ │
│  │ - Qualcomm QNN       │  │ - INT4/INT8 GGUF     │  │ - Local RAG Memory            │ │
│  │ - MediaTek NeuroPilot│  │ - 1B–8B Parameter    │  │ - TPM 2.0 PCR-Sealed Keys     │ │
│  │ - Vulkan Compute     │  │ - <15ms First Token  │  │ - Zero Cloud Transmission     │ │
│  └──────────────────────┘  └──────────────────────┘  └───────────────────────────────┘ │
│  Intent-to-Capability Compiler (`intent/`)  │  Confidential Prompt Shield (`privacy-shield/`) │
└───────────────────────────────────────────┬────────────────────────────────────────────┘
                                            │
┌───────────────────────────────────────────▼────────────────────────────────────────────┐
│                     CONVERGED WAYLAND SHELL (`shell/`)                                 │
│  ┌──────────────────────┐  ┌──────────────────────┐  ┌───────────────────────────────┐ │
│  │ Wayland Compositor   │  │ Convergence Engine   │  │ Isolated Layer OSK            │ │
│  │ - Direct KMS/DRM     │  │ - Handset / Foldable │  │ - Isolated Memory Mapping     │ │
│  │ - 120Hz VRR Sync     │  │ - Tablet / Desktop   │  │ - Anti-Keylogger Protection   │ │
│  └──────────────────────┘  └──────────────────────┘  └───────────────────────────────┘ │
│  System UI (`system-ui/`): Status Bar, Domain Isolation Badges, Biometric Lockscreen   │
└───────────────────────────────────────────┬────────────────────────────────────────────┘
                                            │
┌───────────────────────────────────────────▼────────────────────────────────────────────┐
│                     SOVEREIGN SYSTEM SERVICES (`services/`)                            │
│  Telephony (VoLTE/VoNR)  │  Audio (PipeWire/UCM2)  │  Camera (libcamera/privacy dummy)  │
│  Sensors (Linux IIO)     │  Connectivity (Tor/VPN) │  Power (S0ix / Wake-Locks)        │
│  Storage (fscrypt Vault) │  Identity (Passkeys/DID)│  Push (UnifiedPush/P2P Matrix)    │
└───────────────────────────────────────────┬────────────────────────────────────────────┘
                                            │
┌───────────────────────────────────────────▼────────────────────────────────────────────┐
│                     ACTIVE DEFENSE & SECURITY MATRIX (`security/`)                     │
│  TPM 2.0 Hardware Vault  │  Telemetry Poisoning Engine  │  Anti-Predatory UI Shield    │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

---

## 3. Subsystem Breakdown & Directory Map

| Directory | Subsystem Name | Key Tech Stack | Primary Responsibilities |
| :--- | :--- | :--- | :--- |
| [`core/`](file:///home/alpha/fkgugal/application/core) | **Core Runtime** | Rust, C, Landlock, Seccomp, cgroups v2 | Replaces Android Runtime (ART) and Zygote. Enforces process capability checks, manages application lifecycle, freezes background apps to 0% CPU, and enforces Landlock/Seccomp boundaries. |
| [`ipc/`](file:///home/alpha/fkgugal/application/ipc) | **Typed Capability IPC** | Cap'n Proto, Rust, POSIX SHM | Replaces Android Binder. Implements typed RPC over Unix domain sockets with peer credentials and lock-free zero-copy ring buffers for media/tensor streaming. |
| [`ai/`](file:///home/alpha/fkgugal/application/ai) | **Sovereign Local AI** | C, Rust, Vulkan Compute, GGUF/SAFE | On-device SLM execution (1B–8B models), hardware NPU abstraction layer, TPM-encrypted episodic memory (local RAG), and intent-to-capability compilation. |
| [`shell/`](file:///home/alpha/fkgugal/application/shell) | **Converged Shell** | Rust, Wayland Protocols, KMS/DRM | Replaces Android SurfaceFlinger/SystemUI. Direct KMS/DRM compositor supporting dynamic form-factor convergence (handset, foldable, tablet, desktop) and isolated on-screen keyboard. |
| [`services/`](file:///home/alpha/fkgugal/application/services) | **System Services** | C, Rust, Linux Drivers | Hardware service daemons: Telephony (ModemManager/QMI), Audio (PipeWire/UCM2), Camera (libcamera), Sensors (IIO), Storage (fscrypt), Power (S0ix). |
| [`packaging/`](file:///home/alpha/fkgugal/application/packaging) | **Packaging (.sap)** | C, Rust, zstd, Ed25519, SPDX | Replaces Android APK format. Tools for building deterministic `.sap` packages, verifying signatures, generating SBOMs, and performing atomic dm-verity installations. |
| [`security/`](file:///home/alpha/fkgugal/application/security) | **Active Defense** | Rust, C, TPM 2.0, nftables | Defense-in-depth: TPM 2.0 PCR sealing, telemetry poisoning engine (synthetic tracker noise generation), and anti-predatory dark pattern defusal. |
| [`compat/`](file:///home/alpha/fkgugal/application/compat) | **Compatibility Tiers**| Waydroid, FEX-Emu, Bubblewrap | Runs legacy Android APKs (Waydroid AOSP container + microG), x86_64 desktop POSIX apps, and ARM64-to-x86_64 translated binaries. |
| [`sdk/`](file:///home/alpha/fkgugal/application/sdk) | **Developer SDK** | Rust (`sapp` CLI), C, Templates | CLI toolchain (`sapp create`, `build`, `sign`, `verify`, `run`), starter templates (`rust-native`, `wasm-modular`), and automated test harness. |
| [`targets/`](file:///home/alpha/fkgugal/application/targets) | **Silicon Profiles** | JSON Target Specs | Production hardware definition profiles: `x86_64-uefi`, `arm64-pinephone-pro`, `arm64-mnt-reform`, `arm64-rpi5`. |

---

## 4. Object-Capability Security Protocol (`CapHandle`)

### 4.1 Token Structure
Defined in [`application/ipc/schemas/capability.capnp`](file:///home/alpha/fkgugal/application/ipc/schemas/capability.capnp) and [`application/core/capability/csrc/sap_capability.h`](file:///home/alpha/fkgugal/application/core/capability/csrc/sap_capability.h):

```c
typedef struct {
    uint8_t id[32];                     // Cryptographically random 256-bit unforgeable token
    char resource_id[128];              // Canonical URI (e.g. "sap://camera/front", "sap://fs/vault")
    char issuer[64];                    // Authority domain (e.g. "sap.authority.root")
    char recipient[64];                 // Authenticated app ID (e.g. "org.sovereign.camera")
    uint32_t permissions;              // Permission bitmask (READ=1, WRITE=2, EXEC=4, LEASE=8, HW=16)
    uint64_t issued_at_ns;              // Monotonic timestamp of issuance
    uint64_t expires_at_ns;             // Monotonic timestamp of expiration (0 = persistent)
    uint8_t auth_signature[32];         // Ed25519 signature by the authority
} sap_cap_handle_t;
```

### 4.2 Security Invariants for AI Agents
1. **No Ambient Permissions:** Never create or approve an API that provides system state without requiring a valid `CapHandle` or peer credential verification.
2. **Monotonic Attenuation:** A process holding a handle may spawn a child with equal or subset permissions, but can *never* expand permissions (`child.permissions = parent.permissions & requested`).
3. **Time-Bounded Leases:** High-sensitivity hardware (camera frames, mic audio, GPS fixes) MUST use ephemeral leases (`duration_ns <= 10,000,000,000` / 10s max). The router automatically revokes expired leases.
4. **Hardware User Intent Gate:** Granting an ephemeral lease requires cryptographic proof of user intent (touch event coordinate match, physical button press, or biometric verification).

---

## 5. High-Throughput IPC Architecture

Android's `Binder` relies on synchronous character-device kernel round-trips that introduce heavy context switching. SAP implements a dual-path IPC:

### 5.1 Control Plane (Cap'n Proto RPC)
- **Transport:** Unix domain stream sockets (`AF_UNIX`).
- **Authentication:** In-kernel peer credential verification (`SO_PEERCRED` / `getpeereid`) validating UID/GID/PID at socket handshake.
- **Serialization:** Zero serialization overhead; in-memory struct layouts map directly to wire format.
- **Schemas:** 12 authoritative interfaces located in [`application/ipc/schemas/`](file:///home/alpha/fkgugal/application/ipc/schemas):
  - `capability.capnp`, `lifecycle.capnp`, `ai.capnp`, `audio.capnp`, `camera.capnp`, `sensors.capnp`, `display.capnp`, `telephony.capnp`, `connectivity.capnp`, `storage.capnp`, `identity.capnp`, `notification.capnp`.

### 5.2 Data Plane (Zero-Copy Shared Ring Buffers)
- **Transport:** Memory-mapped POSIX shared memory (`shm_open`, `mmap`) ring buffers (`ipc/transport/src/ring_buffer.rs`).
- **Synchronization:** Lock-free atomic head and tail cursors (`AtomicU64`).
- **Use Cases:** Raw camera ISP frames, PipeWire audio buffers, Wayland DRM subsurfaces, local AI tensor weights.

---

## 6. Sovereign Local Intelligence Engine (`ai/`)

The local AI subsystem enables private on-device intelligence without cloud dependency:

1. **Hardware NPU HAL (`ai/npu-hal/`):**
   - Direct C interface: [`npu_hal.h`](file:///home/alpha/fkgugal/application/ai/npu-hal/include/npu_hal.h).
   - Backends: Qualcomm QNN (Hexagon NPU), MediaTek NeuroPilot, Apple ANE (via Darwin bridge), Vulkan Compute Tensors, and optimized CPU SIMD fallback.
2. **Quantized Model Runner (`ai/inference/`):**
   - Runs INT4/INT8 GGUF and SafeTensors models locally.
   - Target parameter size: 1B–8B parameters (e.g. Phi-4-mini, Llama-3.2-1B/3B, Gemma-2-2B).
   - Performance baseline: <15ms time-to-first-token on mobile silicon.
3. **Encrypted Episodic Memory (`ai/context/`):**
   - On-device vector store (local RAG) indexing user documents, contacts, and preferences.
   - Encryption: Sealed against TPM 2.0 PCR state 7 (secure boot integrity).
4. **Intent-to-Capability Compiler (`ai/intent/`):**
   - Translates natural language commands ("take a photo of the receipt") directly into verified Cap'n Proto capability invocations without arbitrary execution.
5. **Confidential Prompt Privacy Shield (`ai/privacy-shield/`):**
   - Real-time zero-latency regex/heuristic scanner that detects and strips credit card numbers, passwords, SSH keys, and seed phrases before inputs hit the inference runner.

---

## 7. Package Format & Supply Chain Specification (`.sap`)

Applications are distributed in the `.sap` format specified in [`application/packaging/spec/SPEC.md`](file:///home/alpha/fkgugal/application/packaging/spec/SPEC.md):

### 7.1 Binary Archive Layout
```
org.sovereign.app.sap (zstd-compressed POSIX tar archive)
├── sap.manifest.json          # Identity, capability requests, Landlock policy
├── sap.manifest.json.sig      # Ed25519 / Dilithium cryptographic multisignature
├── sbom.spdx.json             # Bit-for-bit reproducible SPDX Software Bill of Materials
├── bin/
│   ├── app-x86_64             # Musl/statically linked Linux ELF executable
│   ├── app-aarch64            # ARM64 Linux ELF executable
│   └── app-riscv64            # RISC-V Linux ELF executable
├── wasm/
│   └── app.wasm               # Architecture-agnostic WASI component
├── assets/
│   ├── icon.svg               # Vector app icon
│   └── locales/               # Translated message catalogs
└── security/
    └── landlock-rules.json    # Explicit directory read/write sandbox rules
```

### 7.2 Verification & Installation Flow
1. **Extraction Inspection:** `packaging/verifier` reads `sap.manifest.json` and verifies the digital signature block before unpacking.
2. **SBOM & Hash Check:** SHA-256 hashes of all binaries and assets are matched against `sbom.spdx.json`.
3. **dm-verity Mount:** The verified bundle is mounted as a read-only cryptographic loop device (`/apps/<app_id>`) backed by `dm-verity`.
4. **Dual-Slot A/B Rollback:** Updates are staged to alternate slots with automatic fallback if the application crashes during its initial lifecycle activation.

---

## 8. Build, Test & Lint Command Playbook

The entire platform is unified by [`application/Makefile`](file:///home/alpha/fkgugal/application/Makefile) and Cargo workspace [`application/Cargo.toml`](file:///home/alpha/fkgugal/application/Cargo.toml):

```bash
# Navigate to platform root
cd /home/alpha/fkgugal/application

# 1. Full compilation of all native C and Rust crates:
make all

# 2. Execute unit tests, benchmark invariants, and capability verifiers:
make test

# 3. Security and code quality linters:
make lint

# 4. Build and package the reference sovereign application demo:
make sap-demo

# 5. Clean build artifacts:
make clean
```

### Developer CLI Tooling (`sapp`)
The developer SDK provides the [`sapp`](file:///home/alpha/fkgugal/application/sdk/cli) utility:
```bash
# Scaffold a new sovereign app from template:
sapp create org.sovereign.notes --template rust-native

# Build reproducible binary and generate SPDX SBOM:
sapp build

# Sign package with developer Ed25519 key:
sapp sign --key /path/to/dev.key

# Verify package integrity and schema invariants:
sapp verify ./org.sovereign.notes.sap

# Execute inside a localized Landlock/Seccomp test sandbox:
sapp run
```

---

## 9. Rules of Engagement for AI Agents Modifying SAP

When editing, refactoring, or generating code within [`application/`](file:///home/alpha/fkgugal/application), AI agents MUST adhere to these strict constraints:

1. **Never introduce ambient authority:** Never allow a service to accept unauthenticated requests or perform privileged system calls without verifying a `CapHandle` or peer UID.
2. **Maintain deterministic bit-reproducibility:** Any packaging or asset generation must normalize timestamps to `1767225600` (2026-01-01T00:00:00Z) and file ownership to UID/GID `0`.
3. **No cloud-dependent telemetry:** Do not introduce external HTTP client calls for logging, analytics, or model inference. All intelligence must run through `ai/npu-hal` and `ai/inference`.
4. **Zero-copy for media streams:** High-bandwidth data (video, audio, display, tensors) must use shared memory (`ipc/transport/src/ring_buffer.rs`) rather than socket payload copying.
5. **Enforce 0% CPU background freeze:** Ensure any lifecycle management logic properly transitions background applications to the `Frozen` state via cgroup freezer or `SIGSTOP`.
6. **Preserve dummy sensor fallbacks:** When camera, audio, or location capabilities are denied or locked, always route to synthetic dummy feeds (`services/camera`, `security/telemetry-poison`) rather than returning unhandled errors that break client app execution.

---
*Generated for Autonomous AI Engineering Agents operating on LibreDroid OS / Sovereign Application Platform.*
