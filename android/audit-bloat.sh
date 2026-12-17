#!/usr/bin/env bash
# audit-bloat.sh - part of privacy-sweep (Android, report only)
# Over adb, lists the phone's installed packages and checks them against the
# Universal Debloat List from UAD-ng (Universal Android Debloater Next
# Generation). Each match is printed with UAD-ng's safety rating and a short
# description. Nothing is uninstalled, disabled, or hidden. To remove anything,
# use UAD-ng itself: it has backups, restore, and per-device handling.
#
#   ./audit-bloat.sh                     # download the current list, then report
#   ./audit-bloat.sh --list FILE         # use a uad_lists.json you already have
#   ./audit-bloat.sh --all               # also show Expert and Unsafe matches
#   ./audit-bloat.sh --serial SERIAL
#   ./audit-bloat.sh --dry-run           # same report; there is nothing to apply
#
# The list is GPL-3.0 and is not stored in this repo. By default it is fetched
# from UAD-ng's GitHub at run time, the same address UAD-ng itself uses.
# Requires python3 and curl (curl only when --list is not given), USB debugging,
# and an authorized adb connection.
# PRIVACY_SWEEP_ADB_FIXTURE=dir reads captured command output instead of a phone,
# so the report can be tried with no device. That variable is a test aid.
set -euo pipefail

