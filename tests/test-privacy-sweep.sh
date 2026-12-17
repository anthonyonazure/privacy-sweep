#!/usr/bin/env bash
# Exercise the new scripts on this machine: syntax, shellcheck, dry runs,
# a fake Pi-hole, a fake browser profile, and a fake nmcli.
# Nothing here talks to a real router or a real Pi-hole.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

echo "== bash -n =="
while IFS= read -r script; do
  bash -n "$script"
done < <(find . -name '*.sh' -not -path './.git/*' | sort)

echo "== shellcheck =="
if ! command -v shellcheck >/dev/null 2>&1; then
  fail "shellcheck is not installed"
fi
while IFS= read -r script; do
  shellcheck -x "$script"
done < <(find network audit browsers android android-tv linux macos hdd-free-space recovery-purge browser-deep cloud-sync persistence memory-residue local-artifacts lib -name '*.sh' | sort)
# The top-level launcher and the original scripts should still parse.
shellcheck -x privacy-sweep.sh

echo "== python =="
python3 -m py_compile network/lib/pihole.py network/lib/adguard.py network/lib/lanprobe.py tests/mock_pihole.py tests/test_logic.py
python3 tests/test_logic.py

echo "== pihole fixture dry-run =="
out="$(bash network/pihole-tv/add-blocklists.sh --fixture tests/fixtures/pihole)"
printf '%s\n' "$out" | grep -q "Would add" || fail "fixture plan did not list a list to add"
printf '%s\n' "$out" | grep -q "Perflyst" || fail "Perflyst missing from the plan"
printf '%s\n' "$out" | grep -q "Already installed:" || fail "existing list was not recognized"
printf '%s\n' "$out" | grep -q "Would allow" || fail "keep-list was not previewed"
printf '%s\n' "$out" | grep -q "time.samsungcloudsolution.com" || fail "clock host missing from the keep preview"
log="$TMP/applied.json"
bash network/pihole-tv/add-blocklists.sh --fixture tests/fixtures/pihole --yes --apply-log "$log" >/dev/null
python3 - "$log" << 'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert "https://raw.githubusercontent.com/Perflyst/PiHoleBlocklist/master/SmartTV.txt" in data["added"]
assert "https://raw.githubusercontent.com/blocklistproject/Lists/master/smart-tv.txt" not in data["added"]
assert "time.samsungcloudsolution.com" in data["allow"]
assert "logs.roku.com" not in data["allow"]
assert data["gravity"] is True
print("fixture apply ok")
PY
brand="$(bash network/pihole-tv/add-blocklists.sh --fixture tests/fixtures/pihole --brand samsung)"
printf '%s\n' "$brand" | grep -q "native.samsung.txt" || fail "samsung brand list was not selected"
if printf '%s\n' "$brand" | grep -q "native.lgwebos.txt"; then
  fail "lg list was selected with --brand samsung"
fi
if printf '%s\n' "$brand" | grep -q "native.roku.txt"; then
  fail "roku list was selected with --brand samsung"
fi
if printf '%s\n' "$brand" | grep -q "native.amazon.txt"; then
  fail "amazon list was selected with --brand samsung"
fi
blog="$TMP/brand.json"
bash network/pihole-tv/add-blocklists.sh --fixture tests/fixtures/pihole --yes --brand samsung --apply-log "$blog" >/dev/null
python3 - "$blog" << 'PY'
import json, sys
data = json.load(open(sys.argv[1]))
joined = " ".join(data["added"])
assert "native.samsung.txt" in joined, data["added"]
assert "native.lgwebos.txt" not in joined
assert "native.roku.txt" not in joined
assert "native.amazon.txt" not in joined
print("brand apply ok")
PY
vizio="$(bash network/pihole-tv/add-blocklists.sh --fixture tests/fixtures/pihole --brand vizio)"
printf '%s\n' "$vizio" | grep -q "no HaGeZi native list" || fail "vizio did not explain the missing list"
if printf '%s\n' "$vizio" | grep -q "hagezi"; then
  fail "vizio selected a native list"
fi

echo "== pihole report fixture =="
report="$(bash network/pihole-report/weekly-report.sh --dry-run --fixture tests/fixtures/pihole)"
printf '%s\n' "$report" | grep -q "living-room-tv" || fail "report missed the TV client"
printf '%s\n' "$report" | grep -q "log-1.samsungacr.com" || fail "report missed an ACR hit"
printf '%s\n' "$report" | grep -q "scribe.logs.roku.com" || fail "report missed a Roku log host"
if printf '%s\n' "$report" | grep -q "old.samsungacr.com"; then
  fail "report included an ACR hit outside the window"
fi
printf '%s\n' "$report" | grep -q "Did not write a report file" || fail "dry-run wrote, or said it did"
state="$TMP/known.txt"
out_md="$TMP/report.md"
bash network/pihole-report/weekly-report.sh --fixture tests/fixtures/pihole --yes --state "$state" --output "$out_md" >/dev/null
[[ -f "$out_md" && -f "$state" ]] || fail "report files were not saved"
python3 - "$state" << 'PY'
import os, stat, sys
mode = stat.S_IMODE(os.stat(sys.argv[1]).st_mode)
assert mode & 0o077 == 0, mode
print("state file mode ok")
PY
second="$(bash network/pihole-report/weekly-report.sh --dry-run --fixture tests/fixtures/pihole --state "$state")"
printf '%s\n' "$second" | grep -q "No client IP in this window was absent" || fail "second run flagged known clients as new"

acr="$(bash network/pihole-tv/acr-clients.sh --dry-run --fixture tests/fixtures/pihole)"
printf '%s\n' "$acr" | grep -q "bedroom-roku" || fail "ACR report missed the Roku client"

echo "== mock Pi-hole v6 =="
python3 tests/mock_pihole.py >"$TMP/port" &
mock_pid=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  [[ -s "$TMP/port" ]] && break
  sleep 0.1
done
port="$(head -n 1 "$TMP/port")"
[[ -n "$port" ]] || fail "mock Pi-hole did not print a port"
export PIHOLE_URL="http://127.0.0.1:$port"
export PIHOLE_PASSWORD="test-secret"
unset PIHOLE_PASSWORD_FILE PIHOLE_FTL_DB PIHOLE_GRAVITY_DB PIHOLE_API_TOKEN || true
dry="$(bash network/pihole-tv/add-blocklists.sh)"
printf '%s\n' "$dry" | grep -q "Would add" || fail "live dry-run did not preview"
python3 - "$PIHOLE_URL" << 'PY'
import json, os, sys, urllib.request
base = sys.argv[1]
def get(path, sid=None):
    req = urllib.request.Request(base + path, headers={"X-FTL-SID": sid} if sid else {})
    with urllib.request.urlopen(req) as resp:
        return json.load(resp)
auth = urllib.request.Request(base + "/api/auth", data=json.dumps({"password": "test-secret"}).encode(), headers={"Content-Type": "application/json"})
with urllib.request.urlopen(auth) as resp:
    sid = json.load(resp)["session"]["sid"]
lists = get("/api/lists", sid)
addrs = [row["address"] for row in lists["lists"]]
assert addrs == ["https://raw.githubusercontent.com/blocklistproject/Lists/master/smart-tv.txt"], addrs
print("dry-run did not add a list")
PY
bash network/pihole-tv/add-blocklists.sh --yes --alphonso-regex >/dev/null
python3 - "$PIHOLE_URL" << 'PY'
import json, sys, urllib.request
base = sys.argv[1]
body = json.dumps({"password": "test-secret"}).encode()
req = urllib.request.Request(base + "/api/auth", data=body, headers={"Content-Type": "application/json"})
with urllib.request.urlopen(req) as resp:
    sid = json.load(resp)["session"]["sid"]
