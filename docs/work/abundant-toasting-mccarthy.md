# repos-pull both ways: edit and add notes in the vault, have them land on the hosts

**TL;DR.** `repos-pull` becomes a two-way sync of md and txt files between each host's `~/repos` and the laptop's
vault `~/repos-vault/<host>/`: checkouts and worktrees, edits, new files and deletions, both ways. Conflicts
never overwrite: the host keeps its version, the laptop's goes beside it as a conflict copy. The host side gets a
write path confined to md/txt files, outside dot folders: an rsync daemon (filter-enforced, in bwrap) as a third
branch of the same key's forced command. Two repos: dotfiles (laptop, direct to master) and nixed (host side, a PR,
then a switch on both hosts).

**Resume here** (2026-12-08):
- **Verified:** the user's scope (below). Probes in this guest (rsync 3.5.0): a daemon run as a forced command
  (`rsync --config=… --server --daemon .`) with a `filter` refuses every path its rules exclude: an edit to an
  excluded file, `.git/hooks/pre-commit`, a `.sh` file, a symlink. `--delete` removed a deleted, included file and
  left excluded ones. Without `+ */` it refuses every folder, so no writes at all. A `P` rule acts as a plain
  exclude in a daemon filter.
- **Not verified:** the symlink-traversal case (a host folder that is a symlink pointing outside `~/repos`), bwrap
  on the hosts, `--delete-missing-args` through a daemon. No real host, sshd or Obsidian was involved (a guest
  can't reach either).
- **Blocks:** nothing.
- **Next:** build step 1, the riskiest: the daemon's confinement.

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
   `~/.cache/repos-pull/<host>/out/`. Then:
   `rsync -rt -O --files-from=… --from0 --delete-missing-args out/ host::repos/` over the same `$rsh`. Paths
   listed but absent from the outbox are deletions. Once it succeeds, the outbox is applied to S, so S is the host
   as of now.
5. **Vault update:** S → V as today, without `--chmod=F-w` (files writable), excluding the set **P**: paths
   where V differs from both B and S. These are edits made during the pass, or not yet pushed. Excluded paths are
   not overwritten or deleted. Also excluded: anything not md/txt (no `--delete-excluded`), so an image pasted
   in Obsidian stays on the laptop.
6. **Base:** S → B, excluding P (B keeps the old base for those paths, so the next pass still sees them as the
   laptop's changes against the right ancestor).

**A push that fails** (host away, or not switched yet: rrsync answers the daemon command with a refusal) does not
advance B or S for those paths. They stay in P, are retried next pass, and are logged once, like today's
"a pass failed".

**Known race, documented:** between step 2's read and step 4's write (about a second), an agent writing the same
file is overwritten. The daemon can't compare-and-swap. No host-side code for it: rare, and the agent's version
is still in git or its context.

### The loop

The loop also wakes on changes in the vault. Fd 8 carries both watchers: the host's, and a local
`inotifywait` on `$vault/repos` and `$vault/worktrees` (md/txt and folder events, same line format). The settle,
gap and full timers stay as they are.

A pass's own writes cause one extra event. The pass that follows finds nothing to do (accepted: cheap). Pushes
likewise wake the host's watcher once.

The laptop folder writes with a local rsync, under the same filter, into `$REPOS_PULL_LOCAL`.

### Host side (nixed)

- **`modules/repos-pull/command.sh`:** a new case for `rsync --server --daemon .`, exactly. It runs
  `bwrap` with only `@root@` writable, `/nix/store` read-only, `--unshare-all --die-with-parent`, then
  `rsync --config=@rsyncd@ --server --daemon .`. Pulls (rrsync `-ro`) and the watcher are unchanged.
- **`modules/repos-pull/rsyncd.conf`** (new, `@root@` filled in):
  - `use chroot = no`, `read only = no`, `write only = yes`, `munge symlinks = yes`;
  - `refuse options` with perms, owner, group, devices, specials and links;
  - `filter`: the pull's own rules — the four skipped folders out, `.claude/worktrees/` in, every other dot
    entry out, `+ */`, md/txt in, everything else out.
- **`modules/repos-pull.nix`:** substitutes `@rsyncd@`, `@bwrap@` and `@rsync@`, and its comments and option
  description change from "read-only" to "md/txt both ways".
- **Hosts' configuration comments:** the stale ones (`~/nixos-repos`, `~/thinkcentre-repos`, "read-only pull")
  are fixed.
- **A dated investigation,** `docs/investigations/2026-12-08-repos-bisync.md`: the probes and their results. The
  12-07 one gets a pointer to it.
- **A `BACKLOG.md` *Next* line:** the switch on both hosts.
- **Its own PR,** reviewed with `/code-review`, merged squashed.

dotfiles' test copy of the daemon config, `tests/fixtures/repos-pull-rsyncd.conf`, carries a "change both alike"
comment, as `watch-local` does for the watcher.

## Build steps (riskiest first)

1. **The daemon's confinement,** in this guest, with the nixed config and bwrap, before any laptop code:
   - a host folder that is a symlink to outside the root: a push to `link/x.md` must fail;
   - a symlink pushed;
   - `.git/config`, `x.sh`, `.envrc`, `.github/a.md`: each refused;
   - `--delete-missing-args`: deletes an included file, refuses an excluded one;
   - `-p` refused.

   If traversal gets through, bwrap's bind (only the root mounted) has to stop it: check that too. Results go in
   nixed's investigation.
2. **nixed:** command.sh, rsyncd.conf, module; its check (`AGENTS.md`, *Setup*); then the PR, review and merge.
3. **dotfiles:** `repos-pull`: base/stage layout, listing, classify, push, the P-excluded vault update, orphans,
   the vault watcher in the loop, and the laptop's local write.
4. **dotfiles tests and the stub** (below). Then the README section, rewritten: two-way, conflicts, orphans, the
   accepted risks, the upgrade.
5. **`/code-review` of the dotfiles change.** Commit to master and push. The commit message says what to run:
   on the laptop, `git pull` and `systemctl --user restart 'repos-pull@*'`; on both hosts, nixed's switch first.

## Verification (the acceptance checks)

**The bats suite.** `tests/stub/repos-pull-ssh` gains the daemon case: it runs the real `rsync --server --daemon`
with the fixture config rooted at the fixture tree. Every existing test passes, except "the vault's files are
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
12. The daemon refuses, through the stub:
    - `.git/config`, `x.sh`, a symlink, a write through a host symlink pointing out of the root;
    - the push's other files still land.
13. A host that refuses writes (the stub's rrsync answer):
    - the pull still works;
    - the edit stays in the vault;
    - one log line;
    - pushed once writes are accepted.
14. A first pass with no base (upgrade from the read-only layout): nothing pushed, B created.
15. `laptop`: an edit in `laptop/repos/` is written to `$REPOS_PULL_LOCAL`.
16. The loop: an edit in the vault (an event line from the vault watcher) triggers a pass that pushes it.

**The rest:**
- `LC_ALL=C.UTF-8 /tmp/bats/bin/bats tests/` all pass. `shellcheck` is clean on the files `AGENTS.md` lists.
- nixed's check passes.
- **Can't be checked from a guest:** the real hosts' sshd → bwrap → daemon, and Obsidian's own writes. They are
  the user's after the switch:
  - edit a file in the vault and see it in `/workspace` within seconds;
  - create one in a new folder;
  - edit the same file on both sides and see the conflict copy;
  - `journalctl --user -u 'repos-pull@*'`.

## `/goal` condition

repos-pull syncs md/txt both ways per this plan: the nixed PR (daemon + bwrap + config) is merged after
`/code-review`; dotfiles' repos-pull, tests 1–16 and README are on master after `/code-review`; the full bats suite
and shellcheck pass; this plan file is deleted in the final dotfiles commit; and the user has been told the switch
and restart steps and what could not be verified from the guest.
