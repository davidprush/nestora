# Contributing to Nestora

Thank you for your interest in contributing to Nestora. This guide covers development setup, safety invariants, testing requirements, and public-privacy rules.

## Development Setup

- **Platform:** Apple Silicon Mac (`arm64`) running **macOS 15.0+**.
- **Toolchain:** Xcode / Swift **6.2+** (`swift-tools-version: 6.2`).
- **Build & Test:**
  ```zsh
  swift build
  swift test
  ```
- **Release DMG Packaging:**
  ```zsh
  ./scripts/build_dmg.sh
  ```

## Architecture & Safety Invariants

1. **Zero Third-Party SwiftPM Dependencies:** Nestora links only Apple system frameworks plus `sqlite3` and `zlib` via `CSystem`.
2. **Non-Destructive by Default:** Never auto-apply moves or permanently delete files from the GUI. Every apply must verify a finalized SHA-256 plan hash, pass dry-run, and write a pre-move undo journal.
3. **Hard Path Rails:** Whole-disk, `/System`, `~/Library`, and `~` home roots must remain blocked from organization.
4. **Local-Only Privacy:** Cloud AI endpoints must remain refused. Keep the secret blocklist (`.env`, `.pem`, `.key`, `id_ed25519`) enforced before any local model prompt.
5. **Visual & Theme Lock:** Preserve blurred-transparency chrome and established Light/Dark palettes across all 6 tabs.

## Testing Requirements

- Add or update tests in `Tests/NestoraTests/` and `Tests/NestoraUITests/` for behavioral changes.
- Run `swift test` before submitting a PR.
- Verify UI changes in both System Light and System Dark at 2x Retina using only synthetic sample archives.

## Privacy & Public-Sanitization Rules

Never commit private or environment-specific data:
- No real personal folders, documents, credentials, or API keys.
- No real private IPv4/IPv6 addresses (only loopback `127.0.0.1`/`::1` or RFC 5737 ranges).
- No personal usernames, home-directory paths (`/Users/<name>`), real hostnames, or personal email addresses.
- Committed screenshots must use synthetic fixtures (*Sample Archive*) and contain zero EXIF metadata.

## Licensing

By contributing to Nestora, you agree that your contributions will be licensed under the **MIT License** (see [LICENSE](LICENSE)). Inherited attributions belong in [NOTICE](NOTICE) and [LICENSES/](LICENSES/).
