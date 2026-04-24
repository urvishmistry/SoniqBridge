# SoniqBridge

A macOS menubar app that mirrors Apple Music.app playback to Sonos speakers **natively** — not via AirPlay. This preserves Dolby Atmos and keeps Sonos's own queue, grouping, and volume controls intact.

## Why

AirPlay to Sonos works, but it bypasses Sonos's native Apple Music integration. Native playback gets Dolby Atmos decoding on supported hardware (e.g. ERA 300), works with Sonos groups, and doesn't tie up your Mac's audio output.

## How It Works

SoniqBridge watches Music.app for playback changes, resolves the Apple Music catalog ID for the current track, then sends a UPnP command directly to the target Sonos device telling it to play that track through its own Apple Music account.

```
  Music.app                  SoniqBridge (macOS)                 Sonos ERA 300
  ─────────                  ───────────────────                 ─────────────

  ┌─────────┐  NSDistributed    ┌──────────────┐
  │ Playing │ ─Notification──▶  │ MusicMonitor │
  │ "Track" │                   └──────┬───────┘
  └─────────┘                          │ track name, artist, PersistentID
                                        ▼
                                ┌──────────────┐   iTunes Search API
                                │   AppState   │ ──────────────────────▶ Apple
                                │              │ ◀─────────────────────  Servers
                                └──────┬───────┘   catalogID (e.g. 1128764886)
                                        │
                                        ▼
                               ┌─────────────────────┐
                               │ BridgeCoordinator   │
                               │                     │
                               │ loadTask?.cancel()  │ ← cancels previous sn
                               │ new Task { scan }   │   scan if track changes
                               └──────────┬──────────┘
                                          │
                               ┌──────────▼──────────┐
                               │  LocalSonosAPI      │
                               │  SonosUPnPClient    │
                               └──────────┬──────────┘
                                          │ HTTP/UPnP to 192.168.x.x:1400
                                          │
         ┌────────────────────────────────┼────────────────────────────────────┐
         │                   FIRST RUN    │                  SUBSEQUENT RUNS   │
         │                               │                                     │
         │  sn scan (0 → N)              │   Strategy 1 (instant)             │
         │  ┌─────────────────────┐      │   ┌───────────────────────────┐    │
         │  │ SetAVTransportURI   │      │   │ SetAVTransportURI         │    │
         │  │  song%3a{id}.unknown│ ──▶  │   │  song%3a{id}.unknown      │    │
         │  │  ?sid=204&flags=0   │      │   │  ?sid=204&flags=0&sn=0   │    │
         │  │  &sn={slot}         │      │   └────────────┬──────────────┘    │
         │  └─────────┬───────────┘      │                │ Play              │
         │            │ Play             │                ▼                   │
         │            ▼                  │   ┌────────────────────────────┐   │
         │  GetTransportInfo ──────────▶ │   │  Sonos looks up sn in     │   │
         │  TRANSITIONING → PLAYING ✓   │   │  internal account store    │   │
         │  Cache sn                    │   │  → Apple Music credential  │   │
         │                               │   └────────────┬───────────────┘   │
         └───────────────────────────────┴────────────────┼───────────────────┘
                                                          │
                                                          ▼
                                               ┌─────────────────────┐
                                               │   Apple Music CDN   │
                                               │  (streams natively) │
                                               └─────────┬───────────┘
                                                         │ Dolby Atmos AAC
                                                         ▼
                                               ┌─────────────────────┐
                                               │   Sonos ERA 300     │
                                               │   hardware decoder  │
                                               │   Dolby Atmos       │
                                               └─────────────────────┘
```

### Key concepts

| Term | Meaning |
|------|---------|
| `sn` | Apple Music account slot in Sonos's internal store. Varies per device. |
| `sid=204` | Apple Music's service ID in the Sonos ecosystem. |
| `song%3a{id}.unknown` | URI format the Sonos app uses for Apple Music tracks on S2 firmware. `flags=0`, no SA_RINCON token. |
| S2 firmware | Sonos platform running on ERA-series hardware (firmware 94+). ContentDirectory Search (UPnP) is not supported; account auth is handled internally via `sn`. |

### Account slot discovery (first run)

Sonos doesn't expose which `sn` slot corresponds to the linked Apple Music account via any local API on S2 firmware (`/status/accounts` returns empty). On first use, SoniqBridge scans slots 0–15, tries each one, and uses `GetTransportInfo` to confirm whether Sonos actually started playing (`TRANSITIONING → PLAYING`). The correct slot is cached in UserDefaults and reused on every subsequent track change.

## Requirements

- macOS 13+
- Sonos S2 system with Apple Music linked in the Sonos app
- Apple Music subscription

## Building

```bash
# Build, bundle, sign (ad-hoc), and launch
make run

# Development build (unsigned, runs directly)
make dev
```

## Project Structure

```
Sources/SoniqBridge/
├── App/
│   ├── AppState.swift              Central observable state
│   ├── AppDelegate.swift
│   └── SoniqBridgeApp.swift        SwiftUI entry point / menubar setup
├── Models/
│   ├── MusicTrack.swift
│   ├── SonosDevice.swift
│   ├── BridgeStatus.swift
│   └── OAuthToken.swift
├── Services/
│   ├── API/
│   │   ├── SonosAPI.swift          Protocol: play, pause, next, prev, searchAndPlay
│   │   ├── LocalSonosAPI.swift     UPnP/SOAP implementation (LAN, primary)
│   │   └── CloudSonosAPI.swift     Sonos Cloud API v2 (fallback, optional)
│   ├── SonosBridgeCoordinator.swift  Translates Music.app state → Sonos commands
│   ├── SonosDiscoveryService.swift   SSDP device discovery
│   ├── MusicObserver.swift           NSDistributedNotificationCenter watcher
│   ├── MusicKitBridge.swift
│   ├── AppleScriptBridge.swift
│   └── OAuth2Service.swift
├── Utilities/
│   └── Persistence.swift           UserDefaults wrappers (sn cache, settings)
└── Views/                          SwiftUI menubar UI
```

## Technical Notes

### Why not AirPlay?

AirPlay routing through Sonos works but is treated as a generic audio stream — Sonos can't apply its own Apple Music integration (no track metadata, no Atmos decoding, no native queue).

### Why not the Sonos Cloud API?

The Cloud API (`api.ws.sonos.com`) supports play/pause/skip but doesn't support `searchAndPlay` for Apple Music — there's no endpoint to tell Sonos to play a specific Apple Music track. Local UPnP is the only path.

### Why does the URI format matter?

On S2 firmware, Sonos validates the URI scheme before attempting authentication:

- `track%3A{id}.mp4?sid=204&flags=8232` — S1-era format, causes immediate STOPPED
- `song%3a{id}.unknown?sid=204&flags=0&sn=N` — S2 format used by the Sonos app itself, triggers native Apple Music auth

The `sn` parameter tells Sonos which account credential to use from its internal store. No SA_RINCON token or DIDL `<desc>` element is needed on S2.

### ContentDirectory on S2

On ERA 300 firmware 94.1:
- `ContentDirectory#Search` → UPnP 401 (action not implemented)
- `ContentDirectory#Browse` on `S:204` → UPnP 701 (container not found)

SoniqBridge detects this on first run and skips ContentDirectory on all subsequent track changes, going straight to the direct URI path.
