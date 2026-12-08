#!/usr/bin/env bash
# Install pcs for the current user.  Re-running updates the script and units but
# never overwrites an existing config.toml / filters.txt.
#   ./install.sh            install files (does not enable anything)
#   ./install.sh --enable   also enable + start the hourly backup timer and the mount
#   ./install.sh --uninstall
#   sudo ./install.sh --drive [UUID]   set up the external-drive backup (system-wide);
#                                      default: the drive labelled "Backup"
#   sudo ./install.sh --uninstall-drive
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)

if [[ ${1:-} == --drive || ${1:-} == --uninstall-drive ]]; then
    [[ $EUID -eq 0 ]] || { echo "Run with sudo: sudo $0 $*"; exit 1; }
    sunits=/etc/systemd/system; dcfg=/etc/pcs/drive.toml
    if [[ $1 == --uninstall-drive ]]; then
        systemctl disable --now pcs-drive.timer 'pcs-drive@auto.service' 2>/dev/null || true
        systemctl stop 'pcs-drive@*.service' 2>/dev/null || true
        rm -f "$sunits/pcs-drive@.service" "$sunits/pcs-drive.timer" /usr/local/sbin/pcs
        sed -i '/^# pcs drive backup$/{N;d}' /etc/fstab
        systemctl daemon-reload
        echo "Removed the drive backup. Kept $dcfg, /var/lib/pcs-drive and the snapshots on the drive."
        exit 0
    fi
    user=${SUDO_USER:?run via sudo from your own account}
    command -v rsync >/dev/null || { echo "rsync missing:  dnf install rsync"; exit 1; }
    if [[ ! -e $dcfg ]]; then
        uuid=${2:-$(blkid -t LABEL=Backup -s UUID -o value | head -1)}
        [[ -n $uuid ]] || { echo "No drive labelled 'Backup' found; pass its UUID (lsblk -f)."; exit 1; }
        install -Dm644 "$here/drive.toml" "$dcfg"
        sed -i "s/@UUID@/$uuid/; s/@USER@/$user/" "$dcfg"
        echo "Created $dcfg (drive $uuid)"
    else
        cmp -s "$here/drive.toml" "$dcfg" || echo "Keeping existing $dcfg (new default: $here/drive.toml)"
    fi
    install -Dm755 -o root -g root "$here/pcs" /usr/local/sbin/pcs
    read -r uuid mp < <(python3 -c 'import tomllib,sys; c=tomllib.load(open(sys.argv[1],"rb"))
print(c["uuid"], c.get("mountpoint", "/mnt/backup"))' "$dcfg")
    dev_unit=$(systemd-escape --path --suffix=device "/dev/disk/by-uuid/$uuid")
    mnt_unit=$(systemd-escape --path --suffix=mount "$mp")
    dev_unit=${dev_unit//\\/\\\\}; mnt_unit=${mnt_unit//\\/\\\\}   # keep \x2d through sed
    sed -e "s|@UUID@|$uuid|g" -e "s|@DEVICE_UNIT@|$dev_unit|g" -e "s|@MOUNT_UNIT@|$mnt_unit|g" \
        "$here/systemd/pcs-drive@.service" > "$sunits/pcs-drive@.service"
    install -m644 "$here/systemd/pcs-drive.timer" "$sunits/pcs-drive.timer"
    # fstab: keeps the desktop from mounting the drive at /run/media and hides it
    # from the file manager; the backup mounts it itself while it runs.
    [[ -e /etc/fstab.pcs-orig ]] || cp -p /etc/fstab /etc/fstab.pcs-orig
    sed -i '/^# pcs drive backup$/{N;d}' /etc/fstab
    printf '# pcs drive backup\nUUID=%s %s ext4 noauto,nofail,noatime,x-gvfs-hide 0 0\n' "$uuid" "$mp" >> /etc/fstab
    mkdir -p "$mp"
    # Unmount it where the desktop mounted it
    findmnt -rn -S "UUID=$uuid" -o TARGET | while read -r t; do
        [[ $t == "$mp" ]] || umount "$t" || echo "Could not unmount $t — close windows using it."
    done
    systemctl daemon-reload
    systemctl enable 'pcs-drive@auto.service' pcs-drive.timer
    systemctl start pcs-drive.timer
    echo "Drive backup set up: runs when the drive is plugged in (at most every 20 h)."
    echo "First run now:  pcs drive run      Status: pcs drive"
    exit 0
fi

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
# The drive backup runs a root-owned copy; it is only updated with sudo.
if [[ -e /usr/local/sbin/pcs ]] && ! cmp -s "$here/pcs" /usr/local/sbin/pcs; then
    echo "Note: the drive backup still runs the old /usr/local/sbin/pcs — update it with: sudo $0 --drive"
fi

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
