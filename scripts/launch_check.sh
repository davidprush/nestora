#!/bin/zsh
# Launches a built Nestora.app four ways and checks that a window appears, and that a folder given at launch is opened.
#   scripts/launch_check.sh path/to/Nestora.app [output folder for screenshots]
# Only the Nestora processes this script starts are quit. Settings and caches are kept in a scratch folder.
set -uo pipefail
app="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
out="${2:-}"
[[ -x "$app/Contents/MacOS/Nestora" ]] || { echo "Not a Nestora app: $app" >&2; exit 2; }
work="$(mktemp -d "${TMPDIR:-/tmp}/nestora-launch.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/Sample Archive" "$work/config" "$work/cache"
print "made-up note" > "$work/Sample Archive/note.txt"
print "made-up file" > "$work/plain.txt"
folder="$work/Sample Archive"
[[ -n "$out" ]] && mkdir -p "$out"

wins="$work/winlist"
cat > "$work/winlist.swift" <<'EOF'
import CoreGraphics
let pid = Int(CommandLine.arguments[1])!
let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list where (w[kCGWindowOwnerPID as String] as? Int) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
    let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    let on = (w[kCGWindowIsOnscreen as String] as? Bool) ?? false
    print(w[kCGWindowNumber as String] as? Int ?? 0, on ? "onscreen" : "hidden", Int(b["Width"] as? Double ?? 0), Int(b["Height"] as? Double ?? 0), w[kCGWindowName as String] as? String ?? "")
}
EOF
command -v tesseract >/dev/null || { echo "This check reads the window with tesseract (brew install tesseract)." >&2; exit 2; }
swiftc -O "$work/winlist.swift" -o "$wins" || { echo "Could not build the window lister." >&2; exit 2; }

fails=0
run_case() {
  local label="$1" want="$2"; shift 2
  rm -rf "$work/config"; mkdir -p "$work/config"
  local before after new pid count window="none" wid="" line opened="no" result="PASS"
  before="$(pgrep -x Nestora | sort)"
  "$@" >/dev/null 2>&1 &
  local bg=$!
  sleep 8
  after="$(pgrep -x Nestora | sort)"
  new="$(comm -13 <(print -r -- "$before") <(print -r -- "$after") | grep -v '^$' || true)"
  count="$(print -r -- "$new" | grep -c . || true)"
  if [[ "$count" == 1 ]]; then
    pid="$new"
    line="$("$wins" "$pid" | awk '$2 == "onscreen" && $3 >= 1200 && $4 >= 700 { print; exit }')"
    [[ -n "$line" ]] && { window="open"; wid="${line%% *}"; }
  fi
  # The window title bar reads "Nestora — Sample Archive" once that folder is open.
  if [[ -n "$wid" ]]; then
    sleep 1
    screencapture -x -o -l "$wid" "$work/shot.png"
    if tesseract "$work/shot.png" - 2>/dev/null | grep -q "Sample Archive"; then opened="yes"; fi
    [[ -n "$out" ]] && cp "$work/shot.png" "$out/launch-$label.png"
  fi
  if [[ "$count" != 1 || "$window" != open || "$opened" != "$want" ]]; then result="FAIL"; fails=$((fails + 1)); fi
  print -r -- "$result  $label: processes started=$count, window=$window, folder opened=$opened (expected $want)"
  for p in ${(f)new}; do [[ -n "$p" ]] && kill "$p" 2>/dev/null; done
  sleep 2
  for p in ${(f)new}; do [[ -n "$p" ]] && kill -0 "$p" 2>/dev/null && kill -9 "$p"; done
  wait $bg 2>/dev/null
}

env_args=(--env "XDG_CONFIG_HOME=$work/config" --env "XDG_CACHE_HOME=$work/cache" --env "NESTORA_INDEX=$work/cache/index" --env "PATH=/usr/bin:/bin")
run_case normal-launch no open -n -W "${env_args[@]}" "$app"
run_case open-a-folder yes open -n -W "${env_args[@]}" -a "$app" "$folder"
run_case raw-args-folder yes open -n -W "${env_args[@]}" "$app" --args "$folder"
run_case binary-folder yes env "XDG_CONFIG_HOME=$work/config" "XDG_CACHE_HOME=$work/cache" "NESTORA_INDEX=$work/cache/index" "$app/Contents/MacOS/Nestora" "$folder"
run_case binary-plain no env "XDG_CONFIG_HOME=$work/config" "XDG_CACHE_HOME=$work/cache" "NESTORA_INDEX=$work/cache/index" "$app/Contents/MacOS/Nestora"
run_case raw-args-file no open -n -W "${env_args[@]}" "$app" --args "$work/plain.txt"
run_case raw-args-missing no open -n -W "${env_args[@]}" "$app" --args "$work/does-not-exist"
run_case binary-relative-folder yes zsh -c 'cd "$1" && exec env "XDG_CONFIG_HOME=$2/config" "XDG_CACHE_HOME=$2/cache" "$3/Contents/MacOS/Nestora" "Sample Archive"' _ "$work" "$work" "$app"
[[ $fails -eq 0 ]] && print "All launch checks passed." || print "$fails launch check(s) failed."
exit $(( fails > 0 ))
