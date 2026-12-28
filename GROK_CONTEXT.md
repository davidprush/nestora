# GROK_CONTEXT — Nestora

> Concise, public-safe technical orientation for Grok Bot and other AI coding agents evaluating or extending Nestora.

## 1. Project Identity

- **Name:** Nestora (`app.nestora.Nestora`)
- **Current Release:** `v2.0.0` (build `2`)
- **Platform:** Native macOS 15+ on Apple Silicon (`arm64`)
- **Language & Frameworks:** Swift 6.2 (`swiftLanguageModes: [.v5]`), SwiftUI, AppKit, Vision, PDFKit, SQLite3, zlib. **Zero third-party SwiftPM dependencies.**
- **Purpose:** Local-first macOS file organizer, 3-stage duplicate finder, 13-strategy rule ranker, and native 2D/3D folder graph tool with guarded SHA-256 dry-run/apply/undo workflows.

## 2. Target & Module Architecture

Defined in `Package.swift`:

| Target | Kind | Role |
| :--- | :--- | :--- |
| `CSystem` | C Library | Thin shim linking system `sqlite3` and `z`. |
| `NestoraCore` | Library | Headless `Scan`, `Organise`, `Rules`, `Review` (including `DeepScan`), `Safety`, `Tidy`, `Graph`, `Models`, and `Support`. No SwiftUI imports. |
| `NestoraUI` | Library | 6-tab SwiftUI workspace (*Organize*, *Explore*, *Dedupe & Clean*, *Rules & Watch*, *AI & Budgets*, *System*), 2D/3D graph views, and Review Sheet. |
| `NestoraApp` | Executable | Thin macOS app entry point supporting `open -n Nestora.app --args FOLDER`. |
| `nestoractl` | Executable | Headless CLI helper for scripting, permanent-delete guardrails, and parity testing. |
| `NestoraTests` / `NestoraUITests` | Test Targets | Core logic, safety rail, and UI verification suites (plus `Tests/parity/` 339-case parity harness). |

## 3. Data Paths & Privacy Boundaries

- **Local State:** `~/Library/Application Support/Nestora/` (SQLite content-hash & AI cache, pre-move undo journals).
- **Preferences:** `~/Library/Preferences/app.nestora.Nestora.plist`.
- **Network Boundary:** Strictly offline by default. Optional local model server connections are restricted to loopback (`127.0.0.1`) or user-configured local network servers; cloud AI APIs are refused.
- **Secret Shield:** Hard blocklist excludes `.env`, `.pem`, `.key`, and `id_ed25519` from any model excerpt.

## 4. Build, Test & Packaging Commands

```zsh
# Debug build & full test suite
swift build
swift test

# Release build & DMG packaging
swift build -c release
./scripts/build_dmg.sh
```

## 5. Visual & Design Lock

- 6-tab dead-center glass tab bar with System Light/Dark blurred-transparency chrome and compact status bar.
- Keep `docs/screenshots/` curated to `1` Retina hero + `4–6` Light/Dark views using synthetic *Sample Archive* fixtures only.

## 6. Explicit Non-Goals

- No cloud AI APIs, telemetry, or automatic model downloads.
- No unreviewed file moves or GUI permanent deletion.
- No Python runtime or embedded web views.