LIST_URL="https://raw.githubusercontent.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation/main/resources/assets/uad_lists.json"
UADNG_URL="https://github.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation"
SERIAL="${ANDROID_SERIAL:-}"
LIST_FILE=""
LEVELS="Recommended,Advanced"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run|--yes|-y) ;;
    --all) LEVELS="Recommended,Advanced,Expert,Unsafe" ;;
    --list)
      shift
      [[ $# -gt 0 ]] || { echo "error: --list needs a file path" >&2; exit 1; }
      LIST_FILE="$1"
      ;;
    --serial)
      shift
      [[ $# -gt 0 ]] || { echo "error: --serial needs a device id" >&2; exit 1; }
      SERIAL="$1"
      ;;
    --help|-h) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
  shift
done

echo "== Android bloat report, checked against UAD-ng's list (report only) =="
echo "This script does not uninstall, disable, or hide anything."
echo

if ! command -v python3 >/dev/null 2>&1; then
  echo "python3 is required to read the debloat list." >&2
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/privacy-sweep-bloat.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# --- the list ---------------------------------------------------------------
if [[ -n "$LIST_FILE" ]]; then
  if [[ ! -f "$LIST_FILE" ]]; then
    echo "List file not found: $LIST_FILE" >&2
    exit 1
  fi
  SOURCE="$LIST_FILE (local file)"
else
  if ! command -v curl >/dev/null 2>&1; then
    echo "curl was not found. Install it, or download the list yourself and pass --list FILE:" >&2
    echo "  $LIST_URL" >&2
    exit 1
  fi
  echo "Downloading the debloat list from UAD-ng's GitHub..."
  # 8 MiB cap matches UAD-ng's own limit on this file.
  if ! curl -fsSL --proto '=https' --max-time 60 --max-filesize 8388608 \
      -o "$WORK/uad_lists.json" "$LIST_URL"; then
    echo "Could not download the list. No report was made, so this is not a clean result." >&2
    echo "Download it in a browser and re-run with --list FILE:" >&2
    echo "  $LIST_URL" >&2
    exit 1
  fi
  LIST_FILE="$WORK/uad_lists.json"
  SOURCE="$LIST_URL"
fi

# --- the phone --------------------------------------------------------------
FIXTURE="${PRIVACY_SWEEP_ADB_FIXTURE:-}"

adbs() {
  if [[ -n "$FIXTURE" ]]; then
    local key
    key="$(printf '%s' "$*" | tr ' /' '__')"
    local file="$FIXTURE/$key"
    if [[ -f "$file" ]]; then
      cat "$file"
      return 0
    fi
    echo "(no fixture file for: $*)" >&2
    return 1
  fi
  if [[ -n "$SERIAL" ]]; then
    adb -s "$SERIAL" "$@"
  else
    adb "$@"
  fi
}

if [[ -z "$FIXTURE" ]]; then
  if ! command -v adb >/dev/null 2>&1; then
    echo "adb was not found. Install Android platform-tools and connect the phone." >&2
    exit 1
  fi
  mapfile -t DEVICES < <(adb devices | awk 'NR>1 && $2=="device" { print $1 }')
  if [[ ${#DEVICES[@]} -eq 0 ]]; then
    echo "No authorized device. Enable USB debugging and accept the prompt on the phone." >&2
    exit 1
  fi
  if [[ -z "$SERIAL" && ${#DEVICES[@]} -gt 1 ]]; then
    echo "More than one device is connected. Re-run with --serial and one of:" >&2
    printf '  %s\n' "${DEVICES[@]}" >&2
    exit 1
  fi
  if [[ -z "$SERIAL" ]]; then
    SERIAL="${DEVICES[0]}"
  fi
  echo "Device: $SERIAL"
fi

if ! adbs shell pm list packages 2>/dev/null | tr -d '\r' > "$WORK/installed"; then
  echo "Could not list packages on the device." >&2
  exit 1
fi
if ! adbs shell pm list packages -d 2>/dev/null | tr -d '\r' > "$WORK/disabled"; then
  : > "$WORK/disabled"
fi

# --- match and print --------------------------------------------------------
python3 -I - "$LIST_FILE" "$WORK/installed" "$WORK/disabled" "$LEVELS" "$SOURCE" <<'PY'
import hashlib, json, sys

list_path, installed_path, disabled_path, levels_arg, source = sys.argv[1:6]
levels = levels_arg.split(",")

raw = open(list_path, "rb").read()
try:
    data = json.loads(raw)
except ValueError as exc:
    print(f"The list is not valid JSON ({exc}). No report was made.", file=sys.stderr)
    sys.exit(1)
if not isinstance(data, dict) or not data:
    print("The list is empty or not in UAD-ng's format. No report was made.", file=sys.stderr)
    sys.exit(1)

def pkgs(path):
    out = set()
    for line in open(path, encoding="utf-8", errors="replace"):
        line = line.strip()
        if line.startswith("package:"):
            out.add(line[len("package:"):].split()[0])
    return out

installed = pkgs(installed_path)
disabled = pkgs(disabled_path)

print(f"List: {source}")
print(f"List SHA-256: {hashlib.sha256(raw).hexdigest()}")
print(f"Packages in list: {len(data)}")
print(f"Packages on device: {len(installed)}")
print()

notes = {
    "Recommended": "UAD-ng calls these safe to remove for most people.",
    "Advanced": "Can break a feature you might use. Read the description first.",
    "Expert": "Can break core features. Only if you know what the package does.",
    "Unsafe": "Can break the phone or stop it booting. Leave these alone.",
}

all_levels = ["Recommended", "Advanced", "Expert", "Unsafe"]
counts = {lvl: 0 for lvl in all_levels}
matches = {lvl: [] for lvl in all_levels}
for name in sorted(installed):
    entry = data.get(name)
    if not isinstance(entry, dict):
        continue
    lvl = entry.get("removal", "")
    if lvl not in counts:
        continue
    counts[lvl] += 1
    desc = " ".join(str(entry.get("description", "")).split())
    if len(desc) > 110:
        desc = desc[:107].rstrip() + "..."
    state = "off" if name in disabled else "on "
    matches[lvl].append((state, name, entry.get("list", "?"), desc))

for lvl in levels:
    print(f"-- {lvl} ({counts[lvl]}) --")
    print(f"   {notes[lvl]}")
    if not matches[lvl]:
        print("   (none installed)")
    for state, name, src, desc in matches[lvl]:
        print(f"   {state}  {name}  [{src}]")
        if desc:
            print(f"        {desc}")
    print()

hidden = [lvl for lvl in all_levels if lvl not in levels and counts[lvl]]
if hidden:
    print("Not shown: " + ", ".join(f"{lvl} ({counts[lvl]})" for lvl in hidden) + ". Use --all to list them.")
    print()
print("\"off\" means the package is already disabled for this user.")
PY

echo
echo "To remove or disable any of these, use UAD-ng, which can back up and restore:"
echo "  $UADNG_URL"
echo
echo "Done. No packages were removed or changed."
