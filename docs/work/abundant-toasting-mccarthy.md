# repos-pull both ways for your own notes: write them in the vault, have them land on the hosts

**TL;DR.** The user's notes written in the laptop's vault `~/repos-vault/<host>/`, anywhere in a host's checkouts or
worktrees, go to that host's `~/repos`, where agents read them. Edits and deletions of those notes follow,
both ways. Every file that came from the host (the agents' docs) stays read-only, as today. Conflicts never
overwrite: the host keeps its version, the laptop's goes beside it as a conflict copy. The host's side of the
key gets a write path:
- `rrsync -wo -munge`, in bwrap, into a fresh, empty staging folder;
- then a validating applier. It only creates new md/txt files outside dot folders, or changes ones the laptop
  created, which it lists outside `~/repos`.

Two repos:
- dotfiles: the laptop side, straight to master;
- nixed: the host side, as a PR, then a switch on both hosts.

**Resume here** (2026-12-08):
- **Verified (probes in this guest, rsync 3.5.0; nixed's `docs/investigations/2026-12-08-repos-bisync.md`):**
  - An rsync daemon rooted at `~/repos` can be steered through a host symlink past its filter, so it's rejected.
  - `rrsync -wo -munge` into a fresh folder in bwrap confines the receiver. The applier decides what lands.
  - Probed: `rsync --delete` over a folder that still holds an excluded file exits 0 (`cannot delete non-empty
    directory`), and anchored `--exclude-from --from0` paths need wildcard escaping.
- **Built, on nixed PR #115 (branch `repos-bisync`, pushed):**
  - `apply.sh` with its ownership list and the expected sha256s, refusing the names agents act on, run in bwrap;
    `apply-test.sh`; `command.sh`'s push branch; the module; the investigation; `AGENTS.md`;
  - the check and the applier's test pass.
- **Built, dotfiles' worktree `repos-notes` (`65ad25c`, then the review's fixes, local only, not yet on
  master):**
  - `repos-pull`, the stub, `tests/repos-pull.bats` 44/44, the README, the BACKLOG lines, a knowledge note;
  - the real client ran end to end against the rendered `command.sh` (rrsync and the applier in bwrap).
- **Reviewed:** `/code-review high` on both changes. Fixed, each with a test:
  - instruction-file names;
  - the applier in bwrap;
  - compare-and-swap by sha256;
  - `own` saved after the push and pruned;
  - a conflict resolved at once (one copy while the user types);
  - the user's notes deleted on the host kept in `orphans/`;
  - the seed's `own`;
  - a worktree's `.git` pulled;
  - a vault-only symlink left alone.

  Left as they are, with reasons in the investigation: one refusal fails the push; the duplicated path walk;
  `watch-vault`'s own events.
- **Not verified:** bwrap and nixpkgs' rrsync under sshd on a host, and Obsidian's writes. A guest can't reach a
  host or the laptop.
- **Blocks:** nothing.
- **Next:** a second `/code-review` of the fixes; then merge #115, commit dotfiles to master, delete this plan.

## Context

Today `repos-pull` mirrors md/txt one way (host → vault), with `--delete` and `--chmod=F-w`. A note written in the
vault is deleted by the next pass. The user wants to add their own notes anywhere in the same project structure in
Obsidian, and have them land on the host, where agents (in the guests, `/workspace` = the host's `~/repos`) read
them.

**The user's decisions (2026-12-08):**
- **In place, not a separate notes folder:** a note goes next to the repo's docs.
- **The agents' docs stay read-only** (the user's correction, after first choosing full two-way sync). Every file
  that came from the host is never changed or deleted from the laptop. An edit or delete there in the vault is
  undone by the next pass, and a forced edit is kept as a conflict copy.
- **The user's own notes** (files created in the vault): sent, then editable and deletable from the vault.
  *Assumed, said to the user.*
- **Conflict (both sides changed one of the user's notes since the last pass): keep both.**
  - The host keeps its version at the path.
  - The laptop's is saved beside it as `<name>.laptop-conflict-<YYYYMMDD-HHMMSS>.<ext>`, on both sides, as a
    new note of the user's.
  - The service log says so.
- **Worktrees too:** a note may go in an agent's worktree.

**Risks accepted, said to the user:**
- A note lands in a git working tree as an untracked file. An agent in that checkout may commit it with its own
  work, or clean it away.
- The key can create md/txt files anywhere in `~/repos` outside dot folders (except an existing worktree). That
  includes a new `CLAUDE.md` in a folder that has none, which agents would follow. It can't change or delete a
  file it didn't create.

**Decided here (not the user's call):**
- Built into `repos-pull`, not unison: unison needs the same version and OCaml build on Arch and nixpkgs, and its
  server writes any path it is sent.
- One key: the existing key's forced command gets a third branch.
- Md and txt files only, as the pull's.
- The laptop's own folder (`laptop/`) works the same way, with a local write.

## Design

### Ownership

- **On the laptop,** `~/.local/state/repos-pull/<host>/own`: the NUL-separated paths of the user's notes.
  - Added when a new note lands.
  - Removed when its deletion lands, or the host deleted it.
  - In the vault, owned files are writable and every other file is read-only (444). So Obsidian refuses an edit
    to an agents' doc.
- **On the host,** `~/.local/state/repos-pull/owned` (outside `~/repos`: no agent can edit it), kept by the
  applier under `flock`:
  - a write is allowed when the target is absent (a new note, added to the list) or listed;
  - a delete is allowed when the path is listed;
  - an entry whose file is gone is dropped.

### The pass: three-way, per host

Three trees, in the host's layout:
- **S (stage),** `~/.cache/repos-pull/<host>` (unchanged): the host's snapshot, pulled as today.
- **B (base),** `~/.local/state/repos-pull/<host>/base`: per path, the content both sides last agreed on. It is
  state, not cache, so clearing the cache never turns edits into conflicts.
- **V (vault):** `repos/…` and `worktrees/<rel>/<name>/…`, mapped back to `<rel>/.claude/worktrees/<name>/…` by
  the worktrees listed in B and S.

A listing is the md/txt files and symlinks a tree shows the vault. Dot entries are left out, and each
worktree's own dot entries too. Files are `size mtime`, symlinks `L mtime`. A difference in the listing is
confirmed with `cmp` (or `readlink`). Equal content with a different mtime is not a change, and the mtimes are
aligned to S's.

**A pass:**
1. **Pull** the host → S, as today.
2. **First pass** (no B): B is seeded from the vault's read-only files and its links, so an upgrade from the
   read-only vault pushes nothing.
3. **List** V, B and S. Then classify every path in any of them:
   - **Symlinks** are the host's: V follows S.
   - **Not owned** (a host file): V follows S, whatever V did. A forced edit there is saved first as a conflict
     copy, a new note.
   - **Owned, or new in V** (absent from B and S, so a new note):
     - only the laptop changed it: push it (write, or delete);
     - only the host changed it: V takes S;
     - both changed, to the same content: agreed;
     - both changed, differently: a conflict. V's version is pushed as a conflict copy, then V takes S.
     - in a worktree gone from S: not pushed, so no stray `.claude/worktrees/<name>/` on the host. V's file moves
       to `~/repos-vault/<host>/orphans/<rel>/<name>/…`, logged.
4. **Vault and base update, only where the host changed something.** One `rsync -a --safe-links --files-from
   --from0 --delete-missing-args` per area: `repos/`, and each worktree root with a change. Host files keep
   `--chmod=F-w`, owned ones are made writable again, and emptied folders are removed up to the area.
   - Just before it, each path's V is listed again. One that changed since (the user typing) is left for the
     next pass, so a save is never overwritten by an older version.
   - V is never rewritten wholesale: a file the user is typing in is touched only when the host changed that
     very file.
5. **Push:**
   - each outgoing file is copied, with its mtime, into `~/.cache/repos-pull/<host>.out/`;
   - deletions go in `repos-pull-deletes` there, NUL-separated (no md or txt name, so never a note);
   - then `rsync -rt --files-from` to `host:`;
   - exit 0 means everything landed, and B and `own` take the pushed state. Otherwise neither moves. The next
     pass sees the paths that landed as agreed and pushes the rest again.

   The push's stderr (the applier's refusals, or rrsync's `-ro` refusal on a host not yet switched) is logged
   when it differs from the last one.

**Known race, documented:** between step 1's read and step 5's write (about a second), an agent that edits the
same note of the user's is overwritten. The push can't compare-and-swap. Rare, and the agent's version is still
in its context.

### The loop

- **Watchers:** fd 8 carries both the host's watcher and `repos-pull watch-vault <host>`, an `inotifywait` on
  `$vault/repos` and `$vault/worktrees` (md/txt and folder events). Each runs in its own process group, so a
  reconnect ends both.
- **Timers:** settle, gap and full are unchanged.
- **Wake-ups from its own writes:** a pass's writes to the vault, and its pushes to the host, wake the loop once
  more. That pass finds nothing to do.

### Host side (nixed)

`command.sh`'s push branch, the bwrap and the module stay as built. `apply.sh` gains the manifest:
- a third argument, the manifest's path, which `command.sh` passes: `$HOME/.local/state/repos-pull/owned`;
- it refuses a write over an existing file that isn't listed, and a delete of one that isn't listed.

`apply-test.sh` gains those cases. The investigation's "What the key can still do" is rewritten.

## Build steps

1. **The write path's confinement:** done.
2. **nixed:** add the manifest to `apply.sh`, extend its test, update the investigation; then its check, the PR
   with `/code-review`, and the merge.
3. **dotfiles:** `repos-pull` (above). Then the stub's push branch, which receives into a staging folder and
   copies in only the paths a test allows, as the applier would, and the tests. Then the README section:
   your notes, read-only agents' docs, conflicts, orphans, accepted risks, the upgrade.
4. **`/code-review`** of the dotfiles change, then commit to master and push.
   - The message says: on both hosts, nixed's switch first; on the laptop, `git pull` and
     `systemctl --user restart 'repos-pull@*'`.

## Verification (the acceptance checks)

**The bats suite,** with the stub's push branch. Every existing test passes as it is: host files stay read-only in
the vault.

New tests:
1. A new note in the vault (an existing folder, and a new one) is created on the host and stays writable in the
   vault. The next pass changes nothing on either side.
2. An edit to the note reaches the host. Its deletion deletes it on the host.
3. An edit to a host file (forced writable) is not sent: the host's version is back, read-only, and the edit is a
   new conflict-copy note on the host.
4. A host file deleted in the vault: not deleted on the host, and back in the vault.
5. Both sides changed a note:
   - the host keeps its version;
   - `*.laptop-conflict-*.md` exists on both sides with the laptop's content;
   - the log says so.
6. The same change on both sides: no conflict copy.
7. A note deleted on the host: gone from the vault, and no longer owned.
8. A note in a worktree reaches `<repo>/.claude/worktrees/<name>/` on the host.
9. A note in a worktree that is gone from the host:
   - it moves to `orphans/`;
   - no `.claude/worktrees/<name>` is recreated on the host.
10. A note saved again during a pass (the stub writes the vault file when the push runs) is not overwritten, and
    goes in the next pass.
11. A png in the vault is neither pushed nor deleted. A symlink in the vault is not pushed.
12. A push the host refuses part of (the stub drops one file, as the applier would): that note is retried next
    pass, and the others land. The refusals themselves are `apply-test.sh`'s.
13. A host that refuses writes (not switched: the stub answers as `rrsync -ro` does):
    - the pull still works;
    - the note stays in the vault;
    - one log line;
    - the note is pushed once writes are accepted.
14. A first pass with no base, upgrading from a read-only vault: nothing pushed, B seeded.
15. `laptop`: a note in `laptop/repos/` is written to `$REPOS_PULL_LOCAL`.
16. The loop: a line from the vault watcher (an `inotifywait` stub) triggers a pass that pushes the note.

**The rest:**
- `LC_ALL=C.UTF-8 /tmp/bats/bin/bats tests/` all pass. `shellcheck` is clean on the files `AGENTS.md` lists.
- nixed's check passes, and so does `bash modules/repos-pull/apply-test.sh`.
- **Can't be checked from a guest:** the hosts' sshd → bwrap → rrsync → apply, and Obsidian's own writes. They
  are the user's after the switch:
  - write a note in the vault and see it in `/workspace` within seconds;
  - edit it;
  - try to edit an agents' doc (Obsidian refuses);
  - `journalctl --user -u 'repos-pull@*'`.

## `/goal` condition

The user's notes go from the vault to the hosts per this plan, and the agents' docs stay read-only:
- the nixed PR (the manifest-checking applier, its test, the push branch in bwrap) is merged after `/code-review`;
- dotfiles' `repos-pull`, tests 1–16 and the README are on master after `/code-review`;
- the full bats suite and shellcheck pass;
- this plan file is deleted in the final dotfiles commit;
- the user has been told the switch and restart steps, and what couldn't be verified from the guest.
