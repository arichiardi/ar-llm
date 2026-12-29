---
name: nspawn-sandbox-machine
description: Set up a systemd-nspawn agent machine (Arch bootstrap rootfs) for running pi as an agent user: pull the image, write the machine settings file with binds, export SSH/GPG keys into a fixed key dir, provision the user with the idempotent init script, start and verify, then remove the exported keys.
---

# nspawn-sandbox-machine

Set up a systemd-nspawn machine that runs pi as an agent user,
impersonating the operator: own rootfs, own user, own gpg-agent, with the
operator's working state bound in from the host. Host-agnostic. Run on
the target box.

Every host-specific value is a `<placeholder>` resolved by the Preflight.
Nothing destructive; every phase has a rollback.

Runs in three kinds of shell:

- `[admin]` = the admin user with `sudo`.
- `[machine]` = a shell inside the machine (`machinectl shell <machine>`),
  as root unless a step says otherwise.
- `[either]` = read-only, safe in either shell.

## Conventions

- `[admin]` the admin user with `sudo`. Every privileged command lives here.
- `[machine]` a shell inside the machine, opened with `machinectl shell
  <machine>` (root). The operator opens it; the runbook only names which
  shell a step needs.
- `[either]` read-only, safe in both shells.
- Never write `sudo -u <user> <cmd>`. Open the shell as the user instead;
  inside the machine use `runuser -u <user> --`.
- `~` differs between shells. Write absolute paths for staged files.
- A block that mixes realms is two steps: run its `[admin]` lines in the
  admin shell, then switch to `[machine]` for the rest.
- A root-owned file in a system path (for example
  `/etc/systemd/nspawn/*.nspawn`) may omit `-o root -g root`; stated once
  here instead of repeating it on every line.

## Handing commands to the operator

The operator copies the last message of your turn with `/copy` (the harness
Terminal Copy rule: the final message carries commands only, no fence, no
prose). Split every hand-off into two messages:

1. Explanation message: the shell label, the blast radius in one sentence,
   `Why:`, and `Expect:`. No commands.
2. Final message: commands only, one per line. Join the commands of one
   group on one line with `; ` so one paste runs the group.

One command group per turn. Never merge two shells into one command-only
message; state the shell to switch to in the explanation message. Rollback
blocks follow the same rule.

## Where this skill runs

- **On the box** (preferred): run the read-only `[either]` checks yourself;
  hand every write step to the operator.
- **Sandboxed, no route to the box**: say so at the start, then hand every
  command, read-only included, as a copy-ready block, and verify the
  operator's pasted output. Never claim a step is verified from unobserved
  output.

## Resume a run

On a resume: read the Checklist, re-run the Preflight, and verify the live
state of every checked phase with read-only checks before continuing. Never
re-run, and never recommend re-running, a checked write phase.

## Long-running steps

`machinectl pull-tar` downloads the Arch bootstrap (tens of MB) and can run
for minutes on a slow link. The operator runs it; monitor read-only with
`ls /var/lib/machines/`. Never start a second pull while one is running.

## Preflight — resolve host facts on the box

Run on the target box and fill every `<placeholder>`. Do not carry values
from a prior run.

