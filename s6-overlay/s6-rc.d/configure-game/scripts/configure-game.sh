#!/command/with-contenv bash
set -e

cd /gameservers/$BIPOPS_GAMESERVER/

# mkdir -p as root leaves every parent dir it creates owned by root, and a fresh
# install may not have made them yet (7 Days to Die: backupdir /game/sdtd-data/Saves
# left /game/sdtd-data root-owned, so the first boot failed with "Permission denied").
# Create the dir and hand it and each parent under /game to bipops.
make_owned_dir() {
  local p="$1"
  mkdir -p "$p"
  while [[ "$p" == /game/* ]]; do
    chown bipops:bipops "$p"
    p=$(dirname "$p")
  done
}

# Create custom configs from game's .bip-ops.yaml
# Paths are quoted throughout: Windows/Wine games save under AppData dirs whose
# company/product names contain spaces (e.g. "Channel 3 Entertainment"), and an
# unquoted expansion would mkdir the wrong dirs and break rsnapshot configtest.
yq -r '.configs // {} | to_entries[] | "\(.key)\t\(.value)"' "/gameservers/$BIPOPS_GAMESERVER/.bip-ops.yaml" | while IFS=$'\t' read -r file out; do
  out_dir=$(dirname "$out")
  make_owned_dir "$out_dir"
  chown -R bipops:bipops "$out_dir"
  s6-setuidgid bipops gomplate --file "$file" --out "$out"
done

# Build the Backup configuration
export BIPOPS_BACKUP_DIRECTORY=$(yq -r '.backupdir' "/gameservers/$BIPOPS_GAMESERVER/.bip-ops.yaml")
# Optional backupexcludes: paths kept out of snapshots, as unanchored rsync patterns
# (e.g. "SpudCache/"). rsnapshot uses --relative, so an anchored pattern would have to
# repeat the full backupdir path. Rendered as rsnapshot per-backup "exclude=" options.
export BIPOPS_BACKUP_EXCLUDES=$(yq -r '.backupexcludes // [] | map("exclude=" + .) | join(",")' "/gameservers/$BIPOPS_GAMESERVER/.bip-ops.yaml")
make_owned_dir "$BIPOPS_BACKUP_DIRECTORY"
chown -R bipops:bipops "$BIPOPS_BACKUP_DIRECTORY"
gomplate --file /etc/s6-overlay/s6-rc.d/configure-game/conf.d/rsnapshot.conf --out /etc/rsnapshot.conf

# Validate backup configuration
rsnapshot configtest >/dev/null
