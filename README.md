# Nestora

A file organizer for Macs with Apple Silicon. Choose a folder, look at the suggested changes, and approve the ones you want. Nothing moves until you approve it, and every apply can be undone.

Current version: 1.0.0, build 1 (prerelease).

![Nestora, Actions tab in Dark, with the built-in sample folder](docs/screenshots/dark-01-actions.png)

The screenshots use the built-in sample folder only.

## Contents

- [Features](#features)
- [Requirements](#requirements)
- [Install](#install)
- [Six steps](#six-steps)
- [Screenshots](#screenshots)
- [What Nestora will not do](#what-nestora-will-not-do)
- [Optional tools](#optional-tools)
- [Command line](#command-line)
- [Files Nestora writes](#files-nestora-writes)
- [Build it yourself](#build-it-yourself)
- [Repository layout](#repository-layout)
- [License](#license)

## Features

- **Review before anything moves.** Accept, edit or reject each suggested change, then apply the exact plan you saw.
- **Undo for every apply.** Each move is written to a journal first.
- **Exact duplicates and sensitive files** are found and set aside, never deleted from the window.
- **2D and 3D graphs** of the folder, PDF text and text in pictures, all read by macOS on this Mac.
- **Works without a model.** A local model server is optional, and nothing is sent to the internet.
- **Follows macOS** light or dark by default. Dark, Light, HUDdy and HUDdy Slate can be chosen in Settings, Appearance.

## Requirements

Needs macOS 15 or later on an M-series Mac. Everything it needs is in the app.

## Install

1. Download `Nestora-1.0.0-build1.dmg` and `SHA256SUMS` from the [latest release](../../releases), and open the DMG.
2. Drag Nestora to Applications.
3. Open it. The app is signed but not notarized by Apple, so the first time macOS may refuse. Open System Settings, then Privacy & Security, and choose Open Anyway next to Nestora.

No administrator tools or background services are installed. macOS may ask whether Nestora can read Documents or Downloads. It asks only for the place you choose.

To check the download, run `shasum -a 256 -c SHA256SUMS` in the folder that holds both files.

## Six steps

1. **Scan and tidy** reads the folder and suggests fixes to names, identical copies and sensitive files. Your folders stay as they are.
2. **Review** lets you accept, edit or reject each change.
3. **Finalise and hash** freezes the accepted changes and gives the plan a SHA-256.
4. **Dry run** checks every file against that exact plan. It changes nothing.
5. **Apply** makes the changes. Each move is written to a journal first. An error or Cancel puts everything back.
6. **Undo and history** puts back any applied plan.

Tidy changes the folder in place. Larger proposals, such as PARA or Johnny.Decimal, build a separate copy unless you choose otherwise.

To try it safely, choose **Try the sample folder** on the first screen.

## Screenshots

System is the default theme and follows macOS.

| Dark | Light |
| --- | --- |
| ![Actions, Dark](docs/screenshots/dark-01-actions.png) Actions | ![Actions, Light](docs/screenshots/light-01-actions.png) |
| ![First screen, Dark](docs/screenshots/dark-00-first-open.png) First screen | |

## What Nestora will not do

- It never overwrites a file, follows a link, or moves anything outside the chosen folder.
- It never splits or renames inside code projects, notes vaults, or app and photo bundles.
- It never deletes permanently from the window. Identical copies go to `_Duplicates`, or to the Trash for one run. Permanent deletion exists only in the command-line helper, and you must type a phrase.
- It never stores or shows the text that made a file look sensitive.
- It refuses to organise your whole home folder, anything on the Desktop, or system folders. Choose a work folder inside your home folder or on another disk.
- It never sends files or text to the internet. Cloud model addresses are refused.

## Optional tools

Nestora works fully without any of these. It looks for them, tells you in Settings and in **Check this Mac** what it found, and goes on by rules when they are missing.

| Tool | What it adds | How Nestora finds it |
| --- | --- | --- |
| [Ollama](https://ollama.com) | Model ratings, titles, grouping by meaning | `http://127.0.0.1:11434`, or `OLLAMA_HOST` |
| [LM Studio](https://lmstudio.ai) | The same, used when Ollama does not answer | `http://127.0.0.1:1234`, with its local server on |
| Another server on your network | The same | You enter its address in Settings |
| sb-para | Hands a reviewed list to a notes vault | On your PATH, or a path you enter |

To use a model:

1. Install Ollama or LM Studio, start it, and get a chat model there yourself. Nestora never downloads one. A small model of about 4 billion parameters suits a Mac with 16 GB of memory.
2. In Nestora open Settings, turn off **Rules only**, press **Test connection**, and choose the model.

If memory runs short, swap protection warns after 512 MB of growth and stops the model after 1024 MB. Finished work is kept and the next scan continues from it.

Text in pictures and scanned PDFs is read by macOS itself. Turn it on under Settings, Scanning.

## Command line

Settings, **Install helper** makes a link at `~/.local/bin/nestora`. Then:

```
nestora demo-tree ~/Nestora-Demo
nestora tidy ~/Nestora-Demo
nestora help
```

## Files Nestora writes

| Place | What |
| --- | --- |
| `~/.config/nestora` | Settings and your own rules |
| `~/.cache/nestora` | Indexes and saved results. Safe to delete |
| `.dirlume` in a folder | Its plan, journal and history. Undo needs it |
| `.dirlumeignore` in a folder | Patterns to leave out, if you add one |

The last two keep Dirlume's names, so folders used with Dirlume go on working.

To remove Nestora, drag it to the Trash and delete the first two folders and the link.

## Build it yourself

With Xcode and Swift 6.2 or later:

```
swift test
scripts/build_dmg.sh
```

`Tests/parity` compares Nestora with Dirlume on invented folders. It needs a Python environment that has Dirlume 2.0.0-b1.

## Repository layout

| Path | What |
| --- | --- |
| `Sources/` | The app, its core and the command-line helper |
| `Tests/` | Swift tests, and the parity script |
| `Resources/` | Icon and Info.plist |
| `scripts/` | Build the DMG, check a launch, draw the icon |
| `docs/screenshots/` | Screenshots used in this README |

## License

MIT. See [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md), which keep Dirlume's notice.
