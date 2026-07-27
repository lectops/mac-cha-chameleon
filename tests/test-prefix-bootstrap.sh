#!/usr/bin/env bash
# Offline test for prefix_bootstrapped (no Whisky/Wine required).
#
# Regression test for issue #1: a failed wineboot leaves
# drive_c/windows/system32 present but empty, and the old check
# (`[[ -d system32 ]]`) reported that broken bottle as ready.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/../install.command"
MECCHA_NO_MAIN=1 source "$SRC"   # guard prevents main from running
set +e          # the .command enables `set -e`; the harness must not inherit it

fail=0
check() {
  local name="$1" want="$2" prefix="$3"
  prefix_bootstrapped "$prefix"; local rc=$?
  local got="bootstrapped"; [[ $rc -eq 0 ]] || got="not-bootstrapped"
  if [[ "$got" == "$want" ]]; then
    echo "PASS: $name -> $got"
  else
    echo "FAIL: $name -> got $got, want $want"; fail=1
  fi
}

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 1. Bottle created but wineboot never ran at all: no drive_c.
mkdir -p "$TMP/nodrive"
check "no drive_c" "not-bootstrapped" "$TMP/nodrive"

# 2. THE ISSUE #1 CASE: system32 exists, 0 files in it. The old
#    folder-existence check passed here and printed "Bottle ready".
mkdir -p "$TMP/empty/drive_c/windows/system32"
check "empty system32 (issue #1)" "not-bootstrapped" "$TMP/empty"

# 3. Partially populated, but the bootstrap died before kernel32 landed.
mkdir -p "$TMP/partial/drive_c/windows/system32"
touch "$TMP/partial/drive_c/windows/system32/"{ntdll,user32,winemetal}.dll
check "partial, no kernel32" "not-bootstrapped" "$TMP/partial"

# 4. DXMT DLLs copied into a bottle whose prefix never populated. This is the
#    trap in self_verify: the d3d11.dll size check alone would pass here.
mkdir -p "$TMP/dxmtonly/drive_c/windows/system32"
touch "$TMP/dxmtonly/drive_c/windows/system32/"{d3d11,dxgi,d3d10core}.dll
check "DXMT DLLs but no kernel32" "not-bootstrapped" "$TMP/dxmtonly"

# 5. Healthy bottle.
mkdir -p "$TMP/good/drive_c/windows/system32"
touch "$TMP/good/drive_c/windows/system32/"{kernel32,ntdll,user32}.dll
check "populated system32" "bootstrapped" "$TMP/good"

# 6. system32 present as a file, not a directory (corrupt prefix).
mkdir -p "$TMP/weird/drive_c/windows"
touch "$TMP/weird/drive_c/windows/system32"
check "system32 is a file" "not-bootstrapped" "$TMP/weird"

echo
[[ $fail -eq 0 ]] && echo "all prefix-bootstrap tests passed" || echo "some tests FAILED"
exit $fail
