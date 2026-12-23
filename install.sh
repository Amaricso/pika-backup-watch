#!/usr/bin/env bash
# Install or update pika-backup-watch for the current user, or remove it with --uninstall.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
program=$HOME/.local/bin/pika-backup-watch
units=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user

if [[ ${1:-} == --uninstall ]]; then
  systemctl --user disable --now pika-backup-watch.timer pika-backup-watch.path || true
  rm -f "$program" "$units"/pika-backup-watch.{service,timer,path}
  rm -rf "${XDG_STATE_HOME:-$HOME/.local/state}/pika-backup-watch"
  systemctl --user daemon-reload
  echo "Removed. Pika Backup and your backups were not touched."
  exit
fi

missing=()
for command in jq notify-send busctl pgrep flock systemctl; do
  command -v "$command" >/dev/null || missing+=("$command")
done
if ((${#missing[@]})); then
  echo "Please install these programs first: ${missing[*]} (see README.md)" >&2
  exit 1
fi
if [[ -L $program ]]; then
  echo "$program is a link to another file. Remove it first, so that file isn't overwritten." >&2
  exit 1
fi

mkdir -p "$(dirname "$program")" "$units"
install -m 755 "$here/pika-backup-watch" "$program"
install -m 644 "$here"/systemd/pika-backup-watch.{service,timer,path} "$units/"
systemctl --user daemon-reload
systemctl --user enable --now pika-backup-watch.timer pika-backup-watch.path
echo "Installed. Show a sample warning with: $program --test"
