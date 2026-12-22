---
name: org-roam-adhoc-memory
description: Query and modify the org-roam knowledge base. Use when the user asks what you know about a topic, to remember or add a note, to append a journal entry, or to search, read, link, or traverse existing notes. All operations use bash scripts. Never call org or org-roam functions directly and never construct elisp manually.
compatibility: Requires bash, jq, and a running emacsclient with org-roam. The scripts load the bundled Elisp library (org-roam-adhoc-memory.el in the skill directory) and read config from ar-llm/org-roam-adhoc-memory.json.
---

# Org-Roam Adhoc Memory

Act as a careful librarian of this vault: read before you write, and never
invent structure.

Link nodes with inline `[[id:UUID][Title]]` links in the body. Reserve
`:ROAM_REFS:` for a node's external identity (URL, cite key, file), not node
to node links. See [Linking nodes](#linking-nodes).

Query and modify your org-roam zettelkasten via the dedicated bash scripts
below.

**Never call `org`, `org-roam`, `org-id`, or `org-capture` functions
directly** - not with `emacsclient`, not through the REPL, not by any other
route. Never construct elisp s-expressions yourself. Every read and every
write goes through the scripts. This keeps every node ID a standard UUID, so
new nodes match the rest of the vault. If a script cannot do what you need,
ask the user; do not reach for the underlying functions.

```bash
# Bad: bypasses the scripts, no UUID guarantee.
emacsclient --eval '(org-id-get-create)'
# Good: the supported path.
scripts/create.sh "Title" "Content"
```

Scripts live at `$PI_CODING_AGENT_DIR/skills/org-roam-adhoc-memory/scripts/`
(default `~/.config/pi/agent/skills/org-roam-adhoc-memory/scripts/`).

All scripts return JSON on stdout. Errors return JSON on stderr with exit code 1.
Pipe to `jq .` for readable output.

**Wrap every script call in `timeout 30`.** Some calls decrypt `.org.gpg`
files and can open a gpg passphrase dialog. Without a timeout, the call
blocks until the user answers the dialog. See
[GPG passphrase timeout](#gpg-passphrase-timeout).

## How to work

The scripts are independent building blocks. Combine them in any order the
task needs; only two orderings are mandatory.

1. Run `scripts/sync.sh --check` once at session start, before any other
   call. See [Sync](#sync-check-first-ask-before-pulling).
2. Read before you write. Locate the node, confirm its exact title or ID,
   then write. After a write, verify it (see
   [Verify a write](#verify-a-write)).

Pick the script by intent:

| Intent | Script |
| --- | --- |
| Find nodes by text | `search.sh` |
| Read one node | `retrieve.sh` |
| Neighbors of a node | `links.sh` |
| Multi-hop neighborhood | `graph.sh` |
| New file or top-level heading | `create.sh` |
| Heading under an existing node | `add-child.sh` |
| Rewrite an existing body | `edit-entry.sh` |
| Rename a heading | `rename.sh` |
| Set or clear aliases | `alias.sh` |
| Journal entry for a date | `append-journal.sh` |
| List all nodes | `list-nodes.sh` |

Flows mix freely. For example, `search.sh` -> `retrieve.sh` -> `graph.sh` ->
`retrieve.sh` to explore, or `search.sh` -> `retrieve.sh` ->
`edit-entry.sh` -> `retrieve.sh` to change one body. There is no single
required sequence beyond the two rules above.

## Script output

All scripts return JSON.

`search.sh` and `list-nodes.sh` return an array of node objects:

```jsonc
{"title": "...", "id": "<uuid>", "file": "<path relative to roam dir>",
 "level": 2, "todo": "", "priority": "", "tags": [], "aliases": [],
 "refs": [], "properties": {}}
```

`retrieve.sh` returns one object:

```jsonc
{"title": "...", "file": "...", "content": "...", "truncated": false}
```

`links.sh` returns one object with neighbor arrays:

```jsonc
{"title": "...", "id": "<uuid>", "outgoing": [node, ...], "incoming": [node, ...]}
```

`graph.sh` returns an array of hop entries:

```jsonc
[{"title": "...", "id": "<uuid>", "hop": 0}]
```

## Sync (check first, ask before pulling)

At the start of a session, before any other operation, check whether the
vault is behind its remote:

```bash
scripts/sync.sh --check
```

The check fetches from the remote (about 1 s) and reports
`{"status":"up-to-date"|"behind","behind":N,"ahead":N,"dirty":bool}`.
It never modifies the working tree.

- `status` is `up-to-date`: proceed.
- `behind` is greater than 0: tell the user the vault is N commits behind
  and ask whether to sync. Syncing pulls the remote notes and takes longer
  than a normal call. On yes, run `scripts/sync.sh`. On no, proceed with
  the stale vault, state in your results that the vault is stale, and do
  not ask again this session.
- `dirty` is true: report the local uncommitted changes to the user. Do not
  pull.
- The check fails (network error): proceed without syncing and mention it
  once. Do not retry.

`scripts/sync.sh` without flags does two steps. First it runs
`git pull --ff-only` in the roam repository. The pull is fast-forward only:
it never rewrites local history. Then it refreshes the org-roam database
with `org-roam-db-sync`, so notes pulled from the remote and notes written
by this session become visible to search and retrieve. Without the database
refresh, every query stays stale.

On a git failure (diverged branches, network error), do not retry with force
flags. Report the error to the user and continue only when the user says to.
If the pull succeeds but the database refresh fails, report both parts. The
queries stay stale until the database sync succeeds.

`scripts/db-sync.sh` refreshes the database only and leaves git alone. Run
it after `create.sh`, `append-journal.sh`, `add-child.sh`,
`edit-entry.sh`, `rename.sh`, or `alias.sh`, because those write files but
do not index them.

## Errors (read before retrying a failure)

A failed script returns `{"error":"message"}` on stderr with exit code 1.
Match the message to a category below. Then act. Never retry a failing
command without a user response, except where stated.

### Node or heading not found

```
*ERROR*: Node not found
*ERROR*: Entry not found: <title>
*ERROR*: Parent heading not found: <title>
```

The title or ID did not match anything.

- Do not retry the same call unchanged.
- Run `scripts/search.sh "query"` to find the node. Then run
  `scripts/retrieve.sh --title "Title"` to read the exact title and ID.
- Repeat the original call with the corrected title or ID.

### Temp file not visible to Emacs

```
*ERROR*: Opening output file: No such file or directory, /tmp/query.XXXXXX/result
```

The pi sandbox mounts a private `/tmp`. The script creates its working
directory there. The host Emacs server cannot see that directory.

- Do not retry.
- Tell the user to set `ORG_ROAM_PI_MEMORY_TMPDIR` to a shared directory.
  Use a directory that both the pi process and the Emacs server can see.

  ```bash
  export ORG_ROAM_PI_MEMORY_TMPDIR="$HOME/tmp"
  ```

### GPG passphrase timeout

Decrypting `.org.gpg` files can open a gpg passphrase dialog. The user can be
away from the screen. The call then blocks until the user answers.

- If the command exits with code 124, the dialog waits for the user.
- On timeout, do not retry. Tell the user that a gpg passphrase dialog is
  open. Ask when you can retry.
- Retry only after the user confirms the dialog is answered or ready.

```bash
timeout 30 scripts/retrieve.sh --id UUID
```

### GPG cannot encrypt

```
*ERROR*: GPG did not produce encrypted file
```

or a `gpg:` error that names a missing key (`No public key`, `No secret key`).

Encryption runs gpg inside the Emacs server. It uses the `gpg-encrypt-to`
recipients from the config file.

- Do not retry.
- Ask the user to check the gpg key and agent in the Emacs environment.
  Run `gpg -K` and `gpgconf --list-all`. Retry only after the user confirms
  that the key is available.

## Search

```bash
scripts/search.sh "query" [max_results]
```

Searches node titles, aliases, and properties. Defaults to 10 results.

```bash
timeout 30 scripts/search.sh "project-x" 5
```

## Retrieve

```bash
scripts/retrieve.sh --id UUID
scripts/retrieve.sh --title "Title"
```

Decrypts `.org.gpg` files transparently. Returns `title`, `file`, `content`,
`truncated`.

## Links

```bash
scripts/links.sh --id UUID [outgoing|incoming|both]
scripts/links.sh --title "Title" [outgoing|incoming|both]
```

Defaults to `both`. Shows connected nodes in requested direction(s).

## Linking nodes

To connect two nodes, put an inline id link in the body: `[[id:UUID][Title]]`.
The link creates the edge and its backlink. Put it in the `CONTENT` argument of
`create.sh`, `add-child.sh`, and `edit-entry.sh`.

- Copy the target UUID verbatim from `search.sh` or `retrieve.sh` output.
  Never invent, shorten, or reformat one.
- A node links to any other node this way. The edge is the body text.

`--refs` and the `:ROAM_REFS:` property are not for node-to-node links. They are
for a node's external identity: a URL, a citation key, or a file path. A bare
node UUID in `:ROAM_REFS:` is rejected: org-roam logs
`Invalid ref <uuid>, skipping...` and the link never forms.

```bash
# Good: inline id link in the body. Links to node "Qwen3.8-Flash-Next".
scripts/add-child.sh llm.org.gpg "" "Qwen3.6" "Sibling of [[id:56f90c91-88fb-401a-89bd-a3810ca0384b][Qwen3.8-Flash-Next]]."

# Good: --refs for an external identity (a URL, a cite key, a file).
scripts/create.sh "Strata" "Engine notes. Run on puffin." --refs "https://github.com/Niko1221/Strata/issues/6100"

# Bad: a node UUID in --refs. org-roam logs "Invalid ref" and drops the link.
scripts/create.sh "Qwen3.6" "Sibling note." --refs "56f90c91-88fb-401a-89bd-a3810ca0384b"
```

Success check: after the write, `links.sh --id <new-id> both` lists the target,
and `db-sync.sh` reports no `Invalid ref` warning.

## Graph Traversal

```bash
scripts/graph.sh --id UUID [max_hops]
scripts/graph.sh --title "Title" [max_hops]
```

Multi-hop BFS. `max_hops` is 1-3, defaults to 2.

## Create Note

```bash
scripts/create.sh "Title" "Content" [--file PATH] [--refs REF1 REF2]
```

Auto-picks file path if `--file` omitted. Auto-encrypts to `.org.gpg`.
Each `--refs` value is written to the node's `:ROAM_REFS:` property. Use it only
for an external identity (URL, cite key, file), never a node UUID. Link nodes
with inline `[[id:UUID][Title]]` links in `CONTENT`. See
[Linking nodes](#linking-nodes).

New top-level files use the file-level node template:

```
:PROPERTIES:
:ID:       <id>
:END:
#+TITLE: Title
#+AUTHOR: Andrea Richiardi
```

> **ID format**: IDs are standard org-id UUIDs: 36 lowercase hex characters
> with dashes, in the 8-4-4-4-12 layout (e.g.
> `9da3c48e-dd72-4a14-bd97-38e617cc9064`). The scripts generate this format.
> Copy IDs verbatim from script output; never invent, shorten, or reformat
> one.

Notes added to an existing file become top-level `*` headings with their own `:ID:`.

> **Rule**: a top-level file must contain at least one `*` heading, or it is
> empty and useless. Before creating a new top-level file, check that the
> content argument includes at least one `*` section (e.g. `* Overview`). If
> it does not, ask the user for the sections the file should contain before
> creating it.

## Add Child Heading

```bash
scripts/add-child.sh TARGET PARENT_TITLE CHILD_TITLE CONTENT [--refs REF1 REF2]
```

Inserts a new heading under an existing heading, in that heading's own file.
Use this to nest content under a node, or under a heading that has no ID.

- `TARGET` is a node ID or a node file path (relative to the roam directory).
- `PARENT_TITLE` is the exact headline title to nest under. Use `""` to add a
  top-level heading at the end of the file.
- The new heading gets its own ID and the level below the parent.
- Each `--refs` value is written to the new heading's `:ROAM_REFS:` property.
  Use it only for an external identity (URL, cite key, file), never a node UUID.
  Link nodes with inline `[[id:UUID][Title]]` links in `CONTENT`. See
  [Linking nodes](#linking-nodes).
- The file is encrypted when it ends in `.org.gpg`.
- Use `-` for list items in `CONTENT`. Level-1 headings (lines starting
  with `* `) are rejected; deeper subheadings (`**`) are allowed.

```bash
scripts/add-child.sh contacts.org.gpg "People" "Jane Doe" "Colleague."
```

This is the general form of adding a heading. `create.sh` only makes files or
appends top-level headings; use `add-child.sh` to edit an existing node.

## Edit Entry

```bash
scripts/edit-entry.sh TARGET TITLE CONTENT
```

Replaces the body of an existing heading, in that heading's own file.
Use this to rewrite an entry that already exists, instead of adding a second
copy of it.

- `TARGET` is a node ID or a node file path (relative to the roam directory).
- `TITLE` is the exact headline title to replace the body of.
- The headline, its property drawer and its ID stay unchanged.
- Everything between the property drawer and the end of the section is
  replaced. Subheadings of `TITLE` are preserved.
- Use `-` for list items in `CONTENT`. Level-1 headings (lines starting
  with `* `) are rejected; deeper subheadings (`**`) are allowed.

```bash
scripts/edit-entry.sh life.org.gpg "KeePass Password Safe" "KeePass stores all passwords."
```

The command fails with `Headline not found` when no heading has that title.
Use `retrieve.sh` first to confirm the title.

## Rename Entry

```bash
scripts/rename.sh TARGET TITLE NEW_TITLE
```

Changes the headline title of an existing heading, in that heading's own
file. The heading level, its property drawer and its ID stay unchanged, so
backlinks by ID keep working.

- `TARGET` is a node ID or a node file path (relative to the roam directory).
- `TITLE` is the exact current headline title.
- `NEW_TITLE` must be a single non-empty line.
- The title changes only; the body and any subheadings stay as they are.

```bash
scripts/rename.sh linux.org.gpg "Media server" "albatros"
```

## Set Aliases

```bash
scripts/alias.sh TARGET TITLE ALIASES
```

Sets the `ROAM_ALIASES` property of an existing heading, or removes it when
`ALIASES` is empty. Aliases are alternative titles: `search.sh` and
`retrieve.sh` match them.

- `TARGET` is a node ID or a node file path (relative to the roam directory).
- `TITLE` is the exact current headline title.
- `ALIASES` is a comma-separated string; pass `""` to clear the property.

```bash
scripts/alias.sh linux.org.gpg "albatros" "Media server"
```

## Append Journal

```bash
scripts/append-journal.sh TITLE CONTENT [--date YYYY-MM-DD]
```

Date defaults to today. The file `<journal-dir>/YYYY-MM-DD.org.gpg` is an
org-roam node, not an org-roam daily. This command:

- creates the file with a file-level `:ID:` and a `* YYYY-MM-DD` title when missing
- repairs a file that has no top-level title
- appends `** HH:MM TITLE` followed by `CONTENT` as a level-2 section
- encrypts, because the file ends in `.org.gpg`

Use `-` for list items inside `CONTENT`. Level-1 headings (lines
starting with `* `) are rejected, because in Org they escape the entry
and break the file structure. Deeper subheadings (`**`) are allowed.

## List Nodes

```bash
scripts/list-nodes.sh [max]
```

Lists all nodes, capped at `max` (default 100).

## Verify a write

After any successful `create.sh`, `add-child.sh`, `edit-entry.sh`, or
`append-journal.sh`, confirm the result before you report success:

```bash
timeout 30 scripts/retrieve.sh --id <returned-id>
```

The node must exist and its `:ID:` must be a UUID. For `edit-entry.sh`, run
`retrieve.sh` first to confirm the exact title; the command fails with
`Headline not found` on a mismatch.

## Error Handling

Check errors before parsing stdout:
```bash
err=$(mktemp)
result=$(scripts/search.sh "test" 2>"$err") || { cat "$err"; exit 1; }
echo "$result" | jq .
```

## Debugging

Set `ORG_ROAM_PI_MEMORY_DEBUG=true` to log all activity (input, emacs output, errors):

```bash
ORG_ROAM_PI_MEMORY_DEBUG=true scripts/search.sh "test"
```

Log file paths are configured in `ar-llm/org-roam-adhoc-memory.json` under the `debug` key. Paths support `~` expansion.
