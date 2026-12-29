---
name: nspawn-machine
description: Set up a systemd-nspawn agent machine (Arch bootstrap rootfs) for running pi as an agent user: pull the image, write the machine settings file with binds, export SSH/GPG keys into a staging dir, and provision the user with the idempotent init script.
---

# nspawn-machine

Set up a systemd-nspawn machine that runs pi as an agent user,
impersonating the operator: own rootfs, own user, own gpg-agent,
with the operator's working state bound in from the host.

## When to use

Use when the operator asks to set up, rebuild, or reprovision a
systemd-nspawn agent machine, or to run pi inside one instead of
the bwrap sandbox.

## Inputs (ask, never assume)

- Machine name (default `agent-sandbox`).
- User inside the machine (default `$USER-agent`).
- Machine home (default: the operator's home path).
- SSH key files to provision (may be none; keys may live only in
  the keyring).
- GPG secret keyids to export (SSH + commit signing).

## Workflow

1. Pull the Arch bootstrap image (`machinectl pull-tar`).
2. Write `/etc/systemd/nspawn/<machine>.nspawn` with binds.
3. Export keys on the host into a staging dir the operator picks
   (default `tmp=$(mktemp -d)`): SSH key files with `install -m
   600`, GPG secret keys with `gpg --export-secret-keys` (pinentry
   on the host).
4. Bind the staging dir read-only into the machine, install the
   init script from `scripts/init-machine.sh`, run it once as root
   inside the machine: `init-machine.sh <user> <home> <staging>`.
5. Unbind and delete the staging dir.

## The init script

`scripts/init-machine.sh` is one-shot and idempotent: it creates
the user, installs only the exported keys, and leaves a manually
launched gpg-agent (`no-autostart` guard) instead of a
systemd-managed one. The staging dir is read-only inside the
machine, so the script never deletes it; the host removes it.

## Runbook

The operator-facing runbook is `runbooks/agent-sandbox.md` in the
ar-settings repo. This skill holds the reusable init script; the
runbook holds the phases and the stop-signs table.
