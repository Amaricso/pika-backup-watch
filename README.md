# Pika Backup Watch

Warns you on the desktop when [Pika Backup](https://apps.gnome.org/PikaBackup/) should be backing up your files but isn't.

![A warning on the GNOME desktop: "No backup for 3 days"](popup.png)

## Why

In October 2026 one of my scheduled backups waited three days for a password, in a window that was closed, without any message. Pika Backup tells you when a backup fails, but not when backups quietly stop. This small script does.

## What it warns about

| Warning | When it appears |
|---|---|
| **No backup for 3 days** | The last complete backup is older than your schedule plus one day. Repeated once a day until a backup is made. |
| **Backup didn't start** | A backup is due, the computer is on power and the drive is connected, but nothing happens. |
| **Backup stuck** | A backup has begun but makes no progress, for example because Pika Backup waits for your password. |
| **Backup failed** | The backup ended with an error. Pika Backup reports this too, but its message can disappear before you see it. |

It stays quiet while no backup is possible, for example when the drive is unplugged. Only the "No backup for ..." warning still comes then.

It also repairs one situation by itself. If the computer crashes or restarts during a backup, Pika Backup 0.8.4 keeps believing that this backup is still running and starts no new one until you open the app. The script then starts Pika Backup in the background, which clears this up.

## Install

You need Linux with systemd, Pika Backup with a schedule switched on, and these programs:

| System | Command |
|---|---|
| Fedora | `sudo dnf install git jq libnotify procps-ng` |
| Debian, Ubuntu | `sudo apt install git jq libnotify-bin procps` |
| Arch | `sudo pacman -S --needed git jq libnotify procps-ng` |

Then, without `sudo`:

```sh
git clone https://github.com/Amaricso/pika-backup-watch.git
cd pika-backup-watch
./install.sh
~/.local/bin/pika-backup-watch --test
```

The last command shows a sample warning. From now on the script checks every two minutes, and whenever Pika Backup finishes a backup.

- **Update:** run `git pull` and `./install.sh` in the same folder.
- **Remove:** run `./install.sh --uninstall`.
- **See what it did:** `journalctl --user -u pika-backup-watch`

## Settings

None are needed. To change something, create the file `~/.config/pika-backup-watch.conf`:

```sh
# Warn after this many hours without a backup (default: your schedule plus 24 hours)
OVERDUE_HOURS=72

# Run your own program instead of showing a popup. It gets the title and the text,
# so it can send an e-mail or a message to your phone.
NOTIFY_COMMAND="$HOME/bin/my-alert"
```

## How it works

A systemd timer starts the script, which reads two files that Pika Backup keeps: `backup.json` (your backups and schedules) and `history.json` (past runs). It compares them with the clock, the power supply and the connected drives, and shows a popup with `notify-send`. It remembers what it already reported, so each problem appears once.

It never changes Pika Backup's files and doesn't open your backups. It sends nothing over the network.

## Tested with

- **Pika Backup 0.8.4** from the Arch Linux package. The Flatpak version uses a different folder, which the script finds by itself. That was tested with made-up files only, not with the real Flatpak.
- **GNOME 51** on Arch Linux, in a virtual desktop: installation, popup, and the repair after a crash with the real Pika Backup.
- **Script tests** on Fedora 45, Ubuntu 26.04, Debian 13 and Arch Linux. Run them with `bash tests/test.sh`. They use made-up files and never touch your backups.

Other desktops such as KDE Plasma should work, because they show the same kind of popup, but I haven't tested them.

## Limits

- It can't tell whether a backup can be restored. Try that yourself from time to time.
- Backups over the network (for example SSH) get every warning except "Backup didn't start".
- If the script itself stops, nothing warns you about that.
- An update of Pika Backup can change its files. If the script can't read them any more, it tells you.
- The warnings are in English only.

## About this project

My own version has watched my hourly backups since October 2026. This public version is a simplified rewrite of it and has less practice behind it.

I fix bugs that I can reproduce. Please [report them here](https://github.com/Amaricso/pika-backup-watch/issues), not to the Pika Backup team: this is an unofficial project and has no connection to them.

License: [MIT](LICENSE)
