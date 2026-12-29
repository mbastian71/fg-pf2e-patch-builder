#!/usr/bin/env bash
# All tests: the page in headless Chromium with made-up characters, the exported .ext, and the Lua runtime with a stub
# database. The parts don't depend on each other and run side by side.
# Usage: tests/run.sh [out-dir]   (default: a new temporary folder)
# Needs node, playwright-core (npm install), Chromium (or CHROMIUM=<path>), python3, unzip, lua and luac.
set -uo pipefail
cd "$(dirname "$0")/.."
out="${1:-$(mktemp -d)}"
[ -z "$(ls -A "$out" 2>/dev/null)" ] || { echo "$out is not empty" >&2; exit 1; }
mkdir -p "$out"
out="$(cd "$out" && pwd)"
luas=(); for l in lua lua5.4 lua5.1; do command -v "$l" >/dev/null && luas+=("$l"); done
[ ${#luas[@]} -gt 0 ] || { echo "lua not found" >&2; exit 1; }
node tests/fixtures.mjs "$out/chars" || exit 1

ui() { set -e
  node tests/ui_test.mjs "$out/ui" "$out/chars"
  unzip -q "$out"/ui/*.ext -d "$out/ui/ext"
  test -f "$out/ui/ext/extension.xml"
  luac -p "$out/ui/ext/scripts/patch_data.lua" "$out/ui/ext/scripts/patch_runtime.lua"
  echo "ok   luac -p on both Lua files"
  cmp "$out/ui/ext/scripts/patch_runtime.lua" patch_runtime.lua   # fails if embed_runtime.py wasn't run
  echo "ok   exported runtime matches patch_runtime.lua"
  lua tests/accept_data.lua patch_runtime.lua "$out/ui/ext/scripts/patch_data.lua"
  lua tests/runtime_test.lua patch_runtime.lua "$out/ui/ext/scripts/patch_data.lua"
}
standalone() { set -e
  node tests/standalone_test.mjs "$out/standalone" "$out/chars"
  unzip -q "$out"/standalone/*.ext -d "$out/standalone/ext"
  cmp "$out/standalone/ext/scripts/patch_runtime.lua" patch_runtime.lua
  echo "ok   file:// export carries the same runtime"
}
spell() { set -e
  node tests/spell_ui_test.mjs "$out/spell" "$out/chars/Alice.xml"
  luac -p "$out/spell/spell_patch_data.lua"
  for l in "${luas[@]}"; do "$l" tests/spell_runtime_test.lua patch_runtime.lua "$out/spell/spell_fixture.lua" "$out/spell/spell_patch_data.lua"; done
}
note() { set -e; for l in "${luas[@]}"; do for t in note ledger; do "$l" "tests/${t}_runtime_test.lua" patch_runtime.lua; done; done; }
proposals() { node tests/proposals_ui_test.mjs "$out/proposals" tests/proposals.json "$out/chars/Alice.xml"; }

parts=(ui standalone spell note proposals); pids=()
for p in "${parts[@]}"; do ( "$p" ) > "$out/$p.log" 2>&1 & pids+=($!); done
rc=0
for i in "${!parts[@]}"; do
  p=${parts[$i]}
  if wait "${pids[$i]}" && ! grep -q '^FAIL' "$out/$p.log"; then echo "$p: $(grep -c '^ok' "$out/$p.log") checks passed"
  else echo "$p: FAILED"; grep -v '^ok' "$out/$p.log"; rc=1; fi
done
[ $rc = 0 ] && echo "ALL TESTS PASSED" || echo "Logs: $out"
exit $rc