def get(path):
    req = urllib.request.Request(base + path, headers={"X-FTL-SID": sid})
    with urllib.request.urlopen(req) as resp:
        return json.load(resp)
addrs = [row["address"] for row in get("/api/lists")["lists"]]
assert "https://raw.githubusercontent.com/Perflyst/PiHoleBlocklist/master/SmartTV.txt" in addrs
assert "hagezi" not in " ".join(addrs)
regexes = [row["domain"] for row in get("/api/domains/deny/regex")["domains"]]
assert any("alphonso" in item for item in regexes), regexes
allows = [row["domain"] for row in get("/api/domains/allow/exact")["domains"]]
assert "time.samsungcloudsolution.com" in allows, allows
regex_allows = [row["domain"] for row in get("/api/domains/allow/regex")["domains"]]
assert any("samsungotn" in item for item in regex_allows), regex_allows
assert "time.samsungcloudsolution.com" not in regex_allows
print("v6 apply ok")
PY
bash network/pihole-tv/add-blocklists.sh --yes --brand samsung >/dev/null
python3 - "$PIHOLE_URL" << 'PY'
import json, sys, urllib.request
base = sys.argv[1]
body = json.dumps({"password": "test-secret"}).encode()
req = urllib.request.Request(base + "/api/auth", data=body, headers={"Content-Type": "application/json"})
with urllib.request.urlopen(req) as resp:
    sid = json.load(resp)["session"]["sid"]
def get(path):
    req = urllib.request.Request(base + path, headers={"X-FTL-SID": sid})
    with urllib.request.urlopen(req) as resp:
        return json.load(resp)
addrs = " ".join(row["address"] for row in get("/api/lists")["lists"])
assert "native.samsung.txt" in addrs, addrs
assert "native.lgwebos.txt" not in addrs
assert "native.roku.txt" not in addrs
assert "native.amazon.txt" not in addrs
print("brand apply on mock ok")
PY
api_report="$(bash network/pihole-report/weekly-report.sh --dry-run --days 7)"
printf '%s\n' "$api_report" | grep -q "Pi-hole privacy report" || fail "API report missing header"
printf '%s\n' "$api_report" | grep -q "Pi-hole v6 API" || fail "report did not use the v6 API"
printf '%s\n' "$api_report" | grep -q "log-1.samsungacr.com" || fail "API report missed an ACR hit"
printf '%s\n' "$api_report" | grep -q "living-room-tv" || fail "API report missed the TV name"
if printf '%s\n' "$api_report" | grep -q "old.samsungacr.com"; then
  fail "API report included an ACR hit outside the window"
fi

echo "== mock AdGuard Home =="
export ADGUARD_URL="$PIHOLE_URL"
export ADGUARD_PASSWORD="test-secret"
unset ADGUARD_PASSWORD_FILE || true
bash network/pihole-tv/add-blocklists.sh --adguard --yes --brand samsung >/dev/null
python3 - "$ADGUARD_URL" << 'PY'
import base64, json, sys, urllib.request
base = sys.argv[1]
token = base64.b64encode(b"admin:test-secret").decode()
req = urllib.request.Request(
    base + "/control/filtering/status",
    headers={"Authorization": "Basic " + token},
)
with urllib.request.urlopen(req) as resp:
    body = json.load(resp)
urls = " ".join(row["url"] for row in body["filters"])
rules = body["user_rules"]
assert "native.samsung.txt" in urls, urls
assert "native.lgwebos.txt" not in urls
assert "native.roku.txt" not in urls
assert "native.amazon.txt" not in urls
assert "@@||kept.example^" in rules, rules
assert "@@time.samsungcloudsolution.com" in rules, rules
assert "@@||samsungotn.net^" in rules, rules
assert "@@||time.samsungcloudsolution.com^" not in rules, rules
assert body.get("refreshed", 0) >= 1, body
print("adguard apply ok")
PY
ag_acr="$(bash network/pihole-tv/acr-clients.sh --adguard --dry-run --days 7)"
printf '%s\n' "$ag_acr" | grep -q "log-1.samsungacr.com" || fail "AdGuard ACR report missed samsungacr"
printf '%s\n' "$ag_acr" | grep -q "living-room-tv" || fail "AdGuard ACR report missed the TV name"
if printf '%s\n' "$ag_acr" | grep -q "old.samsungacr.com"; then
  fail "AdGuard ACR report included a hit outside the window"
fi
unset ADGUARD_URL ADGUARD_PASSWORD

kill "$mock_pid" 2>/dev/null || true
wait "$mock_pid" 2>/dev/null || true
unset PIHOLE_URL PIHOLE_PASSWORD

echo "== browser sweep =="
fake="$TMP/home"
mkdir -p "$fake/.config/google-chrome/Default/Cache"
mkdir -p "$fake/.mozilla/firefox/abc.default"
printf 'bookmarks-stay\n' > "$fake/.config/google-chrome/Default/Bookmarks"
printf 'history\n' > "$fake/.config/google-chrome/Default/History"
printf 'cookie\n' > "$fake/.config/google-chrome/Default/Cookies"
printf 'cached\n' > "$fake/.config/google-chrome/Default/Cache/payload"
printf '%s\n' '[Profile0]' 'Path=abc.default' > "$fake/.mozilla/firefox/profiles.ini"
python3 - "$fake/.mozilla/firefox/abc.default/places.sqlite" << 'PY'
import sqlite3, sys
con = sqlite3.connect(sys.argv[1])
con.executescript("""
CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, foreign_count INTEGER);
CREATE TABLE moz_historyvisits (id INTEGER PRIMARY KEY, place_id INTEGER);
CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, fk INTEGER, title TEXT);
CREATE TABLE moz_inputhistory (place_id INTEGER, input TEXT);
INSERT INTO moz_places VALUES (1, 'https://keep.example/', 1);
INSERT INTO moz_places VALUES (2, 'https://drop.example/', 0);
INSERT INTO moz_bookmarks VALUES (1, 1, 'Keep me');
INSERT INTO moz_historyvisits VALUES (1, 1);
INSERT INTO moz_historyvisits VALUES (2, 2);
""")
con.commit()
PY
printf 'cookie\n' > "$fake/.mozilla/firefox/abc.default/cookies.sqlite"
mkdir -p "$fake/.mozilla/firefox/abc.default/cache2"
printf 'cached\n' > "$fake/.mozilla/firefox/abc.default/cache2/payload"

HOME="$fake" bash browsers/clear-browsers.sh --dry-run --only chrome >/dev/null
[[ -f "$fake/.config/google-chrome/Default/History" ]] || fail "dry-run deleted Chrome history"
HOME="$fake" PRIVACY_SWEEP_ASSUME_OPEN=chrome bash browsers/clear-browsers.sh --yes --only chrome >/dev/null && fail "open Chrome was not refused" || true
status=0
HOME="$fake" PRIVACY_SWEEP_ASSUME_OPEN=chrome bash browsers/clear-browsers.sh --yes --only chrome >/dev/null || status=$?
[[ "$status" -eq 2 ]] || fail "open Chrome exit status was $status"
[[ -f "$fake/.config/google-chrome/Default/History" ]] || fail "open Chrome lost its history"
HOME="$fake" bash browsers/clear-browsers.sh --yes --only chrome,firefox >/dev/null
[[ ! -f "$fake/.config/google-chrome/Default/History" ]] || fail "Chrome history remained"
[[ ! -f "$fake/.config/google-chrome/Default/Cookies" ]] || fail "Chrome cookies remained"
[[ ! -f "$fake/.config/google-chrome/Default/Cache/payload" ]] || fail "Chrome cache remained"
[[ -f "$fake/.config/google-chrome/Default/Bookmarks" ]] || fail "Chrome bookmarks were deleted"
python3 - "$fake/.mozilla/firefox/abc.default/places.sqlite" << 'PY'
import sqlite3, sys
con = sqlite3.connect(sys.argv[1])
titles = [row[0] for row in con.execute("SELECT title FROM moz_bookmarks")]
assert titles == ["Keep me"], titles
left = [row[0] for row in con.execute("SELECT url FROM moz_places")]
assert left == ["https://keep.example/"], left
assert con.execute("SELECT COUNT(*) FROM moz_historyvisits").fetchone()[0] == 0
print("firefox bookmarks kept")
PY
[[ ! -f "$fake/.mozilla/firefox/abc.default/cookies.sqlite" ]] || fail "Firefox cookies remained"
[[ ! -e "$fake/.mozilla/firefox/abc.default/cache2/payload" ]] || fail "Firefox cache remained"

