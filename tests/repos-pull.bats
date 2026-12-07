#!/usr/bin/env bats
# repos-pull (scripts/dot-local/bin/repos-pull) against a stub ssh (tests/stub/repos-pull-ssh) that runs the rsync
# server in a temporary tree standing in for thinkcentre's ~/repos. Run from the repo root: bats tests/

setup() {
  ROOT=$(cd "$BATS_TEST_DIRNAME/.." && pwd)
  T=$BATS_TEST_TMPDIR S=$BATS_TEST_TMPDIR/repos V=$BATS_TEST_TMPDIR/home/repos-vault/thinkcentre
  export HOME=$T/home XDG_CACHE_HOME=$T/home/.cache REPOS_PULL_FIXTURE=$S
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

pull() { run "$ROOT/scripts/dot-local/bin/repos-pull" once thinkcentre; [ "$status" -eq 0 ]; }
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
  for args in sync "once vps" "once thinkcentre vps" loop "loop vps"; do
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
  for h in thinkcentre nixos laptop; do [ -f "$HOME/repos-vault/$h/repos/a/AGENTS.md" ]; done
  [ -d "$HOME/.cache/repos-pull/thinkcentre/a" ] && [ -d "$HOME/.cache/repos-pull/nixos/a" ]
  grep -q '100.64.0.7 rsync' "$T/hosts" && grep -q '100.64.0.5 rsync' "$T/hosts"
}

@test "the loop: says once that passes fail, and once that they work again" {
  mkdir -p "$T/bin"; printf '#!/bin/sh\n[ -e "%s/up" ] || exit 255\nexec "%s" "$@"\n' "$T" "$REPOS_PULL_RSH" > "$T/bin/ssh"
  chmod +x "$T/bin/ssh"
  REPOS_PULL_RSH=$T/bin/ssh REPOS_PULL_INTERVAL=0.2 "$ROOT/scripts/dot-local/bin/repos-pull" loop thinkcentre > "$T/log" 2>&1 &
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
  REPOS_PULL_RSH=$T/bin/ssh run "$ROOT/scripts/dot-local/bin/repos-pull" once nixos thinkcentre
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
  exec 9>"$HOME/.cache/repos-pull/thinkcentre.lock"; flock 9
  echo more >> "$S/a/AGENTS.md"
  "$ROOT/scripts/dot-local/bin/repos-pull" once thinkcentre & pid=$!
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
loop() { setsid "$ROOT/scripts/dot-local/bin/repos-pull" loop thinkcentre > "$T/log" 2>&1 & echo $! > "$T/pid"; }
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
