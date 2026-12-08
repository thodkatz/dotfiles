# bash's `kill -- -<pid>` misses a child's group made by `setsid`

**Symptom:** `repos-pull loop`'s vault watcher (`watch-vault`, started with `setsid … &`) outlived the loop. bats
hung after the loop test until it was killed by hand. The loop's TERM trap had run
`kill -- "-$vw" "-$hw" 2>/dev/null`.

**Cause:** inside a process substitution's function, the trap's bash `kill` builtin answered `kill: (-<pid>) - No
such process` for the group of the first `setsid` child, while `ps -g <pid>` listed it. The other child's group
was killed. Swapping the argument order changed nothing. A plain script (no process substitution) killed both.
Most likely bash looks the pid up in its own job table, where the child still belongs to the shell's group, before
signalling. Not read in bash's source. Seen with bash 5.3 in a nixed guest, 2026-12-08, with:

```bash
ws() {
  local hw vw
  trap 'kill -- "-$vw" "-$hw"; exit' TERM      # "-$vw": No such process; the external kill works
  setsid sleep 101 & vw=$!
  setsid sleep 102 & hw=$!
  wait "$hw"
}
if [ "${1:-}" = inner ]; then exec 8< <(ws); cat <&8; exit; fi
setsid bash "$0" inner & pid=$!
sleep 1; kill -- "-$pid"; sleep 1; ps -o pid,pgid,args -C sleep   # sleep 101 is still there
```

**Fix:** the external kill, `env kill -TERM -- "-$pid"`, killed both groups in every run (3 of 3).
`repos-pull`'s `watch_stream` uses it. A group made by `setsid` is better killed with the external `kill`, or by
the child itself (`trap 'kill 0' EXIT`, as `watch-vault` and `watch-local` do).
