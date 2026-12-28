# Nestora

> **A native macOS Apple Silicon local-first file organizer, duplicate finder, and 2D/3D folder graph tool with deterministic dry-run plans, SHA-256 journaling, and full undo.**

![Version](https://img.shields.io/github/v/release/davidprush/nestora?label=version)
![Platform](https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-000000)
![Swift](https://img.shields.io/badge/Swift-6.2%20%7C%20SwiftUI-F05138)
![License](https://img.shields.io/github/license/davidprush/nestora)

![Nestora 2.0.0 Organize workspace in Dark mode](docs/screenshots/hero-dark.png)

## At a Glance

| Field | Value |
| --- | --- |
| Current Release | `v2.0.0` (build `2`) |
| Platform | macOS 15+ (Apple Silicon / `arm64` only) |
| Stack | Swift 6.2, SwiftUI, AppKit, Vision, PDFKit, SQLite3 (zero third-party SwiftPM dependencies; no Python or sudo) |
| CLI Helper | `nestoractl` (headless scan, dry-run, apply, undo & parity CLI) |
| Local Data | `~/Library/Application Support/Nestora/` |
| License | MIT (see [LICENSE](LICENSE), [NOTICE](NOTICE), and [LICENSES/](LICENSES/)) |

## Why Nestora

Nestora is the native macOS successor to Dirlume, rebuilt in Swift and SwiftUI with zero web views, zero cloud APIs, and zero third-party packages. It reads the folder you pick, proposes naming fixes, PARA/Johnny.Decimal/chronological reorganizations, and duplicate consolidations, and **never moves a single file** until you review, finalize a SHA-256 plan hash, dry-run, and explicitly apply — with a pre-move journal and instant newest-first undo. Whole-disk, system, library, and home roots are blocked by hard safety rails.

## Features

- **Six-Step Guarded Organize Pipeline:** *Scan & Tidy → Review Sheet → Finalise & SHA-256 Hash → Dry Run → Apply (with Journal) → Undo & History*. Nothing moves on disk until Step 5.
- **Native 2D & 3D Folder Graphs:** Explore current vs. proposed folder hierarchies visually with live file-count bars, details, and instant search across the consolidated 6-tab interface (*Organize*, *Explore*, *Dedupe & Clean*, *Rules & Watch*, *AI & Budgets*, *System*).
- **Three-Stage Deduplication Pipeline:** Size buckets (`O(N)`) → bounded-parallel 64 KB head+tail hashing → full SHA-256 + perceptual dHash near-duplicate grouping backed by a local SQLite cache. Extras consolidate safely into `_Duplicates/` (permanent delete remains CLI-only behind a typed confirmation phrase).
- **13-Strategy Rule Ranking & Naming Engine:** Automatically scores 13 organization strategies (PARA, PARA hybrid, Johnny.Decimal, TF-IDF clusters, chronological, life categories, and more) with live explanations.
- **Local-Only Optional AI & Hard Budgets:** Runs 100% deterministically in zero-token Rules-Only mode by default. Optional local loopback model servers (`127.0.0.1`) are strictly gated by per-run/daily token & call circuit breakers, confidence thresholds, and a hard secret blocklist (`.env`, `.pem`, `.key`, `id_ed25519`). Cloud APIs are refused.
- **Built-In PDF & Image Text Extraction:** Native `PDFKit` and Apple `Vision` OCR extract text locally for sensitive-file routing (`_Sensitive_Data/`) and smarter classification without ever leaving your Mac.

## Screenshots

| Organize Workspace (Light) | Explore — Native 2D PARA Graph (Dark) |
| --- | --- |
| ![Nestora Organize workspace in Light mode](docs/screenshots/v200-light-01-organize.png) | ![Nestora Explore 2D PARA folder graph in Dark mode](docs/screenshots/v200-dark-02-explore.png) |

| Dedupe & Clean — 3-Stage Pipeline (Light) | Rules & Watch — 13-Strategy Ranking (Dark) |
| --- | --- |
| ![Nestora Dedupe & Clean 3-stage duplicate pipeline in Light mode](docs/screenshots/v200-light-03-dedupe.png) | ![Nestora Rules & Watch 13-strategy ranking in Dark mode](docs/screenshots/v200-dark-04-rules.png) |

| AI & Budgets — Local-Only Circuit Breakers (Dark) |
| --- |
| ![Nestora AI & Budgets local-only routing and circuit breakers in Dark mode](docs/screenshots/v200-dark-05-ai.png) |

## Requirements & Installation

### Download the DMG (Recommended)

1. Download `Nestora-2.0.0.dmg` and `SHA256SUMS` from [Releases](https://github.com/davidprush/nestora/releases/latest).
2. Verify the checksum and drag `Nestora.app` into `/Applications`:
   ```zsh
   shasum -a 256 -c SHA256SUMS
   open Nestora-2.0.0.dmg
   ```
3. Launch **Nestora** from `/Applications`, or open a specific folder directly:
   ```zsh
   open -n /Applications/Nestora.app --args /path/to/folder
   ```

### Build from Source

```zsh
swift build -c release
swift test
./scripts/build_dmg.sh
```

## Quick Start & Usage

1. Click **Open...** in the sidebar and choose any non-system working folder (whole-disk, `/System`, `~/Library`, and `~` roots are protected).
2. Review proposed tidy changes in the **Review Sheet** (`V`), click **Finalise** (`H`) to lock the SHA-256 plan hash, run **Dry run**, and then **Apply**.
3. Run a read-only headless scan via `nestoractl`:
   ```zsh
   swift run nestoractl --help
   ```
   Expected output: command summary for headless scan, plan, dry-run, apply, undo, and duplicate inspection.

## Architecture & Repository Layout

Nestora uses zero third-party SwiftPM dependencies, linking only system `sqlite3` and `zlib` via `CSystem`:

```text
nestora/
├── Package.swift              # Swift 6.2 manifest (macOS 15+, arm64, zero external packages)
├── Sources/
│   ├── CSystem/               # System sqlite3 & zlib C shim
│   ├── NestoraCore/           # Scan, Dedupe, Organise, Rules, Review, Safety, Tidy, Graph & Models
│   ├── NestoraUI/             # SwiftUI 6-tab Shell, Tabs, Parts & ViewModels
│   ├── NestoraApp/            # Thin macOS app entry point
│   └── nestoractl/            # Headless CLI helper
├── Tests/
│   ├── NestoraTests/          # Core unit & safety-rail tests
│   ├── NestoraUITests/        # UI & layout verification tests
│   └── parity/                # Deterministic parity harness (339/339 comparisons)
├── Resources/                 # Info.plist & AppIcon assets
├── scripts/                   # build_dmg.sh, launch_check.sh, make_icon.swift
├── docs/screenshots/          # Curated Retina Light/Dark v2.0.0 screenshots
├── CHANGELOG.md               # Release history
├── CONTRIBUTING.md            # Development, testing & privacy rules
├── GROK_CONTEXT.md            # Structured technical orientation for AI coding agents
├── LICENSE                    # MIT License
├── NOTICE                     # Third-party & inherited attribution summary
└── LICENSES/                  # MIT-Nestora, MIT-Dirlume, BSD-MT19937
```

## Configuration

- **Appearance:** Follows macOS System Light/Dark by default with blurred-transparency chrome; switchable in **System**.
- **AI Routing:** Defaults to **Deterministic Rules Only (0 tokens)**. Optional loopback model servers (`http://127.0.0.1:11434`) must be enabled explicitly; cloud endpoints are blocked.
- **Local Data & Uninstall:** Caches, journals, and undo logs live in `~/Library/Application Support/Nestora/` and `~/Library/Preferences/app.nestora.Nestora.plist`. Remove those paths and `/Applications/Nestora.app` to uninstall.

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for coding standards, test requirements, and public-privacy rules.

## Roadmap & Acknowledgments

- **Planned:** Expanded scheduled watch profiles, incremental perceptual image grouping, and custom naming presets.
- **Acknowledgments:** Includes work derived from **Dirlume** (MIT) and **MT19937** (BSD). See [NOTICE](NOTICE) and [LICENSES/](LICENSES/) for full attribution.

## License

Licensed under the [MIT License](LICENSE). See [NOTICE](NOTICE) and [LICENSES/](LICENSES/) for inherited licenses.