linkhome="$TMP/linkhome"
mkdir -p "$linkhome/.config/google-chrome/Default" "$TMP/outside"
printf 'secret\n' > "$TMP/outside/secret"
ln -s "$TMP/outside" "$linkhome/.config/google-chrome/Default/Cache"
printf 'h\n' > "$linkhome/.config/google-chrome/Default/History"
HOME="$linkhome" bash browsers/clear-browsers.sh --yes --only chrome >/dev/null
[[ -f "$TMP/outside/secret" ]] || fail "followed a cache symlink outside home"
[[ ! -f "$linkhome/.config/google-chrome/Default/History" ]] || fail "in-home history was not cleared"

echo "== forget-wifi =="
export PATH="$ROOT/tests/fakebin:$PATH"
export NMCLI_LOG="$TMP/nmcli.log"
: > "$NMCLI_LOG"
dry_wifi="$(bash linux/forget-wifi.sh --dry-run)"
printf '%s\n' "$dry_wifi" | grep -q "Would forget: Cafe" || fail "Cafe was not listed"
printf '%s\n' "$dry_wifi" | grep -q "Would forget: My:Net" || fail "escaped nmcli name was parsed wrong"
printf '%s\n' "$dry_wifi" | grep -q "In use, will keep: HomeWifi" || fail "active network was not kept"
[[ ! -s "$NMCLI_LOG" ]] || fail "dry-run deleted a network"
printf 'n\n' | bash linux/forget-wifi.sh >/dev/null
[[ ! -s "$NMCLI_LOG" ]] || fail "answering no still deleted a network"
bash linux/forget-wifi.sh --yes >/dev/null
grep -q "connection delete id Cafe" "$NMCLI_LOG" || fail "Cafe was not deleted"
grep -q "connection delete id My:Net" "$NMCLI_LOG" || fail "My:Net was not deleted"
if grep -q "HomeWifi" "$NMCLI_LOG"; then
  fail "the active network was deleted"
fi
: > "$NMCLI_LOG"
bash linux/forget-wifi.sh --yes --include-current >/dev/null
grep -q "HomeWifi" "$NMCLI_LOG" || fail "include-current did not forget the active network"
unset NMCLI_LOG

