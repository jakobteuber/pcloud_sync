#!/usr/bin/env bash
# Install pcs for the current user.  Re-running updates the script and units but
# never overwrites an existing config.toml / filters.txt.
#   ./install.sh            install files (does not enable anything)
#   ./install.sh --enable   also enable + start the hourly backup timer and the mount
#   ./install.sh --uninstall
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
bin=~/.local/bin; cfg=~/.config/pcs; units=~/.config/systemd/user; share=~/.local/share/pcs

if [[ ${1:-} == --uninstall ]]; then
    systemctl --user disable --now pcs-backup.timer pcs-mount.service 2>/dev/null || true
    systemctl --user stop pcs-backup.service 2>/dev/null || true
    rm -f "$bin/pcs" "$units"/pcs-backup.{service,timer} "$units/pcs-mount.service"
    rm -rf "$share"
    systemctl --user daemon-reload
    echo "Removed pcs. Kept $cfg, ~/.local/state/pcs, the rclone remote and the data in pCloud."
    exit 0
fi

command -v rclone >/dev/null || { echo "rclone missing:  sudo dnf install rclone"; exit 1; }
command -v fusermount3 >/dev/null || { echo "fusermount3 missing:  sudo dnf install fuse3"; exit 1; }

install -Dm755 "$here/pcs" "$bin/pcs"
install -Dm644 -t "$units" "$here"/systemd/pcs-backup.service "$here"/systemd/pcs-backup.timer \
                            "$here"/systemd/pcs-mount.service
install -Dm644 "$here/README.md" "$share/README.md"
for f in config.toml filters.txt; do
    if [[ -e $cfg/$f ]]; then
        cmp -s "$here/$f" "$cfg/$f" || echo "Keeping existing $cfg/$f (new default: $here/$f)"
    else
        install -Dm644 "$here/$f" "$cfg/$f"
    fi
done
systemctl --user daemon-reload
echo "Installed pcs to $bin/pcs"

if [[ ${1:-} == --enable ]]; then
    systemctl --user enable --now pcs-backup.timer pcs-mount.service
    echo "Enabled hourly backup timer and the mount."
else
    cat <<MSG

Next steps (see README.md):
  1. rclone config create pcloud pcloud hostname=eapi.pcloud.com   # browser login
  2. pcs files --size        # check what the filters select
  3. pcs pending --checksum  # see what the first run would upload
  4. ./install.sh --enable   # start timer + mount
  5. pcs sync --checksum     # first run, compares by hash to avoid re-uploads
MSG
fi
