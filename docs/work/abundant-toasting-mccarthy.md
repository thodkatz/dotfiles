# repos-pull both ways: edit and add notes in the vault, have them land on the hosts

**TL;DR.** `repos-pull` becomes a two-way sync of md and txt files between each host's `~/repos` and the laptop's
vault `~/repos-vault/<host>/`: checkouts and worktrees, edits, new files and deletions, both ways. Conflicts
never overwrite: the host keeps its version, the laptop's goes beside it as a conflict copy. The host side gets a
write path confined to md/txt files, outside dot folders: a third branch of the same key's forced command,
`rrsync -wo -munge` (in bwrap) into a fresh, empty staging folder, then a validating applier that moves each file
into `~/repos`. Two repos: dotfiles (laptop, direct to master) and nixed (host side, a PR,
then a switch on both hosts).

**Resume here** (2026-12-08):
- **Verified (build step 1, probes in this guest, rsync 3.5.0):**
  - **Rejected: an rsync daemon rooted at `~/repos`.** Its `filter` and `refuse options` do refuse excluded
    paths, `-p`, `-l`, `-K`, `--no-implied-dirs` and reads, and `--delete-missing-args` deletes only included
    files. But a destination argument through a host symlink to a folder (`host::repos/a/in2/z.md`, with
    `a/in2 -> ../b/.git`) wrote `b/.git/z.md`: the filter checks the path as given, and the receiver follows
    the link. Nothing in rsyncd.conf stops it, and bwrap can't stop a link that stays inside `~/repos`. Implied
    folders also replace a host symlink to a folder with a real folder.
  - **Kept: `rrsync -wo -munge` into a fresh empty folder, in bwrap** (only that folder writable, `/nix/store`
    read-only, `--unshare-all`): symlinks arrive munged, a destination through a link fails (nothing to
    follow). Anything can land in the staging folder (`x.sh` did), so the applier is the boundary.
