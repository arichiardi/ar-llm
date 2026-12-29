#!/bin/bash
# init-machine.sh <user> <home> [--ssh-agent]
#
# One-shot, idempotent provisioning inside a fresh systemd-nspawn
# machine. Creates the user, installs only the exported keys from
# $TMP_DIR (the fixed key dir, bound read-only from the host).
# With --ssh-agent, the gpg-agent also serves as the SSH agent
# (SSH_AUTH_SOCK points at its SSH socket); only the imported
# keys are served. Run as root inside the machine.
# TMP_DIR is set in the environment and must point at the bound
# key dir (same path on host and inside).
set -euo pipefail

user="${1:?usage: init-machine.sh <user> <home> [--ssh-agent]}"
home="${2:?usage: init-machine.sh <user> <home> [--ssh-agent]}"
ssh_agent="${3:-}"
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

# gpg: import secret keys from $TMP_DIR. Config files (gpg.conf,
# gpg-agent.conf) are bound read-only from the host for coherence;
# only the keys are copied over. No local gpg.conf write.
install -d -o "$user" -g "$user" -m 700 "$home/.gnupg"
for asc in "$tmp_dir"/*.asc; do
    [[ -e "$asc" ]] && sudo -u "$user" gpg --import "$asc"
done

# ssh-agent: point SSH_AUTH_SOCK at the gpg-agent SSH socket
if [[ "$ssh_agent" == "--ssh-agent" ]]; then
    export_line='export SSH_AUTH_SOCK="$HOME/.gnupg/S.gpg-agent.ssh"'
    touch "$home/.bashrc"
    grep -qxF "$export_line" "$home/.bashrc" || \
        printf '%s\n' "$export_line" >> "$home/.bashrc"
    chown "$user:$user" "$home/.bashrc"
fi

echo "init-machine: $user ready (home $home, keys from $tmp_dir, ssh-agent=${ssh_agent:-no})"
