# Bolt Downloader (`com.vntm.bolt`)

Strict **iOS 17.0+** TrollStore-ready download manager, native `libtorrent` client, and AdGuard browser with a custom **Multi-Theme Studio** UI.

## Features

- **Multi-Theme Studio:** Live-switchable `AMOLED Midnight`, `Frosted Nord`, `Cyber Neon`, and `Amber Terminal` themes (synchronized with the Share Extension).
- **Dual-Radio Boost (`Wi-Fi + Cellular`):** Concurrent byte-range HTTP/HTTPS downloading splitting ranges across `URLSession` (`allowsCellularAccess = false` for Wi-Fi) and `NWConnection` (`requiredInterfaceType = .cellular`), with live chunk grid telemetry, `MB/s` ↔ `Mbps` unit toggle, `1–5` concurrent HTTP slots, fast-resume boundary spot checks, and expired-link URL replacement without losing saved chunks.
- **Native `libtorrent 2.0.11` (`OpenSSL 3.0.15`):** Static C++/Obj-C++ bridge supporting `magnet:` links and `.torrent` files, DHT/LSD/uTP, selective per-file priorities, live peer/seed stats, and fast-resume checkpoints—queued without pausing active transfers.
- **AdGuard Browser:** Multi-tab `WKWebView` with compiled `WKContentRuleList` ad/tracker/popup blocking (`Resources/adguard-rules.json`), tab persistence, and automatic download/magnet interception.
- **Share Extension (`com.vntm.bolt.ShareExtension`):** Accepts HTTP URLs, magnet links, and `.torrent` files from Safari or any app via App Group `group.com.vntm.bolt`.
- **APFS Vault, SHA-256 & USB-C Export:** Stages files on internal APFS storage, verifies constant-memory streaming SHA-256 digests, previews via QuickLook, and exports sequentially in `4 MiB` blocks to security-scoped USB-C drives / Files folders.

## Built Specifically for iOS 17.0 + TrollStore

- All targets (`BoltDownloader`, `BoltShareExtension`) explicitly target `IPHONEOS_DEPLOYMENT_TARGET = 17.0`.
- `libtorrent` and `OpenSSL` are statically linked (`minos = 14.0`), avoiding dynamic `.framework` `minos` mismatches.
- `-weak_framework SwiftUICore` is passed in `OTHER_LDFLAGS`, preventing iOS 17 `dyld` launch crashes when built on Xcode 16+.
- `ldid` embeds `group.com.vntm.bolt` entitlements into both binaries for TrollStore CoreTrust installation.

## Building the `.ipa` via GitHub Actions

1. Push this directory to a GitHub repository.
2. Open the **Actions** tab → **Build Bolt Downloader IPA (iOS 17 TrollStore)** → **Run workflow** (or push to `main` / tag `v1.0.0`).
3. Download the `BoltDownloader-iOS17-TrollStore-IPA` artifact (`.ipa` + `.sha256`).
4. Install `BoltDownloader-v1.0.0-ios17-trollstore.ipa` in **TrollStore** on iOS 17.0+.
