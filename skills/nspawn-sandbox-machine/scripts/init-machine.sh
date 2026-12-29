#!/bin/bash
# init-machine.sh <user> <home>
#
# One-shot, idempotent provisioning inside a fresh systemd-nspawn
# machine. Creates the user, installs only the exported keys from
# $TMP_DIR (the fixed key dir, bound read-only from the host), and
# leaves a manually launched gpg-agent (no-autostart) instead of a
# systemd-managed one. Run as root inside the machine.
# TMP_DIR is set in the environment and must point at the bound
# key dir (same path on host and inside).
set -euo pipefail

user="${1:?usage: init-machine.sh <user> <home>}"
home="${2:?usage: init-machine.sh <user> <home>}"
tmp_dir="${TMP_DIR:?TMP_DIR must be set to the bound key dir}"

# user
if ! id -u "$user" >/dev/null 2>&1; then
    useradd -m -d "$home" -s /bin/bash "$user"
fi

# ssh: private keys from $TMP_DIR (.pub files are bound read-only
# at the same path by the machine settings)
install -d -o "$user" -g "$user" -m 700 "$home/.ssh"
for k in "$tmp_dir"/*; do
    case "$k" in
        *.asc) ;;
        *) install -m 600 -o "$user" -g "$user" "$k" "$home/.ssh/" ;;
    esac
done

# gpg: import secret keys from $TMP_DIR
install -d -o "$user" -g "$user" -m 700 "$home/.gnupg"
for asc in "$tmp_dir"/*.asc; do
    [[ -e "$asc" ]] && sudo -u "$user" gpg --import "$asc"
done
# no-autostart: add only if missing, never overwrite existing config
touch "$home/.gnupg/gpg.conf"
grep -qx 'no-autostart' "$home/.gnupg/gpg.conf" || \
    printf 'no-autostart\n' >> "$home/.gnupg/gpg.conf"
chown -R "$user:$user" "$home/.gnupg"
chmod 700 "$home/.gnupg"

echo "init-machine: $user ready (home $home, keys from $tmp_dir)"
