#!/usr/bin/env bats
# repos-pull (scripts/dot-local/bin/repos-pull) against a stub ssh (tests/stub/repos-pull-ssh) that runs the rsync
# server in a temporary tree standing in for zorbas's ~/repos. Run from the repo root: bats tests/

setup() {
  ROOT=$(cd "$BATS_TEST_DIRNAME/.." && pwd)
  T=$BATS_TEST_TMPDIR S=$BATS_TEST_TMPDIR/repos V=$BATS_TEST_TMPDIR/home/repos-vault/zorbas
  export HOME=$T/home XDG_CACHE_HOME=$T/home/.cache XDG_STATE_HOME=$T/home/.local/state REPOS_PULL_FIXTURE=$S
  export REPOS_PULL_RSH=$ROOT/tests/stub/repos-pull-ssh REPOS_PULL_LOCAL=$S   # the laptop's own ~/repos: the same tree
  mkdir -p "$HOME"
  for f in a/AGENTS.md a/notes.txt a/UPPER.MD a/main.nix a/img.png a/docs/deep/d.md a/node_modules/p/README.md \
      a/.git/x.md a/.github/PR.md a/.claude/settings.json a/.claude/skills/s/SKILL.md a/venv/lib/x.txt \
      a/py/site-packages/y.txt a/.claude/worktrees/w1/README.md a/.claude/worktrees/w1/node_modules/y.md \
      a/.claude/worktrees/w1/.claude/worktrees/nested/n.md a/.claude/worktrees/w1/docs/plan.md \
      'b c/read me.md' d/only.nix; do
    mkdir -p "$(dirname "$S/$f")"; echo "$f" > "$S/$f"
  done
  echo 'gitdir: x' > "$S/a/.claude/worktrees/w1/.git"
  ln -s AGENTS.md "$S/a/README.md"
  ln -s /etc/hostname "$S/a/outside.md"
}

pull() { run "$ROOT/scripts/dot-local/bin/repos-pull" once zorbas; [ "$status" -eq 0 ]; }
tree() { (cd "$V" && find . -mindepth 1 -not -path './.obsidian*' | LC_ALL=C sort); }

