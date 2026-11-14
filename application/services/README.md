# Sovereign System Services (`services/`)

System services expose hardware capabilities to sandboxed applications through Cap'n Proto typed IPC. Every service runs as an independent unprivileged user process in its own namespace and domain.

## Services Catalog

- [`telephony/`](file:///home/user/libredroid-os/application/services/telephony): VoLTE / VoNR cellular calling and SMS engine backed by ModemManager / QMI.
- [`audio/`](file:///home/user/libredroid-os/application/services/audio): PipeWire / ALSA UCM2 hardware audio routing and stream isolation.
- [`camera/`](file:///home/user/libredroid-os/application/services/camera): Libcamera ISP interface with synthetic privacy dummy injection.
- [`sensors/`](file:///home/user/libredroid-os/application/services/sensors): Linux IIO hardware sensor bus reader.
- [`connectivity/`](file:///home/user/libredroid-os/application/services/connectivity): Per-app network policy engine (Tor-only, WireGuard, default-deny nftables).
- [`power/`](file:///home/user/libredroid-os/application/services/power): S0ix deep sleep governor and mobile wake-lock manager.
- [`storage/`](file:///home/user/libredroid-os/application/services/storage): Per-app `fscrypt` encrypted vaults and CRDT local synchronization.
- [`identity/`](file:///home/user/libredroid-os/application/services/identity): W3C DID, hardware passkey manager, and TPM 2.0 key derivation.
- [`notifications/`](file:///home/user/libredroid-os/application/services/notifications): Decentralized push notification dispatcher (UnifiedPush / Matrix).