echo "== audit is report-only =="
# User-facing text may name wipe tools. Fail on actual delete/overwrite commands.
if grep -nE '(^|[;&|`(]|\$\()[[:space:]]*(sudo[[:space:]]+)?(rm|rmdir|shred|wipefs|dd)[[:space:]]' audit/*.sh; then
  fail "audit shell scripts contain a delete command"
fi
if grep -nE 'Remove-Item|Clear-Content|vssadmin[[:space:]]+delete|cipher[[:space:]]+/w' audit/*.ps1; then
  fail "audit powershell deletes or wipes"
fi
if grep -R -nE 'vssadmin[[:space:]]+delete|deletelocalsnapshots|delete[[:space:]]+shadows' \
  audit hdd-free-space \
  linux/clear-all.sh macos/clear-all.sh windows/clear-all.ps1 \
  privacy-sweep.sh privacy-sweep.ps1; then
  fail "recovery purge command is on the default sweep path"
fi
if grep -nE 'recovery-purge|browser-deep|memory-residue|local-artifacts|purge-vss|clear-browser-deep' \
  linux/clear-all.sh macos/clear-all.sh windows/clear-all.ps1; then
  fail "clear-all references an opt-in module"
fi
if grep -nE 'hdd-free-space|wipe-linux|wipe-windows|cipher /w' \
  privacy-sweep.sh privacy-sweep.ps1 \
  linux/clear-all.sh macos/clear-all.sh windows/clear-all.ps1; then
  fail "free-space wipe is on a default clear path"
fi
sentinel="$HOME/.privacy-sweep-audit-sentinel"
printf 'keep\n' > "$sentinel"
before="$(stat -c %Y "$sentinel")"
live_audit="$(bash audit/audit-linux.sh)"
after="$(stat -c %Y "$sentinel")"
[[ "$before" == "$after" ]] || fail "audit changed a file"
rm -f "$sentinel"
printf '%s\n' "$live_audit" | grep -q "Swap entries" || fail "linux audit missed swap"
printf '%s\n' "$live_audit" | grep -q "LUKS" || fail "linux audit missed LUKS"
printf '%s\n' "$live_audit" | grep -q "Wipe-tool remnants" || fail "linux audit missed remnant scan"
bash audit/audit.sh --dry-run >/dev/null
bash audit/audit-macos.sh >/dev/null && fail "macOS audit ran on Linux" || true
status=0
bash audit/audit-macos.sh >/dev/null || status=$?
[[ "$status" -eq 1 ]] || fail "macOS audit should refuse Linux (status $status)"

fakeh="$TMP/audit-home"
mkdir -p "$fakeh/Pictures/Screenshots" "$fakeh/.config" "$fakeh/.local/share"
printf 'pixels\n' > "$fakeh/Pictures/Screenshots/ignored-name.png"
printf '%s\n' 'XDG_PICTURES_DIR="$HOME/Pictures"' > "$fakeh/.config/user-dirs.dirs"
printf '%s\n' '<bookmark href="file:///secret"></bookmark>' > "$fakeh/.local/share/recently-used.xbel"
report="$(HOME="$fakeh" XDG_CONFIG_HOME="$fakeh/.config" XDG_DATA_HOME="$fakeh/.local/share" XDG_CACHE_HOME="$fakeh/.cache" bash audit/audit-linux.sh)"
printf '%s\n' "$report" | grep -q "Screenshot folders" || fail "screenshot section missing"
printf '%s\n' "$report" | grep -A3 "Path: $fakeh/Pictures/Screenshots" | grep -q "Files: 1" || fail "screenshot count"
if printf '%s\n' "$report" | grep -q "ignored-name"; then
  fail "screenshot file name was printed"
fi
if printf '%s\n' "$report" | grep -q "file:///secret"; then
  fail "recent document URI was printed"
fi
printf '%s\n' "$report" | grep -q "Bookmark entries: 1" || fail "recently-used.xbel was not counted"
printf '%s\n' "$report" | grep -q "systemd journal" || fail "journal section missing"
printf '%s\n' "$report" | grep -q "Journal messages are not printed" || fail "journal note missing"
printf '%s\n' "$report" | grep -q "/var/log/wtmp" || fail "wtmp path missing"
printf '%s\n' "$report" | grep -q "/var/log/lastlog" || fail "lastlog path missing"
printf '%s\n' "$report" | grep -Eq 'no crontab|commands not printed|could not be checked|crontab: not installed' || fail "crontab presence missing"
grep -q 'crontab -l 2>&1 >/dev/null' audit/audit-linux.sh || fail "crontab listing is not discarded"
if grep -nE 'journalctl --' audit/audit-linux.sh | grep -v -- '--disk-usage'; then
  fail "journalctl is used for more than disk usage"
fi
if grep -nE '(^|[[:space:]])last([[:space:]]|$)' audit/audit-linux.sh; then
  fail "audit would run last"
fi
grep -q '/private/var/db/diagnostics' audit/audit-macos.sh || fail "unified log path missing"
grep -q 'knowledgeC.db' audit/audit-macos.sh || fail "knowledgeC path missing"
grep -q '/private/var/db/biome' audit/audit-macos.sh || fail "Biome path missing"
grep -q '/.fseventsd' audit/audit-macos.sh || fail "FSEvents path missing"
if grep -n 'knowledgeC.db' audit/audit-macos.sh | grep -q sqlite3; then
  fail "knowledgeC would be queried"
fi
if grep -n 'log show' audit/audit-macos.sh | grep -v 'does not run'; then
  fail "unified log would be dumped"
fi
for needle in AppCompatCache 'Amcache.hve' 'SRUDB.dat' UserAssist BagMRU 'Services\bam' 'Services\dam'; do
  grep -F -q "$needle" audit/audit-windows.ps1 || fail "windows audit missing $needle"
done
if grep -nE 'reg (export|save|query)|Remove-Item|Set-Content|Out-File' audit/audit-windows.ps1; then
  fail "windows audit would export or write"
fi
grep -q 'What cleaning cannot do' README.md audit/README.md || fail "cleaning limit section missing"
grep -q 'after the program file has been deleted' audit/README.md || fail "execution-store note missing"

echo "== extra audits are wired in and report-only =="
grep -q 'audit-extra-macos.sh' audit/audit-macos.sh || fail "macOS audit does not run the extra report"
grep -q 'audit-extra-linux.sh' audit/audit-linux.sh || fail "Linux audit does not run the extra report"
grep -q 'audit-extra-windows.ps1' audit/audit-windows.ps1 || fail "Windows audit does not run the extra report"
for needle in 'CoreAIPlatform.00' 'ConsoleHost_history.txt' TypedPaths WordWheelQuery MountPoints2 'Terminal Server Client' 'setupapi.dev.log' RegBack 'MobileSync\Backup' 'Microsoft\Credentials' 'Login Data' 'TabState' 'WindowState' 'Windows\WER' 'rasphone.pbk'; do
  grep -F -q "$needle" audit/audit-extra-windows.ps1 || fail "windows extra audit missing $needle"
done
if grep -nE 'reg (export|save|query)|Remove-Item|Set-Content|Out-File|Add-Content' audit/audit-extra-windows.ps1; then
  fail "windows extra audit would export or write"
fi
for needle in 'chat.db' 'com.apple.Bluetooth.plist' 'com.apple.sharingd.plist' '.zsh_sessions' 'known_hosts' 'MobileSync/Backup' 'login.keychain-db' 'Web Data' 'group.com.apple.notes' 'Photos.sqlite' 'Application Support/Signal' 'Application Support/Discord'; do
  grep -F -q "$needle" audit/audit-extra-macos.sh || fail "macOS extra audit missing $needle"
done
if grep -nE '(sqlite3|strings|cat|plutil|defaults)[[:space:]].*(chat\.db|Bluetooth|sharingd)' audit/audit-extra-macos.sh; then
  fail "macOS extra audit would read Messages or Bluetooth contents"
fi
for needle in '/var/log/apt/history.log' '/var/log/dpkg.log' '/var/lib/bluetooth' 'keyrings' 'known_hosts' '/timeshift' '/var/crash' '/var/lib/iwd' '/etc/wpa_supplicant' 'baloo' 'tracker3' 'Signal' 'discord'; do
  grep -F -q "$needle" audit/audit-extra-linux.sh || fail "Linux extra audit missing $needle"
done
extra_home="$TMP/extra-home"
mkdir -p "$extra_home/.ssh"
printf '%s\n' 'host-name-must-not-print ssh-ed25519 AAAA' > "$extra_home/.ssh/known_hosts"
printf '%s\n' ':ls secret-vim-command' > "$extra_home/.viminfo"
extra="$(HOME="$extra_home" XDG_DATA_HOME="$extra_home/.local/share" XDG_CONFIG_HOME="$extra_home/.config" bash audit/audit-extra-linux.sh)"
printf '%s\n' "$extra" | grep -A3 "known_hosts" | grep -q "Lines: 1" || fail "known_hosts line count"
if printf '%s\n' "$extra" | grep -qE 'host-name-must-not-print|secret-vim-command'; then
  fail "extra audit printed file contents"
fi
printf '%s\n' "$extra" | grep -q "Nothing here is deleted" || fail "extra audit missing the report-only note"

echo "== lan dry-run =="
lan="$(bash network/router-hygiene/check-lan.sh --dry-run)"
printf '%s\n' "$lan" | grep -q "Gateway:" || fail "router check missed the gateway line"
printf '%s\n' "$lan" | grep -q "No probe was sent" || fail "dry-run sent or forgot to say it didn't"
inv="$(bash network/device-inventory/inventory.sh --dry-run)"
printf '%s\n' "$inv" | grep -q "LAN inventory" || fail "inventory dry-run produced no report"
printf '%s\n' "$inv" | grep -q "Did not send mDNS" || fail "inventory dry-run was not passive"

echo "== android permission report =="
fix="$TMP/adb"
mkdir -p "$fix"
printf '%s\n' 'com.example.reader/com.example.reader.Service' > "$fix/shell_settings_get_secure_enabled_accessibility_services"
printf '%s\n' 'com.example.reader/com.example.reader.Listener' > "$fix/shell_settings_get_secure_enabled_notification_listeners"
printf '%s\n' 'Enabled Device Admins: com.example.admin' > "$fix/shell_dumpsys_device_policy"
for op in READ_SMS RECEIVE_SMS READ_CALL_LOG WRITE_CALL_LOG PROCESS_OUTGOING_CALLS SYSTEM_ALERT_WINDOW; do
  printf '%s\n' "Uid mode: com.example.reader allow" > "$fix/shell_cmd_appops_query-op_${op}_allow"
done
printf '%s\n' 'package:com.play.app installer=com.android.vending' 'package:com.side.app installer=null' > "$fix/shell_pm_list_packages_-i_-3"
android="$(PRIVACY_SWEEP_ADB_FIXTURE="$fix" bash android/audit-permissions.sh --dry-run)"
printf '%s\n' "$android" | grep -q "com.example.reader" || fail "accessibility service missing"
printf '%s\n' "$android" | grep -q "FLAG    com.side.app" || fail "sideload was not flagged"
printf '%s\n' "$android" | grep -q "play    com.play.app" || fail "Play install was not recognized"
printf '%s\n' "$android" | grep -q "No packages were removed" || fail "report did not say it was read-only"

echo "== android bloat report =="
bfix="$TMP/adb-bloat"
mkdir -p "$bfix"
printf '%s\n' \
  'package:com.example.bloat' \
  'package:com.example.risky' \
  'package:com.example.core' \
  'package:com.example.notlisted' \
  > "$bfix/shell_pm_list_packages"
printf '%s\n' 'package:com.example.risky' > "$bfix/shell_pm_list_packages_-d"
cat > "$TMP/uad_lists.json" << 'JSON'
{"com.example.bloat":{"list":"Oem","description":"Vendor promo app.\nSafe to remove.","dependencies":[],"neededBy":[],"labels":[],"removal":"Recommended"},
 "com.example.risky":{"list":"Google","description":"Sync helper.","dependencies":[],"neededBy":[],"labels":[],"removal":"Advanced"},
 "com.example.core":{"list":"Aosp","description":"System UI.","dependencies":[],"neededBy":[],"labels":[],"removal":"Unsafe"},
 "com.example.absent":{"list":"Misc","description":"Not on device.","dependencies":[],"neededBy":[],"labels":[],"removal":"Recommended"}}
JSON
bloat="$(PRIVACY_SWEEP_ADB_FIXTURE="$bfix" bash android/audit-bloat.sh --dry-run --list "$TMP/uad_lists.json")"
printf '%s\n' "$bloat" | grep -q "on   com.example.bloat  \[Oem\]" || fail "recommended package was not listed"
printf '%s\n' "$bloat" | grep -q "Vendor promo app. Safe to remove." || fail "description was not flattened"
printf '%s\n' "$bloat" | grep -q "off  com.example.risky" || fail "disabled package was not marked off"
printf '%s\n' "$bloat" | grep -q "Not shown: Unsafe (1)" || fail "unsafe count was not summarized"
if printf '%s\n' "$bloat" | grep -q "com.example.absent\|com.example.notlisted"; then
  fail "bloat report listed a package that should not match"
fi
printf '%s\n' "$bloat" | grep -q "No packages were removed" || fail "bloat report did not say it was read-only"
bloat_all="$(PRIVACY_SWEEP_ADB_FIXTURE="$bfix" bash android/audit-bloat.sh --all --list "$TMP/uad_lists.json")"
printf '%s\n' "$bloat_all" | grep -q "on   com.example.core" || fail "--all did not show unsafe"
printf 'not json' > "$TMP/bad.json"
if PRIVACY_SWEEP_ADB_FIXTURE="$bfix" bash android/audit-bloat.sh --list "$TMP/bad.json" >/dev/null 2>&1; then
  fail "bad list did not fail"
fi
if grep -nE 'pm disable|pm uninstall|pm hide|cmd package' android/audit-bloat.sh; then
  fail "audit-bloat.sh contains a package-changing command"
fi
if [[ -f android/uad_lists.json ]] || git ls-files | grep -q 'uad_lists.json'; then
  fail "the GPL debloat list must not be committed"
fi

echo "== android tv report =="
tvfix="$TMP/adb-tv"
mkdir -p "$tvfix"
printf '%s\n' \
  'package:com.google.android.feedback' \
  'package:com.google.android.tvrecommendations' \
  'package:com.amazon.tv.acr' \
  'package:com.example.player' \
  'package:com.google.android.adservices.api' \
  > "$tvfix/shell_pm_list_packages"
printf '%s\n' \
  'package:com.google.android.feedback' \
  'package:com.google.android.tvrecommendations' \
  'package:com.example.player' \
  > "$tvfix/shell_pm_list_packages_-e"
tv="$(PRIVACY_SWEEP_ADB_FIXTURE="$tvfix" bash android-tv/audit-tv.sh --dry-run)"
printf '%s\n' "$tv" | grep -q "FLAG  com.google.android.feedback" || fail "feedback package was not flagged"
printf '%s\n' "$tv" | grep -q "FLAG  com.google.android.tvrecommendations" || fail "content row was not flagged"
printf '%s\n' "$tv" | grep -q "off   com.amazon.tv.acr" || fail "disabled ACR package was not marked off"
printf '%s\n' "$tv" | grep -q "off   com.google.android.adservices.api" || fail "disabled ad package was not marked off"
printf '%s\n' 'package:com.google.android.apps.wellbeing' >> "$tvfix/shell_pm_list_packages"
tv="$(PRIVACY_SWEEP_ADB_FIXTURE="$tvfix" bash android-tv/audit-tv.sh --dry-run)"
printf '%s\n' "$tv" | grep -q "present  com.google.android.apps.wellbeing" || fail "wellbeing package was not reported"
printf '%s\n' "$tv" | grep -q "absent   com.samsung.android.forest" || fail "forest package was not reported absent"
printf '%s\n' "$tv" | grep -q "absent   com.google.android.apps.turbo" || fail "turbo package was not reported absent"
printf '%s\n' "$tv" | grep -q "No packages were disabled" || fail "android-tv report did not say it was read-only"
if grep -nE 'pm disable|pm uninstall|pm hide|cmd package' android-tv/audit-tv.sh; then
  fail "audit-tv.sh contains a package-changing command"
fi
if grep -n 'audit-tv' privacy-sweep.sh linux/clear-all.sh macos/clear-all.sh; then
  fail "audit-tv.sh is referenced by a clear-all path"
fi

echo "== media type =="
# shellcheck source=../hdd-free-space/media-type.sh
source "$ROOT/hdd-free-space/media-type.sh"
[[ "$(disk_from_name /dev/sda1)" == "sda" ]] || fail "sda1 did not map to sda"
[[ "$(disk_from_name nvme0n1p3)" == "nvme0n1" ]] || fail "nvme partition did not map to the disk"
[[ "$(disk_from_name nvme0n1)" == "nvme0n1" ]] || fail "nvme disk name was rewritten"
[[ "$(disk_from_name mmcblk0p1)" == "mmcblk0" ]] || fail "mmc partition did not map to the disk"
sysblock="$TMP/sysblock"
mkdir -p "$sysblock/sda/queue" "$sysblock/nvme0n1/queue" "$sysblock/mystery/queue"
printf '1\n' > "$sysblock/sda/queue/rotational"
printf '0\n' > "$sysblock/nvme0n1/queue/rotational"
printf 'x\n' > "$sysblock/mystery/queue/rotational"
PRIVACY_SWEEP_SYS_BLOCK="$sysblock"
set_media_kind_for_disk sda
[[ "$MEDIA_KIND" == "hdd" ]] || fail "sda was not an hdd ($MEDIA_KIND)"
set_media_kind_for_disk nvme0n1
[[ "$MEDIA_KIND" == "ssd" ]] || fail "nvme was not an ssd ($MEDIA_KIND)"
set_media_kind_for_disk mystery
[[ "$MEDIA_KIND" == "unknown" ]] || fail "bad rotational flag was not unknown"
set_media_kind_for_disk missing
[[ "$MEDIA_KIND" == "unknown" ]] || fail "missing disk was not unknown"
unset PRIVACY_SWEEP_SYS_BLOCK MEDIA_KIND MEDIA_REASON

echo "== remnant name scan =="
rem="$TMP/remnants"
mkdir -p "$rem/EFSTMPWP" "$rem/!FSTMPWP" "$rem/privacy-sweep-free-space-fill" "$rem/sub/deep/EFSTMPWP"
printf 'SECRET-BYTES\n' > "$rem/EFSTMPWP/payload"
printf 'SECRET-Z\n' > "$rem/zzzzzzzz.txt"
printf 'Z\n' > "$rem/ZZZZZZZZ.dat"
printf 'short\n' > "$rem/zzzzzzz.txt"
printf 'notes\n' > "$rem/notes.txt"
printf 'nope\n' > "$rem/not-EFSTMPWP"
: > "$rem/SDELTEMP"
scan="$(bash audit/scan-remnants.sh --root "$rem" --max-depth 2)"
printf '%s\n' "$scan" | grep -q "Count: 6" || fail "remnant count was wrong: $scan"
printf '%s\n' "$scan" | grep -q "EFSTMPWP" || fail "EFSTMPWP missing"
printf '%s\n' "$scan" | grep -F -q '!FSTMPWP' || fail "!FSTMPWP missing"
printf '%s\n' "$scan" | grep -q "SDELTEMP" || fail "SDELTEMP missing"
printf '%s\n' "$scan" | grep -q "zzzzzzzz.txt" || fail "eight-z name missing"
printf '%s\n' "$scan" | grep -q "ZZZZZZZZ.dat" || fail "upper-case z name missing"
printf '%s\n' "$scan" | grep -q "privacy-sweep-free-space-fill" || fail "fill directory missing"
if printf '%s\n' "$scan" | grep -q 'SECRET-BYTES\|SECRET-Z\|/notes.txt\|/not-EFSTMPWP\|/zzzzzzz.txt\|/sub/deep'; then
  fail "remnant scan leaked contents or a non-match: $scan"
fi

echo "== linux recovery fixture =="
lfix="$TMP/linux-recovery"
mkdir -p "$lfix/proc" "$lfix/etc" "$lfix/EFSTMPWP"
printf 'SECRET-SWAP\n' > "$lfix/swapfile"
cat > "$lfix/proc/swaps" << EOF
Filename				Type		Size		Used		Priority
$lfix/swapfile                               file		4096		0		-2
EOF
cp "$ROOT/tests/fixtures/recovery/crypttab" "$lfix/etc/crypttab"
cp "$ROOT/tests/fixtures/recovery/lsblk-crypt.txt" "$lfix/lsblk-crypt.txt"
cp "$ROOT/tests/fixtures/recovery/cryptsetup-status.txt" "$lfix/cryptsetup-status.txt"
printf 'SECRET-BYTES\n' > "$lfix/EFSTMPWP/payload"
lout="$(PRIVACY_SWEEP_RECOVERY_ROOT="$lfix" bash audit/audit-recovery-linux.sh)"
printf '%s\n' "$lout" | grep -q "crypttab name: cryptroot" || fail "crypttab name missing"
printf '%s\n' "$lout" | grep -q "Active crypt device: cryptroot" || fail "mapper name missing"
printf '%s\n' "$lout" | grep -q "LUKS2" || fail "LUKS type missing"
printf '%s\n' "$lout" | grep -q "aes-xts-plain64" || fail "cipher missing"
printf '%s\n' "$lout" | grep -q "/dev/sda2" || fail "LUKS device missing"
printf '%s\n' "$lout" | grep -q "Swap entries: 1" || fail "swap entry missing"
printf '%s\n' "$lout" | grep -q "$lfix/swapfile" || fail "swap path missing"
printf '%s\n' "$lout" | grep -q "EFSTMPWP" || fail "linux recovery missed a remnant"
if printf '%s\n' "$lout" | grep -q 'should-not-print-keyfile\|SUPERSECRETKEY\|keyring\|SECRET-SWAP\|SECRET-BYTES'; then
  fail "linux recovery printed a key or file contents: $lout"
fi
unset PRIVACY_SWEEP_RECOVERY_ROOT

echo "== macOS recovery fixture =="
status=0
bash audit/audit-recovery-macos.sh >/dev/null 2>&1 || status=$?
[[ "$status" -eq 1 ]] || fail "macOS recovery should refuse Linux without a fixture (status $status)"
mfix="$TMP/macos-recovery"
mkdir -p "$mfix/Users/tester/.DocumentRevisions-V100" \
  "$mfix/Volumes/Backup/.Trashes/501" \
  "$mfix/private/var/vm" \
  "$mfix/EFSTMPWP"
printf 'SECRET-DOC\n' > "$mfix/Users/tester/.DocumentRevisions-V100/Secret Diary.txt"
printf 'x\n' > "$mfix/Volumes/Backup/.Trashes/501/deleted-secret.pdf"
printf 'SECRET-SLEEP\n' > "$mfix/private/var/vm/sleepimage"
printf 'SECRET-SWAPFILE\n' > "$mfix/private/var/vm/swapfile0"
printf 'SECRET-BYTES\n' > "$mfix/EFSTMPWP/payload"
export TMUTIL_LOG="$TMP/tmutil.log"
export FDESETUP_LOG="$TMP/fdesetup.log"
: > "$TMUTIL_LOG"
: > "$FDESETUP_LOG"
mout="$(PRIVACY_SWEEP_RECOVERY_ROOT="$mfix" bash audit/audit-recovery-macos.sh)"
printf '%s\n' "$mout" | grep -q "Local snapshot count: 1" || fail "snapshot count missing: $mout"
printf '%s\n' "$mout" | grep -q "com.apple.TimeMachine.2026-10-01-120000.local" || fail "snapshot name missing"
printf '%s\n' "$mout" | grep -q "2026-10-01-120000" || fail "snapshot date missing"
printf '%s\n' "$mout" | grep -q "FileVault is On." || fail "FileVault status missing"
printf '%s\n' "$mout" | grep -q "Files: 1" || fail "Document Revisions count missing"
printf '%s\n' "$mout" | grep -q ".DocumentRevisions-V100" || fail "Document Revisions path missing"
printf '%s\n' "$mout" | grep -q ".Trashes" || fail "external Trash path missing"
printf '%s\n' "$mout" | grep -q "sleepimage" || fail "sleepimage path missing"
printf '%s\n' "$mout" | grep -q "Present: yes" || fail "sleepimage was not present"
grep -q "listlocalsnapshots /" "$TMUTIL_LOG" || fail "tmutil listlocalsnapshots was not called"
grep -q "listlocalsnapshotdates /" "$TMUTIL_LOG" || fail "tmutil listlocalsnapshotdates was not called"
if grep -q 'delete' "$TMUTIL_LOG"; then
  fail "tmutil was asked to delete: $(cat "$TMUTIL_LOG")"
fi
grep -q '^status$' "$FDESETUP_LOG" || fail "fdesetup status was not called"
if printf '%s\n' "$mout" | grep -q 'ABCD-EFGH\|SECRET-DOC\|Secret Diary\|deleted-secret\|SECRET-SLEEP\|SECRET-SWAPFILE\|SECRET-BYTES'; then
  fail "macOS recovery printed a secret or a document name: $mout"
fi
unset TMUTIL_LOG FDESETUP_LOG PRIVACY_SWEEP_RECOVERY_ROOT

echo "== hdd free-space decisions =="
vol="$TMP/vol"
mkdir -p "$vol"
printf 'keep\n' > "$vol/keep.txt"
chmod +x "$ROOT/tests/fakebin/cipher" "$ROOT/tests/fakebin/vssadmin" "$ROOT/tests/fakebin/manage-bde" \
  "$ROOT/tests/fakebin/tmutil" "$ROOT/tests/fakebin/fdesetup" \
  "$ROOT/hdd-free-space/"*.sh "$ROOT/audit/"*.sh
common_env=(
  PRIVACY_SWEEP_SYS_BLOCK="$sysblock"
  PRIVACY_SWEEP_MOUNT_POINT="$vol"
  PRIVACY_SWEEP_FREE_BYTES=5000000
)
dry="$(env "${common_env[@]}" PRIVACY_SWEEP_BLOCK_DEVICE=sda \
  bash hdd-free-space/wipe-linux.sh --dry-run --volume "$vol" </dev/null)"
printf '%s\n' "$dry" | grep -q "Free bytes: 5000000" || fail "dry-run missed free bytes"
printf '%s\n' "$dry" | grep -q "fill-until-full" || fail "dry-run missed the tool"
printf '%s\n' "$dry" | grep -q "Media: hdd" || fail "dry-run missed hdd"
printf '%s\n' "$dry" | grep -q "EFSTMPWP" || fail "dry-run missed the fingerprint warning"
printf '%s\n' "$dry" | grep -q "does not remove Volume Shadow Copies" || fail "dry-run missed the snapshot note"
printf '%s\n' "$dry" | grep -q "Dry run: nothing was written." || fail "dry-run did not say it wrote nothing"
[[ ! -e "$vol/privacy-sweep-free-space-fill" ]] || fail "dry-run created a fill directory"
[[ -f "$vol/keep.txt" ]] || fail "dry-run removed a user file"
status=0
ssd="$(env "${common_env[@]}" PRIVACY_SWEEP_BLOCK_DEVICE=nvme0n1 \
  bash hdd-free-space/wipe-linux.sh --yes --volume "$vol" </dev/null 2>&1)" || status=$?
[[ "$status" -eq 2 ]] || fail "SSD fill should refuse (status $status): $ssd"
printf '%s\n' "$ssd" | grep -q "theater" || fail "SSD refusal missed the theater warning"
printf '%s\n' "$ssd" | grep -q "Nothing was written." || fail "SSD refusal did not say nothing was written"
[[ ! -e "$vol/privacy-sweep-free-space-fill" ]] || fail "SSD refusal created a fill directory"
status=0
unk="$(env "${common_env[@]}" PRIVACY_SWEEP_BLOCK_DEVICE=nodisk \
  bash hdd-free-space/wipe-linux.sh --yes --volume "$vol" </dev/null 2>&1)" || status=$?
[[ "$status" -eq 2 ]] || fail "unknown media should refuse (status $status)"
cancelled="$(printf 'n\n' | env "${common_env[@]}" PRIVACY_SWEEP_BLOCK_DEVICE=sda \
  bash hdd-free-space/wipe-linux.sh --volume "$vol")"
printf '%s\n' "$cancelled" | grep -q "Cancelled. Nothing was written." || fail "answering no did not cancel"
[[ ! -e "$vol/privacy-sweep-free-space-fill" ]] || fail "answering no created a fill directory"
mkdir -p "$vol/EFSTMPWP" "$vol/sub/deep/EFSTMPWP"
printf 'SECRET-REMNANT\n' > "$vol/EFSTMPWP/payload"
sim="$(env "${common_env[@]}" PRIVACY_SWEEP_BLOCK_DEVICE=sda \
  bash hdd-free-space/wipe-linux.sh --yes --simulate --volume "$vol" </dev/null)"
printf '%s\n' "$sim" | grep -q "SIMULATION: no free-space overwrite was performed." || fail "simulate did not say so"
printf '%s\n' "$sim" | grep -q "EFSTMPWP" || fail "post-scan missed a planted remnant"
[[ -d "$vol/EFSTMPWP" ]] || fail "simulate deleted a planted remnant"
[[ ! -e "$vol/privacy-sweep-free-space-fill" ]] || fail "simulate left the fill directory"
[[ -f "$vol/keep.txt" ]] || fail "simulate removed a user file"
if printf '%s\n' "$sim" | grep -q 'SECRET-REMNANT\|/sub/deep'; then
  fail "post-scan leaked contents or a deep path: $sim"
fi
override="$(env "${common_env[@]}" PRIVACY_SWEEP_BLOCK_DEVICE=nvme0n1 \
  bash hdd-free-space/wipe-linux.sh --dry-run --i-know-this-is-ssd --volume "$vol" </dev/null)"
printf '%s\n' "$override" | grep -q "theater" || fail "SSD override dry-run missed the warning"
printf '%s\n' "$override" | grep -q "Dry run: nothing was written." || fail "SSD override dry-run wrote or said it did"
[[ ! -e "$vol/privacy-sweep-free-space-fill" ]] || fail "SSD override dry-run created a fill directory"
bash hdd-free-space/wipe-macos.sh --dry-run >/dev/null
status=0
bash hdd-free-space/wipe-macos.sh --yes >/dev/null 2>&1 || status=$?
[[ "$status" -eq 2 ]] || fail "macOS wipe --yes should refuse (status $status)"
# Live detection, still a dry run: this VM's virtual disks may claim to be rotational.
status=0
live_wipe="$(bash hdd-free-space/wipe-linux.sh --dry-run --volume "$vol" </dev/null 2>&1)" || status=$?
[[ "$status" -eq 0 || "$status" -eq 2 ]] || fail "live dry-run status $status: $live_wipe"
printf '%s\n' "$live_wipe" | grep -q "Free bytes:" || fail "live dry-run missed free bytes"
printf '%s\n' "$live_wipe" | grep -q "Media:" || fail "live dry-run missed media"
[[ ! -e "$vol/privacy-sweep-free-space-fill" ]] || fail "live dry-run created a fill directory"
unset PRIVACY_SWEEP_SYS_BLOCK PRIVACY_SWEEP_MOUNT_POINT PRIVACY_SWEEP_FREE_BYTES \
  PRIVACY_SWEEP_BLOCK_DEVICE PRIVACY_SWEEP_MEDIA_TYPE PRIVACY_SWEEP_WIPE_SIMULATE || true

echo "== windows recovery and wipe fixtures =="
if ! command -v pwsh >/dev/null 2>&1; then
  fail "pwsh is not installed; Windows recovery fixtures were not run"
fi
export VSSADMIN_LOG="$TMP/vssadmin.log"
export MANAGEBDE_LOG="$TMP/manage-bde.log"
export CIPHER_LOG="$TMP/cipher.log"
: > "$VSSADMIN_LOG"
: > "$MANAGEBDE_LOG"
: > "$CIPHER_LOG"
wfix="$TMP/windows-recovery"
drive="$wfix/drives/C"
mkdir -p "$drive/\$Recycle.Bin/S-1-5-21-100" "$drive/\$Recycle.Bin/S-1-5-21-200" \
  "$drive/Windows" \
  "$drive/ProgramData/Microsoft/Search/Data/Applications/Windows" \
  "$drive/Users/me/AppData/Local/Microsoft/Windows/Explorer" \
  "$drive/EFSTMPWP" "$drive/sub/deep/EFSTMPWP"
printf 'SECRET-ORIGINAL-PATH\n' > "$drive/\$Recycle.Bin/S-1-5-21-100/\$Iabc"
printf 'data' > "$drive/\$Recycle.Bin/S-1-5-21-100/\$Rabc"
printf 'SECRET-ORIGINAL-PATH\n' > "$drive/\$Recycle.Bin/S-1-5-21-200/\$Ione"
printf 'SECRET-ORIGINAL-PATH\n' > "$drive/\$Recycle.Bin/S-1-5-21-200/\$Itwo"
printf 'keep\n' > "$drive/\$Recycle.Bin/desktop.ini"
printf 'SECRET-PAGEFILE' > "$drive/pagefile.sys"
printf 'SECRET-HIBER' > "$drive/hiberfil.sys"
printf 'SECRET-DUMP' > "$drive/Windows/MEMORY.DMP"
printf 'SECRET-INDEX' > "$drive/ProgramData/Microsoft/Search/Data/Applications/Windows/Windows.edb"
printf 'SECRET-THUMB' > "$drive/Users/me/AppData/Local/Microsoft/Windows/Explorer/thumbcache_32.db"
printf 'SECRET-THUMB' > "$drive/Users/me/AppData/Local/Microsoft/Windows/Explorer/thumbcache_96.db"
printf 'SECRET-ICON' > "$drive/Users/me/AppData/Local/Microsoft/Windows/Explorer/iconcache_32.db"
printf 'SECRET-BYTES\n' > "$drive/EFSTMPWP/payload"
: > "$drive/SDELTEMP"
printf 'z\n' > "$drive/zzzzzzzzzzzz.txt"
cp "$ROOT/tests/fixtures/recovery/vssadmin-shadows.txt" "$wfix/vssadmin-shadows.txt"
cp "$ROOT/tests/fixtures/recovery/vssadmin-shadowstorage.txt" "$wfix/vssadmin-shadowstorage.txt"
cp "$ROOT/tests/fixtures/recovery/manage-bde.txt" "$wfix/manage-bde.txt"
wout="$(PRIVACY_SWEEP_RECOVERY_ROOT="$wfix" pwsh -NoProfile -NonInteractive -File "$ROOT/audit/audit-recovery-windows.ps1")"
printf '%s\n' "$wout" | grep -q "Shadow copies: 2" || fail "shadow count missing: $wout"
printf '%s\n' "$wout" | grep -q "HarddiskVolumeShadowCopy1" || fail "shadow path missing"
printf '%s\n' "$wout" | grep -q "1.5 GB" || fail "shadow storage size missing"
printf '%s\n' "$wout" | grep -q "SID folder: S-1-5-21-100" || fail "SID folder missing"
printf '%s\n' "$wout" | grep -q '\$I count: 1' || fail "first SID \$I count missing: $wout"
printf '%s\n' "$wout" | grep -q '\$R count: 1' || fail "first SID \$R count missing"
printf '%s\n' "$wout" | grep -q '\$R bytes: 4' || fail "recycle payload size missing"
printf '%s\n' "$wout" | grep -q '\$I count: 2' || fail "second SID \$I count missing"
printf '%s\n' "$wout" | grep -q "Bytes: 15" || fail "pagefile size missing"
printf '%s\n' "$wout" | grep -q "Windows.edb" || fail "search index path missing"
printf '%s\n' "$wout" | grep -q "Windows.db" || fail "Windows.db path missing"
printf '%s\n' "$wout" | grep -q "Count: 2" || fail "thumbcache count missing: $wout"
printf '%s\n' "$wout" | grep -q "Volume C: Protection On" || fail "BitLocker on missing"
printf '%s\n' "$wout" | grep -q "Volume D: Protection Off" || fail "BitLocker off missing"
printf '%s\n' "$wout" | grep -q "SDELTEMP" || fail "windows remnant scan missed SDELTEMP"
[[ ! -s "$VSSADMIN_LOG" ]] || fail "fixture audit called vssadmin: $(cat "$VSSADMIN_LOG")"
[[ ! -s "$MANAGEBDE_LOG" ]] || fail "fixture audit called manage-bde: $(cat "$MANAGEBDE_LOG")"
if printf '%s\n' "$wout" | grep -q 'SECRET-PAGEFILE\|SECRET-HIBER\|SECRET-DUMP\|SECRET-INDEX\|SECRET-THUMB\|SECRET-ICON\|SECRET-ORIGINAL-PATH\|SECRET-BYTES\|SHOULD-NOT-PRINT\|111111\|Numerical Password'; then
  fail "windows recovery printed a secret: $wout"
fi
status=0
pwsh -NoProfile -NonInteractive -File "$ROOT/audit/audit-recovery-windows.ps1" >/dev/null 2>&1 || status=$?
[[ "$status" -eq 1 ]] || fail "windows recovery should refuse this OS without a fixture (status $status)"
unset PRIVACY_SWEEP_RECOVERY_ROOT

wvol="$TMP/wvol"
mkdir -p "$wvol/EFSTMPWP"
printf 'SECRET-REMNANT\n' > "$wvol/EFSTMPWP/payload"
export PRIVACY_SWEEP_CIPHER="$ROOT/tests/fakebin/cipher"
export PRIVACY_SWEEP_FREE_BYTES=4096
: > "$CIPHER_LOG"
status=0
wsdd="$(PRIVACY_SWEEP_MEDIA_TYPE=ssd pwsh -NoProfile -NonInteractive -File "$ROOT/hdd-free-space/wipe-windows.ps1" -Yes -Volume "$wvol" 2>&1)" || status=$?
[[ "$status" -eq 2 ]] || fail "windows SSD wipe should refuse (status $status): $wsdd"
printf '%s\n' "$wsdd" | grep -q "theater" || fail "windows SSD refusal missed the warning"
printf '%s\n' "$wsdd" | grep -q "Nothing was written." || fail "windows SSD refusal wrote or said it did"
[[ ! -s "$CIPHER_LOG" ]] || fail "SSD refusal invoked cipher: $(cat "$CIPHER_LOG")"
: > "$CIPHER_LOG"
wdry="$(PRIVACY_SWEEP_MEDIA_TYPE=hdd pwsh -NoProfile -NonInteractive -File "$ROOT/hdd-free-space/wipe-windows.ps1" -WhatIf -Volume "$wvol")"
printf '%s\n' "$wdry" | grep -q "Free bytes: 4096" || fail "windows WhatIf missed free bytes"
printf '%s\n' "$wdry" | grep -q "Would run: cipher /w:$wvol" || fail "windows WhatIf missed cipher"
printf '%s\n' "$wdry" | grep -q "Dry run: nothing was written." || fail "windows WhatIf did not stay dry"
printf '%s\n' "$wdry" | grep -q "EFSTMPWP" || fail "windows WhatIf missed the fingerprint warning"
printf '%s\n' "$wdry" | grep -q "does not remove Volume Shadow Copies" || fail "windows WhatIf missed snapshots"
[[ ! -s "$CIPHER_LOG" ]] || fail "WhatIf invoked cipher: $(cat "$CIPHER_LOG")"
wcan="$(printf 'n\n' | PRIVACY_SWEEP_MEDIA_TYPE=hdd pwsh -NoProfile -File "$ROOT/hdd-free-space/wipe-windows.ps1" -Volume "$wvol")"
printf '%s\n' "$wcan" | grep -q "Cancelled. Nothing was written." || fail "windows prompt did not cancel: $wcan"
[[ ! -s "$CIPHER_LOG" ]] || fail "cancel invoked cipher"
: > "$CIPHER_LOG"
wrun="$(PRIVACY_SWEEP_MEDIA_TYPE=hdd pwsh -NoProfile -NonInteractive -File "$ROOT/hdd-free-space/wipe-windows.ps1" -Yes -Volume "$wvol")"
grep -q "/w:$wvol" "$CIPHER_LOG" || fail "cipher was not invoked with the volume: $(cat "$CIPHER_LOG")"
if grep -q 'delete' "$CIPHER_LOG"; then
  fail "cipher args included delete: $(cat "$CIPHER_LOG")"
fi
printf '%s\n' "$wrun" | grep -q "EFSTMPWP" || fail "windows post-scan missed the remnant"
[[ -d "$wvol/EFSTMPWP" ]] || fail "windows wipe deleted a planted remnant"
if printf '%s\n' "$wrun" | grep -q 'SECRET-REMNANT'; then
  fail "windows post-scan printed remnant contents"
fi
: > "$CIPHER_LOG"
wsim="$(PRIVACY_SWEEP_MEDIA_TYPE=ssd pwsh -NoProfile -NonInteractive -File "$ROOT/hdd-free-space/wipe-windows.ps1" -Yes -Simulate -Volume "$wvol" --i-know-this-is-ssd)"
printf '%s\n' "$wsim" | grep -q "theater" || fail "windows SSD override missed the warning"
printf '%s\n' "$wsim" | grep -q "SIMULATION: no free-space overwrite was performed." || fail "windows simulate did not say so"
[[ ! -s "$CIPHER_LOG" ]] || fail "simulate invoked cipher: $(cat "$CIPHER_LOG")"
unset PRIVACY_SWEEP_CIPHER PRIVACY_SWEEP_FREE_BYTES PRIVACY_SWEEP_MEDIA_TYPE \
  VSSADMIN_LOG MANAGEBDE_LOG CIPHER_LOG || true

# shellcheck source=test-modules.sh
source "$ROOT/tests/test-modules.sh"

echo
echo "All local checks passed."
