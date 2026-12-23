#!/usr/bin/env bash
# Tests for pika-backup-watch. They use a temporary folder with made-up Pika files and stand-ins for
# the clock, the drive, the power supply, borg, Pika and the popups. They never touch your backups,
# your Pika settings or your desktop. Run: bash tests/test.sh
set -euo pipefail
script=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/pika-backup-watch
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export CASE   # folder of the current test case; the stand-ins read their answers from it

# --- Stand-ins, found before the real programs through PATH ---------------------------------
mkdir "$work/bin"
cat >"$work/bin/notify-send" <<'EOS'
#!/usr/bin/env bash
# records the popup; the file "no_desktop" makes it fail
[[ -e $CASE/no_desktop ]] && exit 1
printf '%s\n' "${@: -2:1}" >>"$CASE/titles"
printf '%s\n' "${@: -1}" >>"$CASE/texts"
EOS
cat >"$work/bin/busctl" <<'EOS'
#!/usr/bin/env bash
# answers the three questions the script asks: battery, "does the Pika app run?", "start Pika"
case "$*" in
*OnBattery*) [[ -e $CASE/no_upower ]] && exit 1; if [[ -e $CASE/battery ]]; then echo "b true"; else echo "b false"; fi ;;
*NameHasOwner*) [[ -e $CASE/no_bus ]] && exit 1; if [[ -e $CASE/app ]]; then echo "b true"; else echo "b false"; fi ;;
*org.gnome.World.PikaBackup.Api*/org/gnome/World/PikaBackup/Api*Ping*)
  echo start >>"$CASE/starts"
  [[ -e $CASE/start_fails ]] && exit 1
  # what the real app does when it starts: the left-over mark becomes an aborted run
  h=$CASE/pika/history.json
  [[ -e $CASE/start_clears ]] && jq '.b1 |= (.run = [{end: .running.start, outcome: {Aborted: "LeftRunning"}, messages: []}] + .run | .running = null)' "$h" >"$h.new" && mv "$h.new" "$h"
  exit 0 ;;
