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
# --- prefix_is_wedged -------------------------------------------------------
# The issue #1 state: Wine stamped the prefix as initialised but the DLL stage
# never ran, so every later run skips the bootstrap and fails on kernel32.
wedged() {
  local name="$1" want="$2" prefix="$3"
  prefix_is_wedged "$prefix"; local rc=$?
  local got="wedged"; [[ $rc -eq 0 ]] || got="not-wedged"
  if [[ "$got" == "$want" ]]; then
    echo "PASS: $name -> $got"
  else
    echo "FAIL: $name -> got $got, want $want"; fail=1
  fi
}

# Stamped + registry hives, but no drive_c at all. Exactly what the reporter's
# machine looked like, and what killing wineserver mid-bootstrap reproduces.
mkdir -p "$TMP/wedged"
touch "$TMP/wedged/.update-timestamp" "$TMP/wedged/system.reg" "$TMP/wedged/user.reg"
wedged "stamped, no drive_c (issue #1)" "wedged" "$TMP/wedged"

# Stamped, folders made, DLL stage never finished.
mkdir -p "$TMP/wedged2/drive_c/windows/system32"
touch "$TMP/wedged2/.update-timestamp"
wedged "stamped, empty system32" "wedged" "$TMP/wedged2"

# Registry written but no timestamp yet - still mid-bootstrap, still wedged.
mkdir -p "$TMP/wedged3/drive_c/windows/system32"
touch "$TMP/wedged3/system.reg"
wedged "reg hive, empty system32" "wedged" "$TMP/wedged3"

# A brand-new bottle from `WhiskyCmd create`: only Metadata.plist. Nothing has
# stamped it, so it is virgin, not wedged - resetting it would be pointless.
mkdir -p "$TMP/virgin"; touch "$TMP/virgin/Metadata.plist"
wedged "fresh bottle, nothing stamped" "not-wedged" "$TMP/virgin"

# Healthy prefix: stamped AND populated.
mkdir -p "$TMP/healthy/drive_c/windows/system32"
touch "$TMP/healthy/.update-timestamp" "$TMP/healthy/system.reg"
touch "$TMP/healthy/drive_c/windows/system32/kernel32.dll"
wedged "stamped and populated" "not-wedged" "$TMP/healthy"

echo
# --- reset_prefix safety ----------------------------------------------------
# reset_prefix runs `find ... -exec rm -rf`, so the path guard is the only
# thing standing between a bad bottle_prefix result and deleting a home dir.
for bad in "/" "$HOME" "$HOME/Documents" "$CONTAINER" "$CONTAINER/Bottles"; do
  out="$( ( reset_prefix "$bad" ) 2>&1 )"
  if [[ "$out" == *"Refusing to reset"* ]]; then
    echo "PASS: refuses $bad"
  else
    echo "FAIL: reset_prefix ALLOWED $bad"; fail=1
  fi
done

# And it must still clear a genuine bottle, keeping only Whisky's own records.
SAFE="$CONTAINER/Bottles/TEST-GUARD-$$"
mkdir -p "$SAFE/drive_c/windows/system32" "$SAFE/Program Settings"
touch "$SAFE/Metadata.plist" "$SAFE/.update-timestamp" "$SAFE/system.reg" "$SAFE/user.reg"
reset_prefix "$SAFE" >/dev/null 2>&1
left="$(cd "$SAFE" && ls -A | sort | tr '\n' ' ')"
if [[ "$left" == "Metadata.plist Program Settings " ]]; then
  echo "PASS: clears prefix, keeps Metadata.plist + Program Settings"
else
  echo "FAIL: after reset expected only Whisky records, got: $left"; fail=1
fi
rm -rf "$SAFE"

echo
[[ $fail -eq 0 ]] && echo "all prefix-bootstrap tests passed" || echo "some tests FAILED"
exit $fail