@test "a pass: md and txt only, the worktrees under worktrees/, no dot folders, node_modules or venvs" {
  pull
  [ "$(tree)" = "./repos
./repos/a
./repos/a/AGENTS.md
./repos/a/README.md
./repos/a/UPPER.MD
./repos/a/docs
./repos/a/docs/deep
./repos/a/docs/deep/d.md
./repos/a/notes.txt
./repos/b c
./repos/b c/read me.md
./worktrees
./worktrees/a
./worktrees/a/w1
./worktrees/a/w1/README.md
./worktrees/a/w1/docs
./worktrees/a/w1/docs/plan.md" ]
}

@test "a symlink inside the repos stays a link, one pointing out of them is dropped" {
  pull
  [ "$(readlink "$V/repos/a/README.md")" = AGENTS.md ]
  [ "$(cat "$V/repos/a/README.md")" = a/AGENTS.md ]
  [ ! -e "$V/repos/a/outside.md" ]
}

@test "the next pass follows edits and deletes, drops emptied folders and gone worktrees, keeps .obsidian" {
  pull
  mkdir -p "$V/.obsidian"; echo '{}' > "$V/.obsidian/app.json"
  echo edited >> "$S/a/AGENTS.md"
  rm -rf "$S/a/docs" "$S/b c" "$S/a/.claude/worktrees/w1"
  mkdir -p "$S/a/.claude/worktrees/w2"; echo new > "$S/a/.claude/worktrees/w2/new.md"
  pull
  grep -q edited "$V/repos/a/AGENTS.md"
  [ ! -e "$V/repos/a/docs" ] && [ ! -e "$V/repos/b c" ] && [ ! -e "$V/worktrees/a/w1" ]
  [ "$(cat "$V/worktrees/a/w2/new.md")" = new ]
  [ "$(cat "$V/.obsidian/app.json")" = '{}' ]
  rm -rf "$S/a/.claude/worktrees/w2"
  pull
  [ -z "$(ls -A "$V/worktrees")" ]
}

@test "the remote side only sends: a pull, nothing pushed" {
  pull
  grep -q '^rsync --server --sender ' "$REPOS_PULL_FIXTURE.log"
}

@test "key: makes the key once and prints its public half" {
  mkdir -p "$HOME/.ssh"
  run "$ROOT/scripts/dot-local/bin/repos-pull" key
  [ "$status" -eq 0 ] && [[ $output == ssh-ed25519\ * ]]
  first=$output
  run "$ROOT/scripts/dot-local/bin/repos-pull" key
  [ "$output" = "$first" ]
}

@test "an unknown command, host or none: usage, exit 2, and no pass" {
  for args in sync "once vps" "once zorbas vps" loop "loop vps"; do
    run "$ROOT/scripts/dot-local/bin/repos-pull" $args
    [ "$status" -eq 2 ] && [[ $output == usage:* ]]
  done
  [ ! -e "$V" ] && [ ! -e "$REPOS_PULL_FIXTURE.log" ]
}

@test "once with no host: a folder per host in the one vault, each from its own address" {
  rsh=$REPOS_PULL_RSH; mkdir -p "$T/bin"
  printf '#!/bin/sh\necho "$*" >> "%s/hosts"\nexec "%s" "$@"\n' "$T" "$rsh" > "$T/bin/ssh"; chmod +x "$T/bin/ssh"
  REPOS_PULL_RSH=$T/bin/ssh run "$ROOT/scripts/dot-local/bin/repos-pull" once
  [ "$status" -eq 0 ]
  for h in zorbas nixos laptop; do [ -f "$HOME/repos-vault/$h/repos/a/AGENTS.md" ]; done
  [ -d "$HOME/.cache/repos-pull/zorbas/a" ] && [ -d "$HOME/.cache/repos-pull/nixos/a" ]
  grep -q '100.64.0.7 rsync' "$T/hosts" && grep -q '100.64.0.5 rsync' "$T/hosts"
}

@test "the loop: says once that passes fail, and once that they work again" {
  mkdir -p "$T/bin"; printf '#!/bin/sh\n[ -e "%s/up" ] || exit 255\nexec "%s" "$@"\n' "$T" "$REPOS_PULL_RSH" > "$T/bin/ssh"
  chmod +x "$T/bin/ssh"
  REPOS_PULL_RSH=$T/bin/ssh REPOS_PULL_INTERVAL=0.2 "$ROOT/scripts/dot-local/bin/repos-pull" loop zorbas > "$T/log" 2>&1 &
  pid=$!
  sleep 1.5; touch "$T/up"; sleep 1.5; kill "$pid"
  [ "$(grep -c 'a pass failed' "$T/log")" -eq 1 ]
  [ "$(grep -c 'passes work again' "$T/log")" -eq 1 ]
  [ -f "$V/repos/a/AGENTS.md" ]
}

@test "once: a host that fails doesn't stop the others; the exit says one failed" {
  mkdir -p "$T/bin"
  printf '#!/bin/sh\ncase "$*" in *100.64.0.5*) exit 255 ;; esac\nexec "%s" "$@"\n' "$REPOS_PULL_RSH" > "$T/bin/ssh"
  chmod +x "$T/bin/ssh"
  REPOS_PULL_RSH=$T/bin/ssh run "$ROOT/scripts/dot-local/bin/repos-pull" once nixos zorbas
  [ "$status" -eq 1 ] && [[ $output == *"nixos: the pass failed"* ]]
  [ -f "$V/repos/a/AGENTS.md" ]
}

@test "the vault's files are read-only, its folders writable; a worktree's link out of the vault is dropped" {
  mkdir -p "$S/a/.claude/worktrees/w1/x"
  ln -s ../../../../AGENTS.md "$S/a/.claude/worktrees/w1/x/up.md"   # safe on the host; above its worktree folder in the vault
  pull
  [ ! -w "$V/repos/a/AGENTS.md" ] && [ -w "$V/repos/a" ]
  [ ! -w "$V/worktrees/a/w1/README.md" ]
  [ ! -e "$V/worktrees/a/w1/x/up.md" ] && [ ! -L "$V/worktrees/a/w1/x/up.md" ]
  echo more >> "$S/a/AGENTS.md"
  pull
  grep -q more "$V/repos/a/AGENTS.md"
}

@test "a pass waits for the host's lock" {
  pull
  mkdir -p "$HOME/.cache/repos-pull"
  exec 9>"$HOME/.cache/repos-pull/zorbas.lock"; flock 9
  echo more >> "$S/a/AGENTS.md"
  "$ROOT/scripts/dot-local/bin/repos-pull" once zorbas & pid=$!
  sleep 1
  ! grep -q more "$V/repos/a/AGENTS.md"
  flock -u 9; wait "$pid"
  grep -q more "$V/repos/a/AGENTS.md"
}

@test "key: makes ~/.ssh if missing" {
  run "$ROOT/scripts/dot-local/bin/repos-pull" key
  [ "$status" -eq 0 ] && [[ $output == ssh-ed25519\ * ]]
  [ "$(stat -c %a "$HOME/.ssh")" = 700 ]
}

# The loop in the background, its log in $T/log; stopped by teardown.
# In a process group of its own, so teardown ends its rsyncs and ssh too.
loop() { setsid "$ROOT/scripts/dot-local/bin/repos-pull" loop zorbas > "$T/log" 2>&1 & echo $! > "$T/pid"; }
teardown() { [ ! -f "$T/pid" ] || kill -- "-$(cat "$T/pid")" 2>/dev/null || true; }
# Waits up to $2 s for the vault's repos/a/AGENTS.md to hold $1.
pulled() { for _ in $(seq "$(awk "BEGIN { print int(${2:-3} * 10) }")"); do grep -q "$1" "$V/repos/a/AGENTS.md" 2>/dev/null && return; sleep 0.1; done; return 1; }

@test "the loop pulls on the watcher's line, not before" {
  REPOS_PULL_SETTLE=0.2 REPOS_PULL_GAP=0 loop
  pulled a/AGENTS.md
  sleep 0.5; echo first >> "$S/a/AGENTS.md"
  ! pulled first 1.5                  # no line, no pass (the full one is 5 min away)
  echo "CLOSE_WRITE,CLOSE $S/a/AGENTS.md" >> "$S.events"
  pulled first 2
}

@test "a burst of lines: one pass once it settles" {
  REPOS_PULL_SETTLE=0.3 REPOS_PULL_GAP=0 loop
  pulled a/AGENTS.md
  sleep 0.5; echo burst >> "$S/a/AGENTS.md"
  n=$(grep -c '^rsync' "$S.log")
  for i in 1 2 3 4 5; do echo "CLOSE_WRITE,CLOSE x$i.md" >> "$S.events"; sleep 0.05; done
  pulled burst 3
  sleep 1
  [ "$(grep -c '^rsync' "$S.log")" -eq $((n + 1)) ]
}

@test "a heartbeat pulls only once the full interval is up" {
  REPOS_PULL_FULL=2 loop
  pulled a/AGENTS.md
  echo dot >> "$S/a/AGENTS.md"
  echo . >> "$S.events"
  ! pulled dot 1                      # 2 s not up yet
  sleep 1; echo . >> "$S.events"
  pulled dot 2
}

@test "passes keep their gap under a stream of changes" {
  REPOS_PULL_SETTLE=0.1 REPOS_PULL_GAP=2 loop
  pulled a/AGENTS.md
  n=$(grep -c '^rsync' "$S.log")
  for _ in $(seq 30); do echo "CLOSE_WRITE,CLOSE x.md" >> "$S.events"; sleep 0.1; done   # 3 s of changes
  sleep 2.5
  m=$(grep -c '^rsync' "$S.log")
  [ $((m - n)) -ge 1 ] && [ $((m - n)) -le 2 ]
}

@test "a pull waits for the host's watches: none before \"Watches established.\"" {
  REPOS_PULL_FIXTURE=$S
  mkdir -p "$T/bin"
  printf '#!/bin/sh\ncase "$*" in *repos-pull-watch*) sleep 1.5 ;; esac\nexec "%s" "$@"\n' "$REPOS_PULL_RSH" > "$T/bin/ssh"
  chmod +x "$T/bin/ssh"
  REPOS_PULL_RSH=$T/bin/ssh loop
  ! pulled a/AGENTS.md 1
  pulled a/AGENTS.md 3
}

@test "no line for the idle time: reconnects" {
  REPOS_PULL_IDLE=1 REPOS_PULL_INTERVAL=0.2 loop
  for _ in $(seq 40); do [ "$(grep -c '^repos-pull-watch' "$S.log" 2>/dev/null)" -ge 2 ] && break; sleep 0.1; done
  [ "$(grep -c '^repos-pull-watch' "$S.log")" -ge 2 ]
}

@test "a host without the watcher: a pass every interval, said once, the watcher tried again after the full interval" {
  touch "$S.nowatch"
  REPOS_PULL_INTERVAL=0.3 REPOS_PULL_FULL=2 loop
  pulled a/AGENTS.md
  echo polled >> "$S/a/AGENTS.md"
  pulled polled 2
  [ "$(grep -c 'no watcher on the host' "$T/log")" -eq 1 ] && ! grep -q rrsync "$T/log"
  [ "$(grep -c '^repos-pull-watch' "$S.log")" -eq 1 ]
  rm "$S.nowatch"; sleep 2.5
  [ "$(grep -c '^repos-pull-watch' "$S.log")" -eq 2 ]
  grep -q "the host's watcher works again" "$T/log"
}

@test "laptop: its own ~/repos, read directly (no ssh), the same filter and layout" {
  run "$ROOT/scripts/dot-local/bin/repos-pull" once laptop
  [ "$status" -eq 0 ]
  L=$HOME/repos-vault/laptop
  [ -f "$L/repos/a/AGENTS.md" ] && [ -f "$L/worktrees/a/w1/README.md" ] && [ ! -e "$L/repos/a/main.nix" ]
  [ ! -e "$L/repos/a/node_modules" ] && [ ! -e "$L/repos/a/.claude" ]
  [ ! -e "$REPOS_PULL_FIXTURE.log" ]
}

@test "laptop's loop: follows its own watcher (needs inotifywait)" {
  command -v inotifywait >/dev/null || skip "no inotifywait (pacman -S inotify-tools)"
  setsid "$ROOT/scripts/dot-local/bin/repos-pull" loop laptop > "$T/log" 2>&1 & echo $! > "$T/pid"
  L=$HOME/repos-vault/laptop
  for _ in $(seq 50); do [ -f "$L/repos/a/AGENTS.md" ] && break; sleep 0.1; done
  sleep 3.5; echo live >> "$S/a/AGENTS.md"
  for _ in $(seq 30); do grep -q live "$L/repos/a/AGENTS.md" && break; sleep 0.1; done
  grep -q live "$L/repos/a/AGENTS.md"
  ! grep -q 'no watcher' "$T/log"
}

@test "a repo in a folder of repos: its worktrees under worktrees/<folder>/<repo>/, gone with them" {
  mkdir -p "$S/g/r/.claude/worktrees/w9/docs" "$S/g/r/docs"
  echo n > "$S/g/r/.claude/worktrees/w9/docs/n.md"; echo m > "$S/g/r/docs/m.md"
  pull
  [ "$(cat "$V/worktrees/g/r/w9/docs/n.md")" = n ] && [ -f "$V/repos/g/r/docs/m.md" ]
  [ ! -e "$V/repos/g/r/.claude" ] && [ -f "$V/worktrees/a/w1/README.md" ]
  rm -rf "$S/g/r/.claude/worktrees/w9"
  pull
  [ ! -e "$V/worktrees/g" ] && [ -f "$V/worktrees/a/w1/README.md" ]
}

# The user's notes: written in the vault, sent to the host. The host's files stay read-only.
once() { run "$ROOT/scripts/dot-local/bin/repos-pull" once zorbas; }
# pushes: how many pushes the host got so far (a pull is rsync --server --sender).
pushes() { grep '^rsync --server ' "$S.log" | grep -vc -- '--sender' || true; }
# fingerprint: the vault's and the host's files, contents and mtimes.
fingerprint() { (cd "$T" && find repos home/repos-vault -type f -printf '%p %s %T@ %m\n' | LC_ALL=C sort | md5sum); }
note() { mkdir -p "$(dirname "$V/repos/$1")"; printf '%s\n' "$2" > "$V/repos/$1"; }
owns() { tr '\0' '\n' < "$XDG_STATE_HOME/repos-pull/zorbas/own" | grep -qxF "$1"; }

@test "a note made in the vault goes to the host and stays writable; the next pass changes nothing" {
  pull
  note a/docs/deep/mine.md mine; note a/new/n.md n
  pull
  [ "$(cat "$S/a/docs/deep/mine.md")" = mine ] && [ "$(cat "$S/a/new/n.md")" = n ]
  [ -w "$V/repos/a/docs/deep/mine.md" ] && [ ! -w "$V/repos/a/AGENTS.md" ]
  owns a/new/n.md
  before=$(fingerprint) n=$(pushes)
  pull
  [ "$(fingerprint)" = "$before" ] && [ "$(pushes)" = "$n" ]
}

@test "a note's edit reaches the host, and its deletion deletes it there" {
  pull; note a/plan.md v1; pull
  note a/plan.md v2; pull
  [ "$(cat "$S/a/plan.md")" = v2 ]
  rm "$V/repos/a/plan.md"; pull
  [ ! -e "$S/a/plan.md" ] && ! owns a/plan.md
}

@test "quick saves of the same size (the same second, most likely) each reach the host, none undone" {
  pull
  for v in v1 v2 v3 v4; do
    note a/plan.md "$v"; pull
    [ "$(cat "$S/a/plan.md")" = "$v" ] && [ "$(cat "$V/repos/a/plan.md")" = "$v" ]
  done
  pull
  [ "$(cat "$V/repos/a/plan.md")" = v4 ] && [ -z "$(find "$S" "$V" -name '*laptop-conflict*')" ]
}

@test "a host file edited in the vault: not sent, undone, the edit kept as a new note" {
  pull
  chmod u+w "$V/repos/a/AGENTS.md"; echo forced >> "$V/repos/a/AGENTS.md"
  once
  [ "$status" -eq 0 ] && [[ $output == *"a/AGENTS.md: a file of the host's, read-only here, was changed here"* ]]
  [ "$(cat "$S/a/AGENTS.md")" = a/AGENTS.md ] && [ "$(cat "$V/repos/a/AGENTS.md")" = a/AGENTS.md ]
  [ ! -w "$V/repos/a/AGENTS.md" ]
  c=("$S"/a/AGENTS.laptop-conflict-*.md)
  [ "${#c[@]}" -eq 1 ] && grep -q forced "${c[0]}"
  grep -q forced "$V/repos/a/${c[0]##*/}" && [ -w "$V/repos/a/${c[0]##*/}" ]
}

@test "a host file deleted in the vault: kept on the host, and back in the vault" {
  pull
  rm -f "$V/repos/a/notes.txt"
  once
  [ "$status" -eq 0 ] && [[ $output == *"a/notes.txt: a file of the host's, read-only here, was deleted here"* ]]
  [ -f "$S/a/notes.txt" ] && [ "$(cat "$V/repos/a/notes.txt")" = a/notes.txt ] && [ ! -w "$V/repos/a/notes.txt" ]
}

@test "both sides changed a note: the host's stays, the laptop's goes beside it on both sides" {
  pull; note a/plan.md v1; pull
  echo agent > "$S/a/plan.md"; note a/plan.md laptop
  once
  [ "$status" -eq 0 ] && [[ $output == *"a/plan.md: changed here and on the host; yours is plan.laptop-conflict-"* ]]
  [ "$(cat "$S/a/plan.md")" = agent ] && [ "$(cat "$V/repos/a/plan.md")" = agent ] && [ -w "$V/repos/a/plan.md" ]
  c=("$S"/a/plan.laptop-conflict-*.md)
  [ "${#c[@]}" -eq 1 ] && [ "$(cat "${c[0]}")" = laptop ] && [ "$(cat "$V/repos/a/${c[0]##*/}")" = laptop ]
  owns a/plan.md
}

@test "the same change on both sides: no conflict copy" {
  pull; note a/plan.md v1; pull
  echo same > "$S/a/plan.md"; note a/plan.md same
  pull
  [ "$(cat "$S/a/plan.md")" = same ] && [ "$(cat "$V/repos/a/plan.md")" = same ]
  [ -z "$(find "$S" "$V" -name '*laptop-conflict*')" ]
}

@test "a note an agent deleted on the host: kept in orphans/, not sent back, the user's no more" {
  pull; note a/sub/plan.md v1; pull
  rm "$S/a/sub/plan.md"
  once
  [ "$status" -eq 0 ] && [[ $output == *"a/sub/plan.md: deleted on the host; your note is in orphans/a/sub/plan.md"* ]]
  [ "$(cat "$V/orphans/a/sub/plan.md")" = v1 ] && [ ! -e "$V/repos/a/sub" ] && ! owns a/sub/plan.md
  pull
  [ ! -e "$S/a/sub/plan.md" ] && [ ! -e "$S/orphans" ]
}

@test "a sent note in a worktree the host removed: kept in orphans/, not lost" {
  pull; echo wn > "$V/worktrees/a/w1/mine.md"; pull
  [ -f "$S/a/.claude/worktrees/w1/mine.md" ]
  rm -rf "$S/a/.claude/worktrees/w1"
  pull
  [ "$(cat "$V/orphans/a/w1/mine.md")" = wn ] && [ ! -e "$V/worktrees/a/w1" ]
}

@test "a note in a worktree that has no md file left: sent there, not orphaned" {
  pull
  rm "$S/a/.claude/worktrees/w1/README.md" "$S/a/.claude/worktrees/w1/docs/plan.md"
  pull
  mkdir -p "$V/worktrees/a/w1"; echo todo > "$V/worktrees/a/w1/todo.md"   # its folder emptied, made again
  pull
  [ "$(cat "$S/a/.claude/worktrees/w1/todo.md")" = todo ] && [ ! -e "$V/orphans" ]
}

@test "a conflict while the user keeps typing: one conflict copy, not one per pass" {
  pull; note a/plan.md v1; pull
  echo agent > "$S/a/plan.md"; note a/plan.md laptop
  note a/other.md other
  REPOS_PULL_ON_PUSH="echo typed2 > '$V/repos/a/plan.md'" once
  [ "$status" -eq 0 ]
  REPOS_PULL_ON_PUSH="echo typed3 > '$V/repos/a/plan.md'" once
  pull
  c=("$S"/a/plan.laptop-conflict-*.md)
  [ "${#c[@]}" -eq 1 ] && [ "$(cat "${c[0]}")" = laptop ]
  [ "$(cat "$S/a/plan.md")" = typed3 ] && [ "$(cat "$V/repos/a/plan.md")" = typed3 ]
}

@test "the state lost, the notes are still the user's: writable, and sent when edited" {
  pull; note a/plan.md v1; pull
  rm -rf "$XDG_STATE_HOME/repos-pull"
  pull
  [ -w "$V/repos/a/plan.md" ] && [ ! -w "$V/repos/a/AGENTS.md" ] && owns a/plan.md
  note a/plan.md v2; pull
  [ "$(cat "$S/a/plan.md")" = v2 ]
}

@test "an agent's change to a note between the laptop's pull and its push is refused, then a conflict" {
  pull; note a/plan.md v1; pull
  note a/plan.md laptop
  REPOS_PULL_ON_PUSH="echo agent > '$S/a/plan.md'" once
  [ "$status" -eq 1 ] && [[ $output == *"a/plan.md: refused"* ]]
  [ "$(cat "$S/a/plan.md")" = agent ]
  pull
  [ "$(cat "$S/a/plan.md")" = agent ] && [ "$(cat "$V/repos/a/plan.md")" = agent ]
  c=("$S"/a/plan.laptop-conflict-*.md)
  [ "${#c[@]}" -eq 1 ] && [ "$(cat "${c[0]}")" = laptop ]
}

@test "a note in a worktree reaches its .claude/worktrees/<name>/" {
  pull
  echo wn > "$V/worktrees/a/w1/docs/wn.md"
  pull
  [ "$(cat "$S/a/.claude/worktrees/w1/docs/wn.md")" = wn ] && [ -w "$V/worktrees/a/w1/docs/wn.md" ]
  [ ! -w "$V/worktrees/a/w1/docs/plan.md" ]
}

@test "a note in a worktree the host removed: kept in orphans/, the worktree not made again" {
  pull
  echo wn > "$V/worktrees/a/w1/mine.md"
  rm -rf "$S/a/.claude/worktrees/w1"
  once
  [ "$status" -eq 0 ] && [[ $output == *"its worktree is gone from the host; your note is in orphans/a/w1/mine.md"* ]]
  [ "$(cat "$V/orphans/a/w1/mine.md")" = wn ]
  [ ! -e "$S/a/.claude/worktrees/w1" ] && [ ! -e "$V/worktrees/a/w1" ]
}

@test "a note saved during a pass is not overwritten by the host's version, and is a conflict next pass" {
  pull; note a/plan.md v1; pull
  echo agent > "$S/a/plan.md"
  note a/other.md other   # something to push: the push is where the test types
  REPOS_PULL_ON_PUSH="echo typed > '$V/repos/a/plan.md'" once
  [ "$status" -eq 0 ] && [ "$(cat "$V/repos/a/plan.md")" = typed ]
  pull
  [ "$(cat "$S/a/plan.md")" = agent ] && [ "$(cat "$V/repos/a/plan.md")" = agent ]
  c=("$S"/a/plan.laptop-conflict-*.md)
  [ "${#c[@]}" -eq 1 ] && [ "$(cat "${c[0]}")" = typed ]
}

@test "a png and a symlink made in the vault are not sent, and both stay" {
  pull
  echo img > "$V/repos/a/pic.png"; ln -s AGENTS.md "$V/repos/a/link.md"
  pull; pull
  [ ! -e "$S/a/pic.png" ] && [ ! -e "$S/a/link.md" ] && [ ! -L "$S/a/link.md" ] && [ -f "$V/repos/a/pic.png" ]
  [ "$(readlink "$V/repos/a/link.md")" = AGENTS.md ]
}

@test "a push the host refuses part of: the rest lands, the refused note goes next time" {
  pull
  echo a/r1.md > "$S.refuse"; note a/r1.md r1; note a/r2.md r2
  once
  [ "$status" -eq 1 ] && [[ $output == *"push: repos-pull apply: a/r1.md: refused"* ]]
  [ "$(cat "$S/a/r2.md")" = r2 ] && [ ! -e "$S/a/r1.md" ] && [ -f "$V/repos/a/r1.md" ]
  rm "$S.refuse"
  pull
  [ "$(cat "$S/a/r1.md")" = r1 ]
  [ -z "$(find "$S" "$V" -name '*laptop-conflict*')" ]
}

@test "a host not switched yet refuses writes: the pull goes on, the note waits, said once" {
  pull
  touch "$S.nowrite"; note a/n.md n
  once
  [ "$status" -eq 1 ] && [ "$(grep -c 'sending to read-only server' <<< "$output")" -eq 1 ]
  echo more >> "$S/a/AGENTS.md"
  once
  [ "$status" -eq 1 ] && ! grep -q 'sending to read-only server' <<< "$output"
  grep -q more "$V/repos/a/AGENTS.md" && [ -f "$V/repos/a/n.md" ] && [ ! -e "$S/a/n.md" ]
  rm "$S.nowrite"
  pull
  [ "$(cat "$S/a/n.md")" = n ]
}

@test "the first pass after the read-only repos-pull: nothing sent, the base made from the vault" {
  pull
  rm -rf "$XDG_STATE_HOME/repos-pull"
  find "$V" -type f -exec chmod a-w {} +
  echo more >> "$S/a/AGENTS.md"
  n=$(pushes)
  pull
  [ "$(pushes)" = "$n" ] && grep -q more "$V/repos/a/AGENTS.md"
  [ -f "$XDG_STATE_HOME/repos-pull/zorbas/base/a/notes.txt" ]
  [ -f "$XDG_STATE_HOME/repos-pull/zorbas/base/a/.claude/worktrees/w1/docs/plan.md" ]
}

@test "laptop: a note in its folder is written to its own ~/repos" {
  run "$ROOT/scripts/dot-local/bin/repos-pull" once laptop
  [ "$status" -eq 0 ]
  L=$HOME/repos-vault/laptop
  echo ln > "$L/repos/a/ln.md"
  run "$ROOT/scripts/dot-local/bin/repos-pull" once laptop
  [ "$status" -eq 0 ] && [ "$(cat "$S/a/ln.md")" = ln ] && [ ! -e "$REPOS_PULL_FIXTURE.log" ]
}

@test "the loop: a line from the vault's watcher makes a pass that sends the note" {
  mkdir -p "$T/bin"; ln -s "$ROOT/tests/stub/inotifywait" "$T/bin/inotifywait"
  PATH=$T/bin:$PATH REPOS_PULL_SETTLE=0.2 REPOS_PULL_GAP=0 loop
  pulled a/AGENTS.md
  sleep 0.5; note a/live.md live
  sleep 1; [ ! -e "$S/a/live.md" ]          # no line, no pass (the full one is 5 min away)
  echo "CLOSE_WRITE,CLOSE $V/repos/a/live.md" >> "$S.vault-events"
  for _ in $(seq 30); do [ -f "$S/a/live.md" ] && break; sleep 0.1; done
  [ "$(cat "$S/a/live.md")" = live ]
}

@test "a push failing on one note: the others that landed are agreed, the user's next edit is no conflict" {
  pull; note a/plan.md v1; pull
  echo a/r1.md > "$S.refuse"; note a/plan.md v2; note a/r1.md r1
  once
  [ "$status" -eq 1 ] && [ "$(cat "$S/a/plan.md")" = v2 ]
  note a/plan.md v3
  rm "$S.refuse"
  pull
  [ "$(cat "$S/a/plan.md")" = v3 ] && [ "$(cat "$S/a/r1.md")" = r1 ]
  [ -z "$(find "$S" "$V" -name '*laptop-conflict*')" ]
}

@test "laptop: an edit made in its own ~/repos since the last pass is not overwritten, a conflict instead" {
  run "$ROOT/scripts/dot-local/bin/repos-pull" once laptop
  L=$HOME/repos-vault/laptop
  echo v1 > "$L/repos/a/mine.md"
  run "$ROOT/scripts/dot-local/bin/repos-pull" once laptop
  [ "$(cat "$S/a/mine.md")" = v1 ]
  echo byhand > "$S/a/mine.md"; echo vault > "$L/repos/a/mine.md"
  run "$ROOT/scripts/dot-local/bin/repos-pull" once laptop
  [ "$(cat "$S/a/mine.md")" = byhand ] && [ "$(cat "$L/repos/a/mine.md")" = byhand ]
  c=("$S"/a/mine.laptop-conflict-*.md)
  [ "${#c[@]}" -eq 1 ] && [ "$(cat "${c[0]}")" = vault ]
}

@test "a note in a clone-style worktree (a .git folder) without md files: sent, not orphaned; .git not pulled" {
  mkdir -p "$S/a/.claude/worktrees/w3/.git/objects/ab"
  echo 'ref: refs/heads/x' > "$S/a/.claude/worktrees/w3/.git/HEAD"; echo o > "$S/a/.claude/worktrees/w3/.git/objects/ab/o.md"
  pull
  [ -f "$HOME/.cache/repos-pull/zorbas/a/.claude/worktrees/w3/.git/HEAD" ]
  [ ! -e "$HOME/.cache/repos-pull/zorbas/a/.claude/worktrees/w3/.git/objects" ]
  mkdir -p "$V/worktrees/a/w3"; echo n > "$V/worktrees/a/w3/n.md"
  pull
  [ "$(cat "$S/a/.claude/worktrees/w3/n.md")" = n ] && [ ! -e "$V/orphans" ]
}

@test "the user's edited note replaced by a symlink on the host: the edit kept as a conflict copy" {
  pull; note a/plan.md v1; pull
  note a/plan.md edited
  rm "$S/a/plan.md"; ln -s AGENTS.md "$S/a/plan.md"
  once
  [ "$status" -eq 0 ] && [[ $output == *"a/plan.md: changed here, a symlink on the host"* ]]
  [ -L "$V/repos/a/plan.md" ]
  c=("$S"/a/plan.laptop-conflict-*.md)
  [ "${#c[@]}" -eq 1 ] && [ "$(cat "${c[0]}")" = edited ]
}

@test "a note in a worktree removed before its push landed (in neither the stage nor the base): orphaned" {
  mkdir -p "$S/a/.claude/worktrees/w5"; echo 'gitdir: x' > "$S/a/.claude/worktrees/w5/.git"   # no md file in it
  pull
  touch "$S.nowrite"; mkdir -p "$V/worktrees/a/w5"; echo wn > "$V/worktrees/a/w5/new.md"
  once; [ "$status" -eq 1 ]
  rm "$S.nowrite"; rm -rf "$S/a/.claude/worktrees/w5"
  once
  [ "$status" -eq 0 ] && [ "$(cat "$V/orphans/a/w5/new.md")" = wn ] && ! owns a/.claude/worktrees/w5/new.md
}

@test "a host renamed: its vault, state and cache folders moved, its notes stay the user's and nothing is sent again" {
  export REPOS_PULL_VAULT=$HOME/repos-vault
  "$ROOT/scripts/dot-local/bin/repos-pull" once nixos; V=$REPOS_PULL_VAULT/nixos   # its old name, here
  note a/plan.md mine; "$ROOT/scripts/dot-local/bin/repos-pull" once nixos
  [ "$(cat "$S/a/plan.md")" = mine ]
  note a/late.md unsent                               # written while the service was stopped for the move
  for d in "$REPOS_PULL_VAULT" "$XDG_STATE_HOME/repos-pull" "$XDG_CACHE_HOME/repos-pull"; do mv "$d/nixos" "$d/zorbas"; done
  V=$REPOS_PULL_VAULT/zorbas n=$(pushes)
  pull
  [ "$(cat "$S/a/late.md")" = unsent ] && [ "$(pushes)" = $((n + 1)) ] && owns a/plan.md && owns a/late.md
  before=$(fingerprint); pull
  [ "$(fingerprint)" = "$before" ] && [ "$(pushes)" = $((n + 1)) ]
  [ -z "$(find "$S" "$V" -name '*laptop-conflict*')" ] && [ ! -e "$V/orphans" ]
  note a/plan.md edited; pull; [ "$(cat "$S/a/plan.md")" = edited ]
}