*) echo "unexpected busctl call: $*" >&2; exit 1 ;;
esac
EOS
printf '#!/usr/bin/env bash\n[[ -e $CASE/borg ]]\n' >"$work/bin/pgrep"
chmod +x "$work"/bin/*

# --- Building blocks. Times are minutes, counted from the start of a test case ---------------
T0=$(date +%s)
time_at() { date -d "@$((T0 + $1 * 60))" +%Y-%m-%dT%H:%M:%S.123456789%:z; }   # as Pika writes it
completed() { printf '{"end":"%s","outcome":{"Completed":{"stats":{}}},"messages":[]}' "$(time_at "$1")"; }
failed() { printf '{"end":"%s","outcome":{"Failed":{"message":"Repository <b>not</b> found"}},"messages":[]}' "$(time_at "$1")"; }
aborted() { printf '{"end":"%s","outcome":{"Aborted":"%s"},"messages":[]}' "$(time_at "$1")" "$2"; }

new_case() { # [schedule] [repository type]: on power, drive connected, scheduled backup
  local schedule=${1:-Hourly} type=${2:-Local}
  CASE=$(mktemp -d "$work/case.XXXX")
  mkdir -p "$CASE"/{pika,home,config,state,disks}
  touch "$CASE/disks/DRIVE-1" "$CASE/titles" "$CASE/texts" "$CASE/starts"
  echo "PIKA_DIR=$CASE/pika" >"$CASE/config/pika-backup-watch.conf"
  case $schedule in
  Daily) schedule='{"Daily":{"preferred_time":"17:00:00"}}' ;;
  Weekly) schedule='{"Weekly":{"preferred_weekday":"Mon"}}' ;;
  *) schedule="\"$schedule\"" ;;
  esac
  jq -n --argjson frequency "$schedule" --arg type "$type" '[{id: "b1",
    repo: (if $type == "Local" then {type: $type, removable: true, volume_uuid: "DRIVE-1", uri: null}
           else {type: $type, uri: "ssh://example.org/./repo"} end),
    schedule: {enabled: true, frequency: $frequency, settings: {run_on_battery: false}}}]' >"$CASE/pika/backup.json"
}
history() { # start of a running backup or "", runs (newest first), end of the last complete backup
  jq -n --arg start "${1:+$(time_at "$1")}" --argjson runs "[$2]" --arg complete "${3:+$(time_at "$3")}" '
    {b1: {run: $runs, running: (if $start == "" then null else {start: $start} end),
      last_completed: (if $complete == "" then null else {end: $complete} end)}}' >"$CASE/pika/history.json"
}
check() { # minutes at which the script runs
  local minute
  for minute in "$@"; do
    PATH="$work/bin:$PATH" HOME=$CASE/home XDG_CONFIG_HOME=$CASE/config XDG_STATE_HOME=$CASE/state \
      PIKA_WATCH_NOW=$((T0 + minute * 60)) PIKA_WATCH_DISK_DIR=$CASE/disks "$script" >>"$CASE/journal"
  done
}

passed=0 failed_tests=0
expect() { # description, expected, actual
  if [[ $2 == "$3" ]]; then passed=$((passed + 1)); echo "ok    $1"
  else failed_tests=$((failed_tests + 1)); printf 'FAIL  %s\n      expected: %q\n      got:      %q\n' "$1" "$2" "$3"; fi
}
popups() { expect "$1" "${2:-}" "$(paste -sd'|' "$CASE/titles")"; }          # titles, joined with |
text_has() { expect "$1" yes "$(grep -qF -- "$2" "$CASE/texts" && echo yes || cat "$CASE/texts")"; }
starts() { expect "$1" "$2" "$(wc -l <"$CASE/starts")"; }

# --- Failed ------------------------------------------------------------------------------------
new_case; history "" "$(completed -10)" -10; check 0 2 4 6 8
popups "recent complete backup: no warning"

new_case; history "" "$(failed -1)"; check 0 2
popups "failure from before the installation: no warning"
history "" "$(failed 3),$(failed -1)"; check 4 6 8
popups "new failure: one warning" "Backup failed"
text_has "failure text: characters that could be read as formatting are removed" "Repository  b not /b  found"

new_case; history "" "$(completed -10)" -10; check 0
for reason in User OnBattery MeteredConnection LeftRunning; do history "" "$(aborted 1 $reason),$(completed -10)" -10; check 2; done
popups "expected aborts: no warning"
history "" "$(aborted 3 Shutdown),$(completed -10)" -10; check 4 6
popups "unexpected abort: one warning" "Backup failed"

new_case; history "" "$(completed -10)" -10; check 0; rm "$CASE/disks/DRIVE-1"
history "" "$(failed 1),$(completed -10)" -10; check 2; touch "$CASE/disks/DRIVE-1"; check 4 6
popups "failure while the drive is away: no warning, also not later"

new_case; history "" "$(completed -10)" -10; check 0
history "" "$(failed 1),$(completed -10)" -10; touch "$CASE/no_desktop"; check 2 4
popups "popup can't be shown: nothing recorded"
rm "$CASE/no_desktop"; check 6 8
popups "popup possible again: the warning follows, once" "Backup failed"

# --- Stuck -------------------------------------------------------------------------------------
new_case; history -60 "$(completed -120)" -120; touch "$CASE/app"; check 0 2 4
popups "running without borg: no warning in the first 5 minutes"
check 6 8 10
popups "running without borg: one warning after 5 minutes" "Backup stuck"
text_has "Pika is open: the text mentions the password" "waiting for your password"
starts "Pika is open: not started a second time" 0

new_case; history -60 "$(completed -120)" -120; touch "$CASE/borg"; check 0 2 4 6 8
popups "long backup, borg working: no warning"

new_case; history -1 "$(completed -120)" -120; touch "$CASE/start_clears"; check 0 2 4 6 8
popups "cut off by a reboot, Pika clears the mark: no warning"
starts "cut off by a reboot: Pika is started once" 1

new_case; history -60 "$(completed -120)" -120; touch "$CASE/start_fails"; check 0 2 4 6 8
popups "cut off, Pika can't be started: one warning" "Backup stuck"
text_has "cut off: the text says what to do" "starts no new one until you open it"

new_case; history -60 "$(completed -120)" -120; touch "$CASE/no_bus"; check 0
starts "unknown whether Pika runs: it isn't started" 0

# --- Not started ---------------------------------------------------------------------------------
new_case; rm "$CASE/disks/DRIVE-1"; history "" "$(completed -180)" -180; check 0 2 4 6 8
popups "due, but the drive is away: no warning"
touch "$CASE/disks/DRIVE-1"; check 10 12 14
popups "drive connected: no warning in the first 5 minutes"
check 16 18 20
popups "drive connected, still no backup: one warning" "Backup didn't start"
rm "$CASE/disks/DRIVE-1"; check 22; touch "$CASE/disks/DRIVE-1"; check 24 26 28 30
popups "drive connected again, still no backup: one more" "Backup didn't start|Backup didn't start"

new_case; touch "$CASE/battery"; history "" "$(completed -180)" -180; check 0 2 4 6 8
popups "due, but on battery: no warning"
jq '.[0].schedule.settings.run_on_battery = true' "$CASE/pika/backup.json" >"$CASE/b" && mv "$CASE/b" "$CASE/pika/backup.json"; check 10 12 14 16
popups "on battery, and Pika may run on battery: warning" "Backup didn't start"

new_case; touch "$CASE/no_upower"; history "" "$(completed -180)" -180; check 0 2 4 6
popups "computer without battery information counts as on power" "Backup didn't start"

new_case; history "" "$(completed -10)" -10; check 0 180 182 184
popups "after 3 hours of sleep: no warning in the first 5 minutes"
check 186
popups "after 3 hours of sleep, still no backup: one warning" "Backup didn't start"

new_case; touch "$CASE/borg"; history "" "$(completed -180)" -180; check 0 2 4 6 8
popups "due, but borg works on another backup: no warning"

new_case Daily; history "" "$(completed -1500)" -1500; check 0 5 10 15
popups "daily backup: no warning in the first 20 minutes, Pika waits for 10 minutes of use"
check 20 22
popups "daily backup, still not started: one warning" "Backup didn't start"

new_case; jq '.[0].schedule.enabled = false' "$CASE/pika/backup.json" >"$CASE/b" && mv "$CASE/b" "$CASE/pika/backup.json"
history "" "$(completed -9000)" -9000; check 0 2 4 6 8
popups "schedule switched off: no warning"

# --- Overdue -------------------------------------------------------------------------------------
new_case; rm "$CASE/disks/DRIVE-1"; history "" "$(completed -1499)" -1499; check 0
popups "hourly backup, 24 hours old: no warning yet"
check 1 3 5 1439
popups "hourly backup, 25 hours old: one warning" "No backup for 25 hours"
text_has "drive away: the text says to connect it" "Connect the backup drive"
check 1442
popups "the next day: one more, in days" "No backup for 25 hours|No backup for 2 days"
touch "$CASE/disks/DRIVE-1"; history "" "$(completed 1443)" 1443; check 1444 1446 1450
popups "backup made: no more warnings" "No backup for 25 hours|No backup for 2 days"

new_case Daily; rm "$CASE/disks/DRIVE-1"; history "" "$(completed -2870)" -2870; check 0
popups "daily backup, not yet 2 days old: no warning"
check 11
popups "daily backup, 2 days old: one warning" "No backup for 2 days"

new_case Weekly; rm "$CASE/disks/DRIVE-1"; history "" "$(completed -10080)" -10080; check 0
popups "weekly backup, 7 days old: no warning"
check 1441
popups "weekly backup, 8 days old: one warning" "No backup for 8 days"

new_case; rm "$CASE/disks/DRIVE-1"; echo OVERDUE_HOURS=1 >>"$CASE/config/pika-backup-watch.conf"
history "" "$(failed -30),$(completed -70)" -70; check 0
popups "own limit in the settings file; a failed run in between doesn't count" "No backup for 1 hour"

new_case; touch "$CASE/battery"; history "" "$(completed -1600)" -1600; check 0
text_has "on battery: the text says to connect power" "Connect the computer to power"

# --- Remote repository, Flatpak, own popup program, unreadable files -----------------------------
new_case Hourly Remote; history "" "$(completed -180)" -180; check 0 2 4 6 8
popups "remote repository: no 'didn't start' warning"
history "" "$(failed 9),$(completed -180)" -180; check 10
popups "remote repository: failure is reported" "Backup failed"

new_case; flatpak=$CASE/home/.var/app/org.gnome.World.PikaBackup/config; mkdir -p "$flatpak"
history "" "$(completed -1600)" -1600; mv "$CASE/pika" "$flatpak/pika-backup"; rm "$CASE/config/pika-backup-watch.conf"; check 0
popups "Flatpak: its files are found without settings" "No backup for 26 hours"

new_case; history "" "$(completed -1600)" -1600
printf '#!/usr/bin/env bash\necho "$1 / $2" >"$CASE/own"\n' >"$CASE/own-program"; chmod +x "$CASE/own-program"
echo "NOTIFY_COMMAND=$CASE/own-program" >>"$CASE/config/pika-backup-watch.conf"; check 0
popups "own popup program: no standard popup"
expect "own popup program gets title and text" yes "$(grep -q '^No backup for 26 hours / The last complete backup' "$CASE/own" && echo yes || cat "$CASE/own")"

new_case; history "" "$(completed -10)" -10; check 0; cp "$CASE/pika/history.json" "$CASE/good"
head -c 60 "$CASE/good" >"$CASE/pika/history.json"; check 2 4
cp "$CASE/good" "$CASE/pika/history.json"; check 6
popups "file half written while reading, then complete: no warning"
: >"$CASE/pika/history.json"; check 8 10 12 14 16
popups "file unreadable for 3 checks: one warning" "Backups are not being watched"

new_case EveryTwoHours; history "" "$(completed -10)" -10; check 0 2 4 6
popups "unknown schedule after a Pika update: one warning" "Backups are not being watched"

new_case; history "" "$(completed -10)" -10; sed -i 's/"end": "[^"]*"/"end": "soon"/' "$CASE/pika/history.json"; check 0 2 4 6
popups "unknown time format: one warning" "Backups are not being watched"

new_case; rm -r "$CASE/pika"; check 0
popups "Pika Backup not set up: nothing happens"

before=$(cd "$work" && find . -path '*/pika/*' | wc -l)
expect "the script leaves no files in Pika's folders" 0 "$(cd "$work" && find . -path '*/pika/*' ! -name backup.json ! -name history.json | wc -l)"
((before > 0)) || { echo "the last test found no Pika files to look at"; failed_tests=1; }

echo; echo "$passed passed, $failed_tests failed"
((failed_tests == 0))