| placeholder | resolve from |
|-------------|--------------|
| `<machine>` | default `agent-sandbox`; **ask the operator** to confirm |
| `<user>` | default `$USER-agent`; **ask the operator** to confirm |
| `<home>` | the operator's home inside the machine (default: the operator's own home path); **ask the operator** to confirm |
| `<binds>` | the host paths to bind into the machine: RW working state (repos, pi config and sessions, caches) and RO references; **ask the operator** to confirm the list (Phase 1 carries one operator's confirmed list as a worked example) |
| `<ssh-key-files>` | SSH private key files to provision into the machine (may be none; keys may live only in the keyring); **ask the operator** |
| `<gpg-keyids>` | GPG secret keyids to export for the machine (SSH + signing); **ask the operator** |
| `<ssh-agent>` | use the gpg-agent as the SSH agent inside the machine? (yes/no; only the imported `<gpg-keyids>` are served); **ask the operator** |
| `<tmp-dir>` | key export dir: the operator sets `TMP_DIR` to a dir they can look at easily (e.g. `~/tmp`); exports land in the fixed subdir `$TMP_DIR/<machine>`, bound read-only into the machine at the same path for key import |

MUST CONFIRM on-box before Phase 3:

- The operator confirms `<machine>`, `<user>`, and `<home>`.
- The operator confirms `<ssh-key-files>` and `<gpg-keyids>` (empty is fine).
- The operator confirms `<ssh-agent>` (gpg-agent as SSH agent, yes/no).
- The operator confirms `<binds>`; every source exists on the box (the
  Phase 1 existence check proves it).
- `machinectl pull-tar` can reach the Arch download host (Phase 0 `Expect`).

## Checklist

- [ ] Phase 0: pull the Arch bootstrap image
- [ ] Phase 1: machine settings file with binds
- [ ] Phase 2: export keys on the host (SSH + GPG)
- [ ] Phase 3: init script inside the machine (user, keys, agent)
- [ ] Phase 4: start, verify, and clean up the key dir

## Phase 0: pull the Arch bootstrap image

```bash
# [admin]
machinectl pull-tar https://archlinux.org/download/archlinux-bootstrap-x86_64.tar.gz
```

Why: the machine needs a rootfs. The Arch bootstrap ships systemd, so
`--boot` works with no extra install, and it is the same distro as the host.

Expect: the image lands under `/var/lib/machines/<machine>/` and
`machinectl list` shows it.

Rollback: `sudo rm -rf /var/lib/machines/<machine>`.

## Phase 1: machine settings file with binds

systemd.nspawn `Bind=` sources are literal paths: no globs, and a missing
source fails the mount and the machine will not start. Test every source
from the confirmed `<binds>` list first.

```bash
# [either] read-only
for p in <binds>; do
    [[ -e "$p" ]] || echo "missing: $p"
done
```

Why: a bind path that does not exist on the host aborts the first
`machinectl start`, and the error names the mount, not the cause. The check
turns that into a readable list.

Expect: no `missing:` lines. Drop a missing path from the list (or create
it on the host), then re-run the check.

Then write the settings file from the confirmed list. The block below is
one operator's confirmed list, a worked example: replace the
`Bind=`/`BindReadOnly=` lines with your own.

```bash
# [admin]
sudo install -d -o root -g root -m 755 /etc/systemd/nspawn
sudo install -m 644 -o root -g root /dev/stdin /etc/systemd/nspawn/<machine>.nspawn <<'EOF'
[Exec]
Boot=yes
PrivateUsers=yes
Environment=HOME=<home>

[Files]
BindReadOnly=/etc/ca-certificates
BindReadOnly=/etc/ssl
BindReadOnly=/usr/share/ca-certificates
BindReadOnly=<home>/.tool-versions
BindReadOnly=<home>/.ssh/config
BindReadOnly=<home>/.ssh/authorized_keys
BindReadOnly=<home>/.gnupg/gpg.conf
BindReadOnly=<home>/.gnupg/gpg-agent.conf
Bind=<home>/.agents
Bind=<home>/.babashka
Bind=<home>/.cache/clojure
Bind=<home>/.config/clojure
Bind=<home>/.config/emacs
Bind=<home>/.config/goose
Bind=<home>/.config/pi
Bind=<home>/.deps.clj
Bind=<home>/.gitlibs
Bind=<home>/.local/bin
Bind=<home>/.m2
Bind=<home>/.pi
Bind=<home>/git
Bind=<home>/tmp
Bind=<home>/.ssh/known_hosts
Bind=/opt/llm
Bind=/var/lib/llm
EOF
```

Why: the settings file persists the binds and boot mode, replacing the shell
profile plumbing. RW binds are the working state (git, pi config and
sessions, caches); RO binds are read-only references. The gpg config
files are bound read-only for coherence; only the keys are copied over
(Phase 2/3). The `.pub` files are exported with the private keys in
Phase 2 and installed in Phase 3, so no glob appears here.
`PrivateUsers=yes` keeps container root unprivileged on the host.

Expect: `/etc/systemd/nspawn/<machine>.nspawn` exists, and
`grep -c '^Bind' /etc/systemd/nspawn/<machine>.nspawn` equals the number of
entries in the confirmed `<binds>` list.

Rollback: `sudo rm /etc/systemd/nspawn/<machine>.nspawn`.

## Phase 2: export keys on the host

Export into the fixed subdir `$TMP_DIR/<machine>`, then import in Phase 3.

```bash
# [admin] — interactive pinentry prompts; this is the security boundary
# Set TMP_DIR to a dir you can look at easily (e.g. ~/tmp).
export TMP_DIR="${TMP_DIR:-$HOME/tmp}"
dir="$TMP_DIR/<machine>"
install -d -m 700 "$dir"
echo "exporting into: $dir"

# SSH key files (file-based keys only; skip if none)
for k in <ssh-key-files>; do
    install -m 600 "$HOME/.ssh/$k" "$dir/$k"
    [[ -f "$HOME/.ssh/$k.pub" ]] && install -m 644 "$HOME/.ssh/$k.pub" "$dir/$k.pub"
done

# GPG secret keys (covers SSH via the agent and commit signing)
for id in <gpg-keyids>; do
    gpg --export-secret-keys "$id" | install -m 600 /dev/stdin "$dir/$id.asc"
done
```

Why: the machine must use the operator's keys, but only the chosen ones.
Exporting on the host keeps the passphrase prompt in the operator's own
terminal; nothing is generated inside the machine. The fixed subdir
name makes the export visible and easy to clean up. The `.pub` files are
exported next to the private keys and installed in Phase 3; the settings
file binds no glob.

Expect: `$dir` holds one file per key (private `600`, `.pub` `644`).
`Record:` `<dir>`: the fixed path Phase 3 binds and the init script reads.
Later blocks name it `<dir>`.

Rollback: `rm -rf "$dir"` (the exports are copies; the host keyring is
untouched).

## Phase 3: init script inside the machine

Bind the key dir read-only at the same path, then run the init script
once. It is idempotent: re-running it is a no-op for existing state.

```bash
# [admin]
machinectl start <machine>
machinectl bind --read-only <machine> <dir> <dir>
```

```bash
# [admin] install the init script from this skill
sudo install -m 755 -o root -g root \
    <ar-llm>/skills/nspawn-sandbox-machine/scripts/init-machine.sh \
    /var/lib/machines/<machine>/usr/local/sbin/init-machine.sh
```

```bash
# [machine] as root
# Pass --ssh-agent only if <ssh-agent> is yes.
TMP_DIR=<dir> /usr/local/sbin/init-machine.sh <user> <home> --ssh-agent
```

Why: the init script is versioned in this skill, not embedded here. It
creates the user and imports only the exported keys (private and `.pub`);
the gpg config files are bound read-only from the host, so nothing local
is written. Inside the machine, run per-user commands with
`runuser -u <user> --`, never `sudo -u` (a minimal bootstrap rootfs may
not carry `sudo`).
With `--ssh-agent`, `SSH_AUTH_SOCK` points at the gpg-agent SSH socket
(the host's `gpg-agent.conf` carries `enable-ssh-support`); only the
imported keys are served. The machine needs a pinentry for
passphrases: install `pinentry` inside the machine if the host's
`pinentry-program` path does not exist there.

Expect: `id <user>` succeeds; `ls -la <home>/.ssh` shows the keys;
`runuser -u <user> -- gpg --list-secret-keys` lists `<gpg-keyids>`.

Rollback: `userdel -r <user>`; `umount <dir>` in a `[machine]` shell;
`rm -rf <dir>` on the host.

## Phase 4: start and verify

```bash
# [admin]
machinectl enable <machine>
machinectl start <machine> || machinectl status <machine>
machinectl shell <user>@<machine> 'export SSH_AUTH_SOCK="$HOME/.gnupg/S.gpg-agent.ssh"; gpg-connect-agent /bye >/dev/null; id; echo HOME=$HOME; ssh-add -l'
```

Why: confirm the machine boots, the user exists, and the agent serves only
the provisioned keys. Phase 3 already started the machine, so `start` is
guarded with `|| machinectl status` to keep the step idempotent. The check
sets `SSH_AUTH_SOCK` inline and starts the agent with `gpg-connect-agent`:
a `machinectl shell` command runs a non-interactive shell, which does not
source `.bashrc`.

Expect: the shell prints `uid=<user>`, `HOME=<home>`, and `ssh-add -l`
lists only the provisioned keys.

Then clean up the key dir: the exported private keys must not stay on the
host disk, and the read-only bind must not persist. The machine keeps
running.

```bash
# [machine] as root
umount <dir>
```

```bash
# [admin]
rm -rf <dir>
```

Why: the exports are copies; deleting them leaves the host keyring
untouched and removes the keys from the machine's reach.

Expect: `rm` reports nothing; inside the machine `ls <dir>` fails.

Rollback: `machinectl disable --now <machine>`; re-run Phase 2 if the keys
are needed again.

## Stop signs

| symptom | cause | rollback |
|---------|-------|----------|
| `pull-tar` fails | download host unreachable | retry; nothing written yet |
| machine boots but `HOME` is wrong | `<home>` confirmed wrong in Preflight | fix the settings file, `machinectl reboot <machine>` |
| `ssh-add -l` lists extra keys | key dir held more than `<ssh-key-files>`/`<gpg-keyids>` | re-run Phase 2 with the confirmed lists, re-import |
| init script leaves a half-provisioned user | script failed midway | `userdel -r <user>`, re-run Phase 3 |
| machine fails to start after Phase 1 | a `Bind=` source does not exist on the host | drop or create the path in the settings file, then `machinectl start <machine>` |
| key dir remains bound | Phase 3 did not finish | `umount <dir>` in `[machine]`; `rm -rf <dir>` on the host |

## Finish conditions

A run is complete only when:

- [ ] Every Checklist row is checked.
- [ ] Phase 4 verified: `id`, `HOME`, and `ssh-add -l` lists only the
      provisioned keys.
- [ ] The key dir is gone: unmounted inside the machine, deleted on the
      host.
- [ ] Every `Expect:` verdict was recorded from operator-observed output.

## Self-check before you report completion

- [ ] You executed no state-changing command on the box; every write was a
      copy-ready block that the operator ran.
- [ ] Every hand-off used two messages: explanation first, then a final
      message with commands only, `; `-joined per command group.
- [ ] Preflight values were confirmed with the operator this run, never
      carried from a prior run or memory.
- [ ] Every bind source passed the Phase 1 existence check; no glob and no
      missing path appears in any `Bind=`/`BindReadOnly=` line.
- [ ] No `sudo -u` appears in any block or in the init script; per-user
      commands inside the machine use `runuser -u <user> --`.
- [ ] The key dir was deleted after verification.

## Deferred

- A systemd user service inside the machine for the gpg-agent (the manual
  launch is the current model, matching the `gpg-user-agents` runbook).
- Network shaping (veth/bridge) if the machine should not share the host
  network.
- GPU passthrough (not needed for pi).
