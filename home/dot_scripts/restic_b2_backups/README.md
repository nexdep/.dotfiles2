# Restic backups to Backblaze B2

These scripts back up one folder per systemd timer using B2's S3-compatible
API. After chezmoi deployment, run `cd ~/.scripts/restic_b2_backups/`
as your normal user and use sudo where shown. Chezmoi strips the `executable_` prefix from script names.

## Set up scheduled backups

1. Run `sudo ./create-restic-config-placeholders.sh`. It creates three files
   under `/etc/restic/` and asks before overwriting existing files. Keep
   existing files if they are already configured.

   | File | What to put in it |
   | --- | --- |
   | `restic.env` | B2 key ID, application key, S3 endpoint and bucket, and the password file path |
   | `password` | Restic repository encryption password. Keep a separate copy for recovery. |
   | `excludes` | Patterns for files and directories to skip |

2. With your personal GPG key imported and gopass store accessible, run the
   existing credential deployment script as your normal user.

   ```sh
   ~/.scripts/deploy_secrets/restic_b2.sh
   ```

   It reads these gopass entries:

   | Entry | Value |
   | --- | --- |
   | `backup/restic-b2/backblaze-key-id` | B2 application key ID |
   | `backup/restic-b2/backblaze-application-key` | B2 application key |
   | `backup/restic-b2/repository-base` | Restic S3 repository base, including endpoint and bucket |
   | `backup/restic-b2/repository-password` | Restic repository encryption password |

   The script uses sudo internally to install the root-owned
   `/etc/restic/restic.env` and `/etc/restic/password` files with mode 600.
   Confirm replacement of the credential placeholders when prompted.
   It preserves `/etc/restic/excludes`. Review that file before continuing.
   If gopass is unavailable, you can fill in the credentials manually.

3. Pass an absolute folder path to setup. Repeat for each folder. Each timer
   runs independently, so you can reuse the scripts without editing or copying them.

   ```sh
   sudo ./setup-restic-systemd-backup.sh /home/marco/photos
   sudo ./setup-restic-systemd-backup.sh /home/marco/documents
   ```

   It checks the configuration, initializes the repository if needed, and
   enables the timer. By default, backups run daily at 03:00 with up to an
   hour of random delay. After each successful backup, the service keeps
   7 daily, 4 weekly and 6 monthly snapshots, prunes unused data, and checks
   the repository.

The folder's final path component becomes the **operation name**. For
`/home/marco/photos`, setup uses `photos.service`, `photos.timer`, the tag
`photos`, and the repository `$RESTIC_REPOSITORY_BASE/photos`. Choose unique
folder names to avoid sharing a repository or replacing another timer.

To customize retention or timing, pass any of these options after the path.
Rerun setup and confirm replacement to change a schedule. Omitted options
revert to their defaults on each run.

```sh
sudo ./setup-restic-systemd-backup.sh /home/marco/photos \
  --keep-daily 14 --keep-weekly 8 --keep-monthly 12 \
  --on-calendar '*-*-* 02:00:00' --randomized-delay 30m
```

Run the first backup immediately and inspect its logs with these commands.

```sh
sudo systemctl start photos.service
sudo journalctl -u photos.service
systemctl list-timers photos.timer
```

### Backups on mounted filesystems

For a folder on a removable drive or network filesystem, mount the
filesystem before running setup with `--require-mount`.

```sh
sudo ./setup-restic-systemd-backup.sh /mnt/data/photos \
  --require-mount /mnt/data
```

The mountpoint must be an absolute path containing the backup folder.
Systemd will try to activate the required mount if it is configured to do
so. Before each backup, the service verifies that the mountpoint is mounted.
If it is unavailable, the backup fails before creating a snapshot or applying
retention, even if the underlying folder still exists.

Unmounting and remounting the drive requires no changes to the backup job.
The next scheduled run can proceed once the mount is available again.
This check accepts any filesystem mounted at the specified path.
Omit the option for ordinary directories. For an existing job, rerun setup
with the option and confirm replacement of the service and timer.

## Restore files

On a fresh machine, complete steps 1 and 2 first using the original repository
base and encryption password. Pass the operation name to restore. The script
lists snapshots and asks for confirmation. To choose a different snapshot,
decline and rerun with its ID. Restic verifies the restored files.

By default, each restore creates a private directory such as
`/restore/photos-20261218-150000-aB3xQ9/`. The random suffix keeps simultaneous
restores separate. Look under `home/marco/photos/` inside that directory for
files backed up from `/home/marco/photos`.

```sh
sudo ./restore-restic-backup.sh photos
sudo ./restore-restic-backup.sh photos --snapshot abc123
sudo ./restore-restic-backup.sh photos --target /mnt/recovery
```

A custom target must be empty or new. The script rejects `--target /`.

**Restoring in place can overwrite existing files.** Run
`sudo ./restore-restic-backup.sh photos --original` and type `RESTORE`
to confirm. Choose either `--original` or `--target`. Run setup again
when ready to resume scheduled backups.

## Remove a schedule

Run `sudo ./remove-restic-systemd-backup.sh photos` to stop, disable and
remove the matching backup service and timer without confirmation.
The configuration in `/etc/restic/` and B2 backups remain available.
