# Active Defense & Cryptographic Integrity Subsystem (`security/`)

Provides offensive defense against surveillance capitalism, predatory app monetization, and supply chain tampering.

## Subdirectories

- [`vault/`](file:///home/user/libredroid-os/application/security/vault): Hardware TPM 2.0 PCR sealing and seL4 microkernel credential vault.
- [`telemetry-poison/`](file:///home/user/libredroid-os/application/security/telemetry-poison): Intercepts outbound tracking beacons (Google Analytics, Firebase, Meta Graph, AppsFlyer) and injects realistic randomized synthetic entropy to corrupt surveillance graphs.
- [`anti-predatory/`](file:///home/user/libredroid-os/application/security/anti-predatory): Dynamic UI filter that detects dark patterns, fake countdown timers, loot-box gacha mechanics, and deceptive auto-renewing subscriptions at the presentation layer.
