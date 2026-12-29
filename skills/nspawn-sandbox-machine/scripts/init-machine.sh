#!/bin/bash
# init-machine.sh <user> <home> <staging>
#
# One-shot, idempotent provisioning inside a fresh systemd-nspawn
# machine. Creates the user, installs only the exported keys from
# the read-only staging dir, and leaves a manually launched
# gpg-agent (no-autostart) instead of a systemd-managed one.
# Run as root inside the machine.
set -euo pipefail

user="${1:?usage: init-machine.sh <user> <home> <staging>}"
home="${2:?usage: init-machine.sh <user> <home> <staging>}"
staging="${3:?usage: init-machine.sh <user> <home> <staging>}"

# user
if ! id -u "$user" >/dev/null 2>&1; then
    useradd -m -d "$home" -s /bin/bash "$user"
fi

# ssh: private keys from staging (read-only bind); .pub files are
# already bound read-only at the same path by the machine settings
install -d -o "$user" -g "$user" -m 700 "$home/.ssh"
for k in "$staging"/*; do
    case "$k" in
        *.asc) ;;
        *) install -m 600 -o "$user" -g "$user" "$k" "$home/.ssh/" ;;
    esac
done

# gpg: import secret keys from staging
install -d -o "$user" -g "$user" -m 700 "$home/.gnupg"
for asc in "$staging"/*.asc; do
    [[ -e "$asc" ]] && sudo -u "$user" gpg --import "$asc"
done
printf 'no-autostart\n' > "$home/.gnupg/gpg.conf"
chown -R "$user:$user" "$home/.gnupg"
chmod 700 "$home/.gnupg"

echo "init-machine: $user ready (home $home, staging $staging)"