- **Not verified:** bwrap and rrsync on the hosts (nixpkgs' rrsync, not the patched upstream copy used here),
  sshd's forced command, Obsidian's writes. A guest can't reach a host or the laptop.
- **Blocks:** nothing.
- **Next:** nixed: `apply.sh` with its test, `command.sh`, the module; then dotfiles.

## Context

Today `repos-pull` mirrors md/txt one way (host → vault), with `--delete` and `--chmod=F-w`. A note written in the
vault is deleted by the next pass. The user wants to edit the documents they see in Obsidian, and add new ones
anywhere in the same project structure, with the result on the host, where agents (in the guests,
`/workspace` = the host's `~/repos`) read them.

**The user's decisions (2026-12-08):**
- **Two-way sync, not a separate notes folder.** Edit existing files and add new ones in place.
- **Conflict (both sides changed a file since the last pass): keep both.** The host keeps its version at the
  path. The laptop's version is saved beside it as `<name>.laptop-conflict-<YYYYMMDD-HHMMSS>.<ext>`, on both
  sides, and the service log says so.
- **Worktrees are editable too**, not only the main checkouts.
- **Deleting any file in the vault deletes it on the host,** unless the host changed it meanwhile (a conflict:
  the host's version comes back).

**Risks accepted, said to the user:**
- An edit or new file lands in a git working tree as an uncommitted change. An agent in that checkout may commit
  it with its own work or discard it.
- The key can write md/txt anywhere in `~/repos` outside dot folders (except `.claude/worktrees`), including
  `AGENTS.md`/`CLAUDE.md`. The laptop already has full ssh as `theo`.

**Decided here (not the user's call):**
- Built into `repos-pull`, not unison: unison needs the same version and OCaml build on Arch and nixpkgs, and its
  server writes any path it is sent.
- One key: the existing key's forced command gets a third branch.
- File types stay md and txt, as the pull's.
- The laptop's own folder (`laptop/`) syncs both ways too, through the same code with a local write.

## Design

### The pass: three-way, per host

Three trees, all in host layout:
- **B (base),** `~/.cache/repos-pull/<host>/base/`: per file, the content both sides last agreed on. New. The
  current stage carries it over on the first pass after the upgrade.
- **S (stage),** `~/.cache/repos-pull/<host>/stage/`: the host's fresh snapshot, pulled as today (rsync's delta
  basis).
- **V (vault):** `<host>/repos/…` and `<host>/worktrees/<rel>/<name>/…`, mapped back to host paths
  (`<rel>/.claude/worktrees/<name>/…`) by the worktree roots found in B.

The cache moves from `<host>/` to `<host>/stage/`. A missing `base/` means a first pass: no laptop changes, and B
is set from S at the end.

**A pass:**
1. **List** V and B: md/txt regular files, `path size mtime` each (one `find` per tree, awk for the mapping).
   **L** is every path whose entry differs (or exists on one side only).
2. **Pull** the host → S: today's rsync, unchanged.
3. **Classify** each path in L (`cmp` confirms a content change, so an mtime-only difference is no change):
   - **S = B** (the host didn't change it): push V's state. Write or delete.
   - **S ≠ B and S = V** (the same change on both sides): nothing to do.
   - **S ≠ B, otherwise:** a conflict.
     - Laptop edited or created it: push V's content as the conflict copy (a new path), then V takes S's version.
     - Laptop deleted it: the host's version comes back.
     - Host deleted it, laptop edited: the conflict copy is pushed.
     - Each conflict gets one log line.
   - **A path in a worktree that is gone from S:** not pushed, so no stray `.claude/worktrees/<name>/` is made on
     the host. V's file moves to `~/repos-vault/<host>/orphans/<rel>/<name>/…`, with a log line.
4. **Push** in one rsync. Each outgoing file is copied (with its mtime) into an outbox in host layout,
   `~/.cache/repos-pull/<host>/out/`, and the deletions go in `out/repos-pull-deletes` (NUL-separated; no md or
   txt name, so never a real note). Then `rsync -rt out/ host:` over the same `$rsh`. Then **re-pull** (step 2
   again), so S is what the host really holds, whatever the applier refused or an agent changed meanwhile.
5. **Vault update:** S → V as today, without `--chmod=F-w` (files writable), excluding the set **P**: paths
   where V differs from both B and S. These are edits made during the pass, or not yet pushed. Excluded paths are
   not overwritten or deleted. Also excluded: anything not md/txt (no `--delete-excluded`), so an image pasted
   in Obsidian stays on the laptop.
6. **Base:** S → B, excluding P (B keeps the old base for those paths, so the next pass still sees them as the
   laptop's changes against the right ancestor).

**A push that fails or is refused** (host away; not switched yet, when `rrsync -ro` refuses a write; a path the
applier refuses) does not advance B for those paths: after the re-pull S still differs from V. They stay in P, are retried next pass, and are logged once, like today's
"a pass failed".

**Known race, documented:** between step 2's read and step 4's write (about a second), an agent writing the same
file is overwritten. The push can't compare-and-swap. No host-side code for it: rare, and the agent's version
is still in git or its context.

### The loop

The loop also wakes on changes in the vault. Fd 8 carries both watchers: the host's, and a local
`inotifywait` on `$vault/repos` and `$vault/worktrees` (md/txt and folder events, same line format). The settle,
gap and full timers stay as they are.

A pass's own writes cause one extra event. The pass that follows finds nothing to do (accepted: cheap). Pushes
likewise wake the host's watcher once.

The laptop folder writes with a local rsync, under the same filter, into `$REPOS_PULL_LOCAL`.

### Host side (nixed)

- **`modules/repos-pull/command.sh`:** the cases on `SSH_ORIGINAL_COMMAND`:
  - `rsync --server --sender …`: today's `rrsync -ro` on the root.
  - `rsync --server …` (a push): a fresh `mktemp -d` staging folder, then `rrsync -wo -munge` on it inside
    `bwrap` (only the staging folder writable, `/nix/store` read-only, `--unshare-all --die-with-parent`). Then
    `apply.sh`, then the staging folder is removed.
  - `repos-pull-watch`: unchanged.
  - anything else: rrsync's refusal, as today.
- **`modules/repos-pull/apply.sh`** (new), the boundary. It moves each regular file in the staging folder to the
  same path under the root, and deletes each path in `repos-pull-deletes`. A path is refused (one line on
  stderr, which ssh carries to the laptop's log) unless:
  - it is relative, with plain components (no empty, `.` or `..`);
  - it has no component starting with `.`, except `.claude/worktrees/<name>/…`, where `<name>` already exists;
  - it has no `node_modules`, `venv`, `site-packages` or `__pycache__` component;
  - its name ends in `.md` or `.txt`, any case;
  - every folder on the way that exists is a real folder, not a symlink, and the target, if there, is a regular
    file. A missing folder is made one level at a time.

  A write is a temp file in the target's folder, then `mv -T` over it: an agent never reads half a file. A
  delete removes a regular file only.
- **`modules/repos-pull/apply-test.sh`** (new): plain bash, runnable in the VM, covering each refusal and each
  allowed case (nixed has no test suite: "logic tested in isolation").
- **`modules/repos-pull.nix`:** substitutes `@bwrap@`, `@rrsync@`, `@apply@` (and what apply needs), and its
  comments and option description change from "read-only" to "md/txt both ways".
- **Hosts' configuration comments:** the stale ones (`~/nixos-repos`, `~/thinkcentre-repos`, "read-only pull")
  are fixed.
- **A dated investigation,** `docs/investigations/2026-12-08-repos-bisync.md`: the probes, the rejected daemon
  and why. The 12-07 one gets a pointer to it.
- **A `BACKLOG.md` *Next* line:** the switch on both hosts.
- **Its own PR,** reviewed with `/code-review`, merged squashed.

dotfiles' stub stands in for the push branch: it receives into a staging folder with a plain `rsync --server`,
then copies the files in and runs the deletions. It doesn't validate: the applier's own test does.

## Build steps (riskiest first)

1. **The write path's confinement:** done (see *Resume here*).
2. **nixed:** apply.sh and its test, command.sh, the module; its check (`AGENTS.md`, *Setup*); then the PR, review and merge.
3. **dotfiles:** `repos-pull`: base/stage layout, listing, classify, push, the P-excluded vault update, orphans,
   the vault watcher in the loop, and the laptop's local write.
4. **dotfiles tests and the stub** (below). Then the README section, rewritten: two-way, conflicts, orphans, the
   accepted risks, the upgrade.
5. **`/code-review` of the dotfiles change.** Commit to master and push. The commit message says what to run:
   on the laptop, `git pull` and `systemctl --user restart 'repos-pull@*'`; on both hosts, nixed's switch first.

## Verification (the acceptance checks)

**The bats suite.** `tests/stub/repos-pull-ssh` gains the push case (above). Every existing test passes, except "the vault's files are
read-only", which becomes "the vault's files are writable". That is the user's change.

New tests:
1. An edit in the vault reaches the host; the next pass changes nothing on either side.
2. A new file, in an existing folder and in a new one, is created on the host.
3. A delete in the vault deletes the file on the host.
4. Both sides changed a file:
   - the host keeps its version;
   - `*.laptop-conflict-*.md` exists on both sides with the laptop's content;
   - the log says so.
5. The same edit on both sides: no conflict copy.
6. Deleted here, changed there: the host's version is back in the vault, and the host is untouched.
7. Changed here, deleted there: a conflict copy on the host.
8. An edit in a worktree reaches `<repo>/.claude/worktrees/<name>/` on the host.
9. An edit in a worktree that is gone from the host:
   - the edit is in `orphans/`;
   - no `.claude/worktrees/<name>` is recreated on the host.
10. An edit made during a pass (the stub edits the vault file when the push runs) survives the vault update and
    is pushed next pass.
11. A png in the vault is neither pushed nor deleted. A symlink in the vault is not pushed. An edit through
    `README.md -> AGENTS.md` pushes `AGENTS.md`.
12. A push the host refuses part of (the stub drops one file, as the applier would): that file stays the
    laptop's change, retried next pass; the others land. The refusals themselves are `apply-test.sh`'s: a
    `.git/config`, a `.sh`, a `.github/a.md`, a new `.claude/worktrees/<name>`, a path through a symlink in or
    out of the root, a symlink target, `..`; allowed: a new file in new folders, an edit, a worktree file, a
    delete.
13. A host that refuses writes (not switched: the stub answers as `rrsync -ro` does):
    - the pull still works;
    - the edit stays in the vault;
    - one log line;
    - pushed once writes are accepted.
14. A first pass with no base (upgrade from the read-only layout): nothing pushed, B created.
15. `laptop`: an edit in `laptop/repos/` is written to `$REPOS_PULL_LOCAL`.
16. The loop: an edit in the vault (an event line from the vault watcher) triggers a pass that pushes it.

**The rest:**
- `LC_ALL=C.UTF-8 /tmp/bats/bin/bats tests/` all pass. `shellcheck` is clean on the files `AGENTS.md` lists.
- nixed's check passes, and `bash modules/repos-pull/apply-test.sh` does.
- **Can't be checked from a guest:** the real hosts' sshd → bwrap → rrsync → apply, and Obsidian's own writes. They are
  the user's after the switch:
  - edit a file in the vault and see it in `/workspace` within seconds;
  - create one in a new folder;
  - edit the same file on both sides and see the conflict copy;
  - `journalctl --user -u 'repos-pull@*'`.

## `/goal` condition

repos-pull syncs md/txt both ways per this plan: the nixed PR (apply.sh + its test, the push branch in bwrap) is merged after
`/code-review`; dotfiles' repos-pull, tests 1–16 and README are on master after `/code-review`; the full bats suite
and shellcheck pass; this plan file is deleted in the final dotfiles commit; and the user has been told the switch
and restart steps and what could not be verified from the guest.
