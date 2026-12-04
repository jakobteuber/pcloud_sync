# pcs — pCloud backup + network drive without the pCloud client

A thin layer over [rclone](https://rclone.org/pcloud/) and systemd user units:

* **Backup**: one-way `rclone sync` of the non-hidden files and folders of `~` to
  `pcloud:Rsync/<hostname>/current`, hourly and ~2 min after login/boot.
  Files deleted or overwritten locally, or newly excluded by the filters, are moved to
  `pcloud:Rsync/<hostname>/old-versions/<run timestamp>/` and pruned after 90 days.
* **Network drive**: `rclone mount pcloud: ~/pCloud` with a local VFS cache.
* **Status**: `pcs` / `pcs watch` shows files to upload, size, speed, ETA and paths.
* **Pause**: `pcs pause` stops everything until `pcs resume` *or the next reboot*.

Changes are detected by comparing size + modification time with what is in the
cloud, so there is no change journal that could get lost: whatever changed while
paused or powered off is picked up by the next run.

## Files

| File | Installed to | Purpose |
|---|---|---|
| `pcs` | `~/.local/bin/pcs` | CLI (Python, stdlib only) |
| `config.toml` | `~/.config/pcs/config.toml` | paths, retention, extra rclone flags |
| `filters.txt` | `~/.config/pcs/filters.txt` | whitelist / blacklist (rclone filter syntax) |
| `systemd/pcs-backup.service` + `.timer` | `~/.config/systemd/user/` | the backup runs |
| `systemd/pcs-mount.service` | `~/.config/systemd/user/` | the network drive |

Runtime state (pause flag, progress of the current run) is in
`/run/user/$UID/pcs/` (tmpfs, gone after reboot); the result of the last run in
`~/.local/state/pcs/last-run.json`; full logs in the journal (`pcs log`).

## Setup

```sh
sudo dnf install rclone fuse3
./install.sh                                   # copies files, enables nothing yet
rclone config create pcloud pcloud hostname=eapi.pcloud.com   # EU region, opens browser
pcs files --size          # check what the filters select (≈1070 files, 4.6 GiB — mostly ~/Music)
pcs pending --checksum    # what the first run would upload
```

Switch over from the official client:

1. In the pCloud app, **remove the `jotunheimr` backup** first. pCloud propagates deletions
   in a backup folder back to the device, and pcs moves deleted/overwritten files out of it.
   Then quit the app, disable its autostart (`~/.config/autostart/pcloud.desktop`) and
   unmount `~/pCloudDrive` if it's still mounted (`fusermount3 -u ~/pCloudDrive`).
   The data in pCloud is untouched; `~/.pcloud` and the AppImage can be removed later.
2. Reuse the old backup instead of uploading everything again:
   ```sh
   rclone lsf "pcloud:pCloud Backup/jotunheimr" --max-depth 1   # expect Documents/, Music/, …
   rclone moveto "pcloud:pCloud Backup/jotunheimr" pcloud:Rsync/jotunheimr/current --dry-run
   rclone moveto "pcloud:pCloud Backup/jotunheimr" pcloud:Rsync/jotunheimr/current   # server-side, instant
   pcs pending --checksum   # must list only real changes, not all 4.6 GiB
   ```
   If the layout differs (e.g. nested under `home/<user>/`), move that subfolder instead.
3. Start it:
   ```sh
   ./install.sh --enable     # hourly timer + mount, both start at login from now on
   pcs sync --checksum       # first run: compare by SHA1 so identical files aren't re-uploaded
   ```

## Daily use

```
pcs                 status (default)
pcs watch           live status
pcs sync            run now and watch it
pcs pending         dry run: what would be uploaded / moved to versions (live progress + time left)
pcs pause           quiet system: stop backup + unmount (refuses to unmount while in use)
pcs pause --backup-only
pcs resume          continue + immediately catch up
pcs files [--size]  what the filters select
pcs prune [--dry-run]
pcs log             journal of both services
```

Example while running:

```
Backup: running since 14:00 — 3 of 9 files to upload, 2.5 MiB left of 8.6 MiB (71%)
        1.5 MiB/s, ca. 2s left
  ↑ Pics/img5.jpg  12% of 1.4 MiB
  ↑ Pics/img6.jpg  10% of 1.4 MiB
  · Docs/proj/.git/HEAD  (2 B)
  ✗ 1 file(s) deleted locally or excluded → will move to versions
Mount:  /home/you/pCloud mounted
```

## Notes

* Logging (`pcs log`): a run writes one line per uploaded or versioned file, problems,
  and a summary if anything changed. A run with nothing to do writes nothing. Progress
  only goes to `/run/user/$UID/pcs/` (tmpfs), never to the journal.
* Pausing stops a running upload. The file is uploaded again from scratch on resume.
* Restoring: browse `~/pCloud/Rsync/<host>/current` / `old-versions`, or
  `rclone copy pcloud:Rsync/<host>/current/Documents ~/Documents`.
* Symlinks are stored as `*.rclonelink` files (rclone `--links`), so they survive a restore.
* rclone's built-in pCloud OAuth client ID was briefly rejected by pCloud on
  2026-10-05 (only affects logging in, not existing tokens). If logging in fails
  with "Invalid client_id", register your own pCloud app and pass
  `client_id=… client_secret=…` to `rclone config create`.
* Uninstall: `./install.sh --uninstall` (keeps config, state and cloud data).
