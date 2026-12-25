#!/usr/bin/env bats
# fleet against a private tmux server and stub ssh/ip (tests/stub), answering from a copy of tests/fixtures.
# Run from the repo root: bats tests/

setup() {
  ROOT=$(cd "$BATS_TEST_DIRNAME/.." && pwd)
  FLEET=$ROOT/tmux/dot-local/bin/fleet
  export FLEET_FIXTURES=$BATS_TEST_TMPDIR/fx
  cp -r "$ROOT/tests/fixtures" "$FLEET_FIXTURES"
  export PATH="$ROOT/tests/stub:$PATH"
  export FLEET_HOSTS_FILE=$FLEET_FIXTURES/hosts
  export FLEET_STATE=$BATS_TEST_TMPDIR/state
  export FLEET_TMUX_SOCKET=fleet-test-$$-$BATS_TEST_NUMBER
  OUTER=fleet-outer-$$-$BATS_TEST_NUMBER   # a terminal's client on fleet's server, for the dashboard's jumps
  export FLEET_TMUX_CONF=/dev/null
  export FLEET_REFRESH=600   # the dashboard asks again at Enter, as the tests say
  export FLEET_HOSTNAME=laptop   # the client tag in the guests' tmux: laptop-fleet (--local's tests: nixos)
  export HOME=$BATS_TEST_TMPDIR/home   # no real ~/.agentvm key leaks in
  # fleet's temporary files in the test's folder, which bats removes: teardown's kill-server ends fzf, which SIGKILLs
  # the dashboard's fleet commands, whose folders the next fleet would sweep, the last one's never
  export TMPDIR=$BATS_TEST_TMPDIR/tmp
  mkdir -p "$HOME" "$TMPDIR"
  unset AGENTVM_KEY
  unset TMUX TMUX_PANE
}

teardown() {
  tmux -L "$OUTER" kill-server 2>/dev/null || true
  tmux -L "$FLEET_TMUX_SOCKET" kill-server 2>/dev/null || true
  # the attach script test's own default server, under its TMUX_TMPDIR
  [ -z "${GUEST_TMUX:-}" ] || TMUX_TMPDIR=$GUEST_TMUX tmux kill-server 2>/dev/null || true
}

t() { tmux -L "$FLEET_TMUX_SOCKET" "$@"; }

# fleet's windows, every session's: session|window|@fleet-target, in session order
fwins() { t list-windows -a -F '#S|#W|#{@fleet-target}' | grep -E '^fleet(-[a-z0-9]+)?(/|\|)'; }

# A client on fleet's dashboard, as a person's terminal: a pane of another server attaching it
client() {
  tmux -L "$OUTER" -f /dev/null new-session -d -x 200 -y 50 "TMUX= tmux -L $FLEET_TMUX_SOCKET attach -t =${1:-fleet}:dashboard"
  for _ in $(seq 50); do [ -n "$(t list-clients -F x)" ] && break; sleep 0.1; done
}

# Where fleet's client is: session:window
where() { t list-clients -F '#{session_name}:#{window_name}'; }

# Poll up to 5 s until the dashboard (window $2 of session $1, fleet's) shows $1
wait_dash() {
  local i
  for i in $(seq 50); do
    t capture-pane -p -t "=${2:-fleet}:dashboard" 2>/dev/null | grep -qF -- "$1" && return 0
    sleep 0.1
  done
  t capture-pane -p -t "=${2:-fleet}:dashboard" >&2
  return 1
}

# The dashboard's query set to $1 (session $2, fleet's), until its prompt shows it: fzf drops a key typed in the
# instant it reloads the list (--id-nth's block, Clarification 32), so the keys are sent again when they didn't land
query() {
  local i
  for i in 1 2 3; do
    t send-keys -t "=${2:-fleet}:dashboard" C-u
    [ -z "$1" ] || t send-keys -t "=${2:-fleet}:dashboard" -l "$1"
    for _ in $(seq 20); do
      t capture-pane -p -t "=${2:-fleet}:dashboard" | grep -qx "agent> $1" && { sleep 0.2; return 0; }
      sleep 0.1
    done
  done
  return 1
}

# Enter on the dashboard (session $2, fleet's) until $1 (a command) holds, sent again as query's keys are
enter_until() {
  local i
  for i in 1 2 3; do
    t send-keys -t "=${2:-fleet}:dashboard" Enter
    for _ in $(seq 20); do eval "$1" && return 0; sleep 0.1; done
  done
  return 1
}

# Poll up to 5 s until the stub ssh has logged a line matching $1.
wait_log() {
  local i
  for i in $(seq 50); do
    grep -q -- "$1" "$FLEET_FIXTURES/ssh.log" 2>/dev/null && return 0
    sleep 0.1
  done
  return 1
}

@test "ls: one line per guest with its host, an unreachable host one '- -' line, not a failure (D4, D9)" {
  run "$FLEET" ls
  [ "$status" -eq 0 ]
  [ "$output" = $'nixos agentvm-repos 192.168.122.51\nthinkcentre agentvm-thinkrepos 192.168.123.51\nbox3 - -' ]
}

@test "temporary files: none left after a run, and a killed fleet's folder removed by the next, a live one's kept" {
  run "$FLEET" ls
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$TMPDIR")" ]
  sleep 600 & live=$!
  ( exit 0 ) & dead=$!; wait "$dead"
  mkdir "$TMPDIR/fleet.$dead.aaaaaa" "$TMPDIR/fleet.$live.bbbbbb" "$TMPDIR/fleet.x.cccccc"
  run "$FLEET" ls
  kill "$live"
  [ "$status" -eq 0 ]
  [ "$(ls -A "$TMPDIR" | sort | tr '\n' ' ')" = "fleet.$live.bbbbbb fleet.x.cccccc " ]
}

@test "temporary files: a fleet still running keeps its folder while another fleet starts and ends" {
  touch "$FLEET_FIXTURES/slow-nixos"
  "$FLEET" ls > "$BATS_TEST_TMPDIR/first" 2>&1 & first=$!
  sleep 0.5
  run "$FLEET" ls
  wait "$first"
  [ "$status" -eq 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/first")" = $'nixos agentvm-repos 192.168.122.51\nthinkcentre agentvm-thinkrepos 192.168.123.51\nbox3 - -' ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "ls --local: only this host's projects.json (D4)" {
  AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos run "$FLEET" --local ls
  [ "$status" -eq 0 ]
  [ "$output" = "nixos agentvm-repos 192.168.122.51" ]
  ! grep -q 'cat /etc/agentvm' "$FLEET_FIXTURES/ssh.log"
}

# --- the session (layout F) --------------------------------------------------

@test "up: a dashboard and a window per host; no session per project (Clarification 33)" {
  run "$FLEET" up
  [ "$status" -eq 0 ]
  run fwins
  [ "$output" = "$(printf '%s\n' 'fleet|dashboard|' 'fleet|nixos|nixos' 'fleet|thinkcentre|thinkcentre' 'fleet|box3|box3')" ]
  [ "$(t list-sessions -F '#S')" = fleet ]
  [ "$(t show -gv @fleet-booted-fleet)" = f3 ]
  [ "$(t show -t =fleet: -v @fleet-mode)" = remote ]
  # the asker was the first guest that answered, once
  [ "$(grep -c 'methodology hosts --json' "$FLEET_FIXTURES/ssh.log")" = 1 ]
}

@test "up: a host's window attaches its guest's tmux over the guest's ssh, unshared, on its dashboard, the client tagged" {
  "$FLEET" up
  wait_log "agentvm@192.168.123.51 p='' k=laptop-fleet .*att attach -t =agents"
  wait_log "agentvm@192.168.122.51 p='' k=laptop-fleet .*att attach -t =agents"
  grep 'att attach' "$FLEET_FIXTURES/ssh.log" | grep -q 'ssh -t -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new agentvm@192.168.123.51 p='
  grep 'att attach' "$FLEET_FIXTURES/ssh.log" | grep -qF "set -sF \"@fleet-client-\$k\" '#{client_name} #{client_pid}'"
  ! grep 'att attach' "$FLEET_FIXTURES/ssh.log" | grep -q ControlMaster || false
  [[ "$(t display -p -t '=fleet:thinkcentre' '#{pane_start_command}')" == *fleet*_attach*thinkcentre*192.168.123.51* ]]
}

@test "dashboard: an fzf list, every reachable host's agents with project, host, status and task in titled columns; a table of each host's state" {
  # a project's name longer than any other: its column as wide, with room after it (Clarification 33)
  jq '.hosts[0].sessions += [{"project": "agent-methodology", "session": "agents-agent-methodology", "pane_id": "%10", "status": "working", "title": "long name"}]' \
    "$FLEET_FIXTURES/hosts.json" > "$FLEET_FIXTURES/h" && mv "$FLEET_FIXTURES/h" "$FLEET_FIXTURES/hosts.json"
  "$FLEET" up
  wait_dash 'S3 clones'
  run t capture-pane -p -t =fleet:dashboard
  [[ "$output" == *'fleet   '*'   from agentvm-repos (nixos)'* ]]
  [[ "$output" == *$'HOST          STATE   FREE      PSI      LOAD/CPU   AGENTS\n'* ]]
  [[ "$output" == *$'nixos         ok      4.7 GiB   0.09 %   0.46       5\n'* ]]
  [[ "$output" == *$'thinkcentre   ok      5.1 GiB   0.01 %   0.61       2\n'* ]]
  [[ "$output" == *'box3          unreachable: no answer in 6 s'* ]]
  [[ "$output" == *'Enter: go to the agent    type: filter    Esc: clear it    ctrl-r: ask again'* ]]
  [[ "$output" != *'·'* ]]
  [[ "$output" == *'agent>'* ]]
  [[ "$output" == *'7/7'* ]]
  [[ "$output" == *$'PROJECT             HOST          STATUS    TASK\n'* ]]
  [[ "$output" == *$'(home)              nixos         -         scratch\n'*$'agent-methodology   nixos         working   long name\n'*$'ethaae              thinkcentre   working   ΕΘΑΑΕ auditor dashboard\n'* ]]
  [[ "$output" == *$'nixed               nixos         working   S2b one tmux across machines\n'*$'nixed               nixos         done      Cross-host roadmap\n'*$'nixed               thinkcentre   waiting   S3 clones'* ]]
  # the status in colour
  t capture-pane -p -e -t =fleet:dashboard | grep -qF $'\e[1m\e[31mwaiting'
  # its first list was up's answer: the hosts asked once
  [ "$(grep -c 'methodology hosts --json' "$FLEET_FIXTURES/ssh.log")" = 1 ]
}

@test "dashboard: Enter on an agent lands this client on its host's window and that window's client in the guest's tmux on the agent, by pane_id; typing filters" {
  "$FLEET" up
  client
  wait_dash 'S3 clones'
  wait_log "agentvm@192.168.123.51 p='' k=laptop-fleet"
  [ "$(where)" = 'fleet:dashboard' ]
  query 'S3 cl'
  enter_until '[ "$(where)" != fleet:dashboard ]'
  # the view here: the dashboard and a window per host, no other session (Clarification 33)
  [ "$(where)" = 'fleet:thinkcentre' ]
  [ "$(t list-sessions -F '#S')" = fleet ]
  grep -q "agentvm@192.168.123.51 tmux display -p -t %5 '#{session_name}' || exit 3; tmux select-window -t %5; .*@fleet-client-laptop-fleet.* tmux switch-client -c .* -t %5" "$FLEET_FIXTURES/ssh.log"
  [ "$(cat "$FLEET_FIXTURES/selected")" = $'select 192.168.123.51 %5\nswitch 192.168.123.51 laptop-fleet %5' ]
  wait_dash 'went to nixed on thinkcentre (pane %5)'
  # a host's window closed: made again, its attach on the agent, not on the guest's dashboard, which would undo it
  t kill-window -t '=fleet:nixos'
  t switch-client -c "$(t list-clients -F '#{client_name}')" -t =fleet:dashboard
  query 'scratch'
  enter_until '[ "$(where)" != fleet:dashboard ]'
  [ "$(where)" = 'fleet:nixos' ]
  grep -q 'select 192.168.122.51 %3' "$FLEET_FIXTURES/selected"
  [[ "$(t display -p -t '=fleet:nixos' '#{pane_start_command}')" == *_attach*nixos*192.168.122.51*%3* ]]
  wait_log "agentvm@192.168.122.51 p=%3 k=laptop-fleet .*select-window -t \"\$p\" .*switch-client -t \"\$p\""
  # a host's window whose client isn't there (its attach not up, or from before the tag): its attach started again on
  # the agent
  rm "$FLEET_FIXTURES/client-192.168.123.51-laptop-fleet"
  t switch-client -c "$(t list-clients -F '#{client_name}')" -t =fleet:dashboard
  query 'ethaae'
  enter_until '[ "$(where)" != fleet:dashboard ]'
  [ "$(where)" = 'fleet:thinkcentre' ]
  [[ "$(t display -p -t '=fleet:thinkcentre' '#{pane_start_command}')" == *_attach*thinkcentre*192.168.123.51*%4* ]]
  wait_log "agentvm@192.168.123.51 p=%4 k=laptop-fleet"
}

@test "dashboard: an unreachable host's agents aren't offered; one that stops answering, or an agent gone since the last ask, is said when picked" {
  # box3 unreachable, with agents a stale answer might carry: not listed
  jq '.hosts[2].sessions = [{"project": "ghost", "session": "agents-ghost", "pane_id": "%1", "status": "working", "title": "boo"}]' \
    "$FLEET_FIXTURES/hosts.json" > "$FLEET_FIXTURES/h" && mv "$FLEET_FIXTURES/h" "$FLEET_FIXTURES/hosts.json"
  "$FLEET" up
  client
  wait_dash 'S3 clones'
  ! t capture-pane -p -t =fleet:dashboard | grep -q 'ghost' || false
  # thinkcentre's guest stops answering after the ask: its agent picked is said, nothing switched, the hosts asked again
  touch "$FLEET_FIXTURES/fail-192.168.123.51"
  n=$(grep -c 'methodology hosts --json' "$FLEET_FIXTURES/ssh.log")
  query 'S3 cl'
  enter_until "t capture-pane -p -t =fleet:dashboard | grep -qF \"thinkcentre doesn't answer now: its agents can't be reached: asking again\""
  [ "$(where)" = 'fleet:dashboard' ]
  for _ in $(seq 50); do [ "$(grep -c 'methodology hosts --json' "$FLEET_FIXTURES/ssh.log")" -gt "$n" ] && break; sleep 0.1; done
  [ "$(grep -c 'methodology hosts --json' "$FLEET_FIXTURES/ssh.log")" -gt "$n" ]
  # an agent gone since the last ask: said, nothing switched, the dashboard still answers keys
  rm "$FLEET_FIXTURES/fail-192.168.123.51"
  touch "$FLEET_FIXTURES/panegone-192.168.122.51%8"
  query 'roadmap'
  n=$(grep -c 'methodology hosts --json' "$FLEET_FIXTURES/ssh.log")
  enter_until "t capture-pane -p -t =fleet:dashboard | grep -qF 'that agent on nixos is gone since the last ask: asking again'"
  [ "$(where)" = 'fleet:dashboard' ]
  # the hosts asked again
  for _ in $(seq 50); do [ "$(grep -c 'methodology hosts --json' "$FLEET_FIXTURES/ssh.log")" -gt "$n" ] && break; sleep 0.1; done
  [ "$(grep -c 'methodology hosts --json' "$FLEET_FIXTURES/ssh.log")" -gt "$n" ]
  query 'ethaae'
  enter_until '[ "$(where)" != fleet:dashboard ]'
  [ "$(where)" = 'fleet:thinkcentre' ]
}

@test "dashboard: the preview is the selected agent's last lines, from its guest; a gone one says so" {
  "$FLEET" up
  wait_dash 'screen of %3 on 192.168.122.51'
  grep -q 'agentvm@192.168.122.51 tmux capture-pane -p -e -t %3' "$FLEET_FIXTURES/ssh.log"
  t send-keys -t =fleet:dashboard Down
  wait_dash 'screen of %4 on 192.168.123.51'
  touch "$FLEET_FIXTURES/panegone-192.168.122.51%2"
  t send-keys -t =fleet:dashboard Down
  wait_dash 'that agent on nixos is gone since the last ask (ctrl-r asks again)'
}

@test "dashboard: asks again every FLEET_REFRESH s, and at ctrl-r; the cursor stays on its agent" {
  FLEET_REFRESH=1 "$FLEET" up
  wait_dash 'S3 clones'
  t send-keys -t =fleet:dashboard Down Down
  wait_dash 'screen of %2 on 192.168.122.51'
  # a new agent first in the list: picked up by the periodic ask, the cursor still on everse's
  jq '.hosts[0].sessions += [{"project": "aaa", "session": "agents-aaa", "pane_id": "%9", "status": "working", "title": "first now"}]' \
    "$FLEET_FIXTURES/hosts.json" > "$FLEET_FIXTURES/h" && mv "$FLEET_FIXTURES/h" "$FLEET_FIXTURES/hosts.json"
  wait_dash 'first now'
  sleep 0.5
  t capture-pane -p -t =fleet:dashboard | grep -q 'screen of %2 on 192.168.122.51'
  run t capture-pane -p -e -t =fleet:dashboard
  [[ "$output" == *'everse'* ]]
}

@test "dashboard: ctrl-r asks now" {
  "$FLEET" up
  wait_dash 'S3 clones'
  n=$(grep -c 'methodology hosts --json' "$FLEET_FIXTURES/ssh.log")
  jq '.hosts[1].sessions += [{"project": "voice-app", "session": "agents-voice-app", "pane_id": "%9", "status": "waiting", "title": "asked now"}]' \
    "$FLEET_FIXTURES/hosts.json" > "$FLEET_FIXTURES/h" && mv "$FLEET_FIXTURES/h" "$FLEET_FIXTURES/hosts.json"
  t send-keys -t =fleet:dashboard C-r
  wait_dash 'asked now'
  [ "$(grep -c 'methodology hosts --json' "$FLEET_FIXTURES/ssh.log")" -gt "$n" ]
}

@test "sync: a host new in the answer gets its window at the next ask; an unreachable host's window stays" {
  cp "$FLEET_FIXTURES/hosts.json" "$BATS_TEST_TMPDIR/all.json"
  jq 'del(.hosts[1])' "$BATS_TEST_TMPDIR/all.json" > "$FLEET_FIXTURES/hosts.json"
  "$FLEET" up
  ! t list-windows -t =fleet -F '#W' | grep -qx thinkcentre || false
  wait_dash 'scratch'
  jq '.hosts[0] += {"ok": false, "error": "no answer in 6 s", "sessions": null}' "$BATS_TEST_TMPDIR/all.json" > "$FLEET_FIXTURES/hosts.json"
  t send-keys -t =fleet:dashboard C-r
  for _ in $(seq 50); do t list-windows -t =fleet -F '#W' | grep -qx thinkcentre && break; sleep 0.1; done
  [ "$(fwins)" = "$(printf '%s\n' 'fleet|dashboard|' 'fleet|nixos|nixos' 'fleet|box3|box3' 'fleet|thinkcentre|thinkcentre')" ]
}

@test "sync: the asker down, the next guest answers; the one that answered is asked first next time" {
  touch "$FLEET_FIXTURES/fail-192.168.122.51"
  run "$FLEET" up
  [ "$status" -eq 0 ]
  t list-windows -t =fleet -F '#W' | grep -qx nixos
  [ "$(cat "$FLEET_STATE/fleet/asker")" = 'thinkcentre agentvm-thinkrepos 192.168.123.51' ]
  wait_dash 'S3 clones'   # fzf up: a key before that is lost
  : > "$FLEET_FIXTURES/ssh.log"
  t send-keys -t =fleet:dashboard C-r
  wait_log 'methodology hosts --json'
  sleep 0.5
  [ "$(grep 'methodology hosts --json' "$FLEET_FIXTURES/ssh.log" | head -n 1 | grep -c 192.168.123.51)" = 1 ]
  ! grep -q 'cat /etc/agentvm/projects.json' "$FLEET_FIXTURES/ssh.log" || false
}

@test "sync: no guest answers: the session and its dashboard, which says so, and no other window" {
  touch "$FLEET_FIXTURES/nomethodology-192.168.122.51" "$FLEET_FIXTURES/nomethodology-192.168.123.51"
  run "$FLEET" up
  [ "$status" -eq 0 ]
  [[ "$output" == *'no guest answered methodology hosts --json yet'* ]]
  [ "$(fwins)" = 'fleet|dashboard|' ]
  for _ in $(seq 50); do t capture-pane -p -t =fleet:dashboard | grep -q 'no guest answered' && break; sleep 0.1; done
  t capture-pane -p -t =fleet:dashboard | grep -q 'no guest answered methodology hosts --json (fleet doctor says why)'
}

@test "attach: a host down says so, keeps its window, and attaches again at Enter or once it answers" {
  touch "$FLEET_FIXTURES/fail-192.168.122.51"   # thinkcentre's guest answers for every host
  "$FLEET" up
  for _ in $(seq 50); do t capture-pane -p -t '=fleet:nixos' | grep -q "not attached" && break; sleep 0.1; done
  t capture-pane -p -t '=fleet:nixos' | grep -qx "\[fleet\] nixos not attached; Enter or 15 s attaches again"
  n=$(grep -c 'agentvm@192.168.122.51 p=' "$FLEET_FIXTURES/ssh.log")
  rm "$FLEET_FIXTURES/fail-192.168.122.51"
  t send-keys -t '=fleet:nixos' Enter
  for _ in $(seq 50); do [ "$(grep -c 'agentvm@192.168.122.51 p=' "$FLEET_FIXTURES/ssh.log")" -gt "$n" ] && break; sleep 0.1; done
  [ "$(grep -c 'agentvm@192.168.122.51 p=' "$FLEET_FIXTURES/ssh.log")" -gt "$n" ]
}

@test "up: keeps its own session; rebuilds one an older fleet built or resurrect restored, an older one's project sessions gone (D13)" {
  "$FLEET" up
  t new-window -d -t =fleet: -n mine 'sleep 600'
  "$FLEET" up
  t list-windows -t =fleet -F '#W' | grep -qx mine
  # an older fleet's session (layout e, a window per guest)
  t set -g @fleet-booted-fleet e
  t new-session -d -s fleet/nixed -n mine2 'sleep 600'   # f2's session per project
  "$FLEET" up
  ! t list-windows -t =fleet -F '#W' | grep -qx mine || false
  ! t has-session -t =fleet/nixed 2>/dev/null || false
  [ "$(t show -gv @fleet-booted-fleet)" = f3 ]
  # f2's project sessions left behind by a session killed by hand: gone at the next start
  t kill-session -t =fleet
  t new-session -d -s fleet/everse -n old 'sleep 600'
  "$FLEET" up
  ! t has-session -t =fleet/everse 2>/dev/null || false
  # resurrect's (no marker)
  t new-window -d -t =fleet: -n mine 'sleep 600'
  t set -gu @fleet-booted-fleet
  "$FLEET" up
  ! t list-windows -t =fleet -F '#W' | grep -qx mine || false
}

@test "up: an older fleet's session isn't rebuilt from inside it, or one of its projects', which would end the pane fleet runs in" {
  "$FLEET" up
  t set -g @fleet-booted-fleet e
  t new-session -d -s fleet/nixed -n mine "'$FLEET' up > '$BATS_TEST_TMPDIR/out' 2>&1; echo \$? >> '$BATS_TEST_TMPDIR/out'; sleep 600"
  for _ in $(seq 50); do [ -s "$BATS_TEST_TMPDIR/out" ] && grep -qx 1 "$BATS_TEST_TMPDIR/out" && break; sleep 0.1; done
  [ "$(cat "$BATS_TEST_TMPDIR/out")" = $'fleet: fleet is from an older fleet and is rebuilt, which would end this pane: run fleet from another session, or detach first\n1' ]
  t list-windows -t =fleet/nixed -F '#W' | grep -qx mine
}

@test "up --local: session fleet-<host>, every host from its own guest, another host's guest through it (S2b decision 1)" {
  export AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos
  run "$FLEET" --local up
  [ "$status" -eq 0 ]
  run fwins
  [ "$output" = "$(printf '%s\n' 'fleet-nixos|dashboard|' 'fleet-nixos|nixos|nixos' 'fleet-nixos|thinkcentre|thinkcentre' 'fleet-nixos|box3|box3')" ]
  [ "$(t show -t =fleet-nixos: -v @fleet-mode)" = local ]
  ! grep -q 'theo@' "$FLEET_FIXTURES/ssh.log"
  # its own guest straight, thinkcentre's through it, each with a terminal
  wait_log "nested 192.168.122.51 -> -t .*agentvm@192.168.123.51 p='' k=nixos-fleet-nixos"
  grep 'agentvm@192.168.122.51 ssh' "$FLEET_FIXTURES/ssh.log" | grep -q '^ssh -t '
  wait_log "^ssh -t .*agentvm@192.168.122.51 p='' k=nixos-fleet-nixos"
}

@test "up: no guest at all is said, and no session" {
  echo '{}' > "$FLEET_FIXTURES/projects-nixos.json"
  AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos run "$FLEET" --local up
  [ "$status" -eq 1 ]
  [[ "$output" == *"fleet: no guests: $FLEET_FIXTURES/projects-nixos.json lists none" ]]
  ! t has-session -t =fleet-nixos 2>/dev/null
}

@test "--local with no projects.json: said once, as what to do, and no session" {
  for c in "" up ls; do
    AGENTVM_PROJECTS=$BATS_TEST_TMPDIR/none.json FLEET_HOSTNAME=nixos run "$FLEET" --local $c
    [ "$status" -eq 1 ]
    [ "$output" = "fleet: no $BATS_TEST_TMPDIR/none.json: no agentvm guests on this machine; drop --local to reach the hosts in $FLEET_HOSTS_FILE" ]
  done
  ! t has-session -t =fleet-nixos 2>/dev/null
  AGENTVM_PROJECTS=$BATS_TEST_TMPDIR/none.json FLEET_HOSTNAME=nixos run "$FLEET" --local attach agentvm-repos
  [ "$output" = "fleet: no $BATS_TEST_TMPDIR/none.json: no agentvm guests on this machine; drop --local to reach the hosts in $FLEET_HOSTS_FILE" ]
}

@test "--local with no projects.json: a running session is still attached" {
  export AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos
  "$FLEET" --local up
  AGENTVM_PROJECTS=$BATS_TEST_TMPDIR/none.json run "$FLEET" --local up
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "no hosts file: said once" {
  FLEET_HOSTS_FILE=$BATS_TEST_TMPDIR/none run "$FLEET"
  [ "$status" -eq 1 ]
  [ "$output" = "fleet: no hosts file $BATS_TEST_TMPDIR/none (one ssh destination per line, e.g. theo@nixos), or use --local" ]
}

@test "doctor --local names a missing projects.json" {
  AGENTVM_PROJECTS=$BATS_TEST_TMPDIR/none.json FLEET_HOSTNAME=nixos run "$FLEET" --local doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL  no $BATS_TEST_TMPDIR/none.json: no agentvm guests on this machine"* ]]
  [[ "$output" != *"No such file"* ]]
}

@test "fleet sync, status and hint are unknown" {
  for c in sync status hint; do
    run "$FLEET" "$c"
    [ "$status" -eq 2 ]
    [[ "$output" == 'usage: fleet'* ]]
  done
}

# --- the laptop's own microVM (Clarification 35) ------------------------------

# This machine as the laptop: smolvm (tests/stub/smolvm-laptop) with the machine agentvm-repos in state $1, and agentvm's checkout in
# ~/repos/personal, off PATH, as a login shell has it; its vmssh logs its call and starts the machine
laptop_machine() {
  local r=$BATS_TEST_TMPDIR/repos d
  export FLEET_REPOS=$r
  d=$r/personal/agentvm
  mkdir -p "$d/lib" "$BATS_TEST_TMPDIR/smol"
  ln -sf "$ROOT/tests/stub/smolvm-laptop" "$BATS_TEST_TMPDIR/smol/smolvm"
  export PATH="$BATS_TEST_TMPDIR/smol:$PATH"
  echo '_agentvm_ssh_port() { [ "$1" = agentvm-repos ] && printf 29229; }' > "$d/lib/agentvm-run.sh"
  cat > "$d/vmssh" <<'EOF'
#!/usr/bin/env bash
echo "vmssh $*" >> "$FLEET_FIXTURES/vmssh.log"
rm -f "$FLEET_FIXTURES/fail-localhost:29229"
echo '[{"name": "agentvm-repos", "state": "running"}]' > "$FLEET_FIXTURES/smolvm.json"
EOF
  chmod +x "$d/vmssh"
  machine_is "$1"
}
machine_is() { printf '[{"name": "other", "state": "running"}, {"name": "agentvm-repos", "state": "%s"}]\n' "$1" > "$FLEET_FIXTURES/smolvm.json"; }

# Poll up to 5 s until window $1 of fleet's shows the text $2
wait_win() {
  for _ in $(seq 50); do t capture-pane -p -t "=fleet:$1" | grep -qF -- "$2" && return 0; sleep 0.1; done
  t capture-pane -p -t "=fleet:$1" >&2
  return 1
}

@test "laptop: running, its window comes last and attaches its guest's tmux over ssh on localhost, with smolvm's key, in a login shell" {
  laptop_machine running
  "$FLEET" up
  [ "$(fwins)" = "$(printf '%s\n' 'fleet|dashboard|' 'fleet|nixos|nixos' 'fleet|thinkcentre|thinkcentre' 'fleet|box3|box3' 'fleet|laptop|laptop')" ]
  wait_log "agentvm@localhost:29229 p='' k=laptop-fleet r=0 .*att attach -t =agents"
  grep "agentvm@localhost bash -lc .*att" "$FLEET_FIXTURES/ssh.log" | grep -q -- "^ssh -t .* -o IdentitiesOnly=yes -i $HOME/.smolvm/keys/id_ed25519 -p 29229 agentvm@localhost"
  # smolvm was only asked, and agentvm's vmssh, which starts a machine, not called
  [ "$(sort -u "$FLEET_FIXTURES/smolvm.log")" = 'smolvm machine ls --json' ]
  [ ! -e "$FLEET_FIXTURES/vmssh.log" ]
}

@test "laptop: a host that comes later gets its window before the laptop's, which stays last" {
  laptop_machine running
  "$FLEET" up
  wait_dash 'scratch'
  t kill-window -t =fleet:thinkcentre
  t send-keys -t =fleet:dashboard C-r
  for _ in $(seq 50); do t list-windows -t =fleet -F '#W' | grep -qx thinkcentre && break; sleep 0.1; done
  [ "$(fwins)" = "$(printf '%s\n' 'fleet|dashboard|' 'fleet|nixos|nixos' 'fleet|box3|box3' 'fleet|thinkcentre|thinkcentre' 'fleet|laptop|laptop')" ]
}

@test "laptop: running, its agents are in the list with the laptop's own memory; the preview reads one and Enter lands on it" {
  laptop_machine running
  "$FLEET" up
  client
  wait_dash 'Laptop tags'
  wait_log "agentvm@localhost:29229 p='' k=laptop-fleet"
  run t capture-pane -p -t =fleet:dashboard
  [[ "$output" == *'dwm       laptop        waiting   Laptop tags'* ]]
  grep -qE '^ *laptop +ok +[0-9.]+ GiB .* 1$' <<<"$output"
  query 'Laptop t'
  wait_dash 'screen of %1 on localhost:29229'
  enter_until '[ "$(where)" != fleet:dashboard ]'
  [ "$(where)" = 'fleet:laptop' ]
  [ "$(cat "$FLEET_FIXTURES/selected")" = $'select localhost:29229 %1\nswitch localhost:29229 laptop-fleet %1' ]
  [ ! -e "$FLEET_FIXTURES/vmssh.log" ]
}

@test "laptop: off, its window says so and starts nothing until Enter, then attaches; the dashboard says off" {
  laptop_machine stopped
  "$FLEET" up
  wait_win laptop "[fleet] the laptop's microVM (agentvm-repos) is off; Enter starts it"
  wait_dash 'laptop        off: Enter in its window (C-a w) starts its microVM'
  t send-keys -t =fleet:dashboard C-r
  sleep 1
  [ ! -e "$FLEET_FIXTURES/vmssh.log" ]
  [ "$(sort -u "$FLEET_FIXTURES/smolvm.log")" = 'smolvm machine ls --json' ]
  ! grep -q localhost "$FLEET_FIXTURES/ssh.log" || false
  t send-keys -t =fleet:laptop Enter
  wait_log "agentvm@localhost:29229 p='' k=laptop-fleet r=1 .*att attach"
  [ "$(cat "$FLEET_FIXTURES/vmssh.log")" = 'vmssh --name agentvm-repos -c true' ]
  # asked again until it shows: a key typed as fzf reloads the list is dropped (query's reason)
  for _ in 1 2 3; do t send-keys -t =fleet:dashboard C-r; wait_dash 'Laptop tags' && break; done
  wait_dash 'Laptop tags'
}

@test "laptop: running but not answering its ssh: said, not started by itself; Enter there makes it answer" {
  laptop_machine running
  touch "$FLEET_FIXTURES/fail-localhost:29229"
  "$FLEET" up
  wait_dash 'unreachable: its microVM runs but gives no answer over ssh'
  wait_win laptop '[fleet] laptop not attached; Enter or 15 s attaches again'
  [ ! -e "$FLEET_FIXTURES/vmssh.log" ]
  t send-keys -t =fleet:laptop Enter
  wait_log "agentvm@localhost:29229 p='' k=laptop-fleet r=1 .*att attach"
  [ "$(cat "$FLEET_FIXTURES/vmssh.log")" = 'vmssh --name agentvm-repos -c true' ]
}

@test "laptop: asked beside the hosts, so it adds nothing to up unless it is the slower" {
  laptop_machine stopped
  touch "$FLEET_FIXTURES/slow-ask"
  "$FLEET" up
  # smolvm asked while the hosts' answer (2 s) was still to come
  grep -m 1 -n '' "$FLEET_FIXTURES/order.log" | grep -qx '1:smolvm'
  grep -qx 'hosts answered' "$FLEET_FIXTURES/order.log"
  t list-windows -t =fleet -F '#W' | grep -qx laptop
}

@test "laptop: a laptop in the hosts' own answer (nixed's peer) gives way to this machine's: listed once, by localhost" {
  laptop_machine running
  jq '.hosts += [{"host": "laptop", "guest": "agentvm-repos", "ip": "100.64.0.1", "port": 2222, "local": false, "ok": true, "free_mib": 9000,
    "sessions": [{"project": "dwm", "session": "agents-dwm", "pane_id": "%1", "status": "waiting", "title": "By the tailnet"}]}]' \
    "$FLEET_FIXTURES/hosts.json" > "$FLEET_FIXTURES/h" && mv "$FLEET_FIXTURES/h" "$FLEET_FIXTURES/hosts.json"
  "$FLEET" up
  wait_dash 'Laptop tags'
  ! t capture-pane -p -t =fleet:dashboard | grep -q 'By the tailnet' || false
  [ "$(t list-windows -t =fleet -F '#W' | grep -cx laptop)" = 1 ]
  wait_log "agentvm@localhost:29229 p='' k=laptop-fleet"
  [ "$(cut -f 1,2 "$FLEET_STATE/fleet/places" | grep '^laptop')" = $'laptop\tlocalhost:29229' ]
  ! grep -q '100.64.0.1' "$FLEET_FIXTURES/ssh.log" || false
}

# The hosts' answer with the laptop's microVM as nixed's peer: $1 true (on, an agent in it) or false (off)
peer() {
  jq --argjson ok "$1" '.hosts += [{"host": "laptop", "guest": "agentvm-repos", "ip": "100.64.0.1", "port": 2222, "peer": true, "local": false}
    + if $ok then {"ok": true, "free_mib": 9000, "sessions": [{"project": "dwm", "session": "agents-dwm", "pane_id": "%1", "status": "waiting", "title": "By the tailnet"}]}
      else {"ok": false, "error": "off or asleep", "out": "off or asleep"} end]' \
    "$FLEET_FIXTURES/hosts.json" > "$FLEET_FIXTURES/h" && mv "$FLEET_FIXTURES/h" "$FLEET_FIXTURES/hosts.json"
}

@test "peer --local: the laptop's agents are listed and its window attaches through this host's guest, on its port, in a login shell" {
  export AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos
  peer true
  "$FLEET" --local up
  wait_dash 'By the tailnet' fleet-nixos
  [ "$(t list-windows -t =fleet-nixos -F '#W' | tail -n 1)" = laptop ]
  wait_log "nested 192.168.122.51 -> -t .*-p 2222 agentvm@100.64.0.1 bash -lc "
  wait_log "agentvm@100.64.0.1:2222 p='' k=nixos-fleet-nixos"
  # Enter lands on its agent, through the same way
  client fleet-nixos
  query 'By the tailnet' fleet-nixos
  enter_until '[ "$(where)" = fleet-nixos:laptop ]' fleet-nixos
  grep -qx 'select 100.64.0.1:2222 %1' "$FLEET_FIXTURES/selected"
}

@test "peer --local: off, the dashboard and ctrl-n's list say so, and doctor finds no fault in it" {
  export AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos
  peer false
  "$FLEET" --local up
  wait_dash 'off or asleep' fleet-nixos
  ! t capture-pane -p -t =fleet-nixos:dashboard | grep 'off or asleep' | grep -q unreachable || false
  grep -q $'^laptop\t100.64.0.1:2222\t192.168.122.51\t0\toff or asleep$' "$FLEET_STATE/fleet-nixos/places"
  run "$FLEET" --local doctor
  [[ "$output" == *'laptop off or asleep'* ]]
  [[ "$output" != *'FAIL  ssh agentvm@100.64.0.1'* ]]
}

@test "peer --local: claudes --host laptop starts on its port, in the checkout it has" {
  export AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos
  peer true
  jq -c '{host: "laptop", ip: "100.64.0.1", why: "--host laptop", origin: "git@forge.example:thodkatz/dwm.git", hosts: [.hosts[] | select(.host == "laptop")]}' \
    "$FLEET_FIXTURES/hosts.json" > "$FLEET_FIXTURES/pick-laptop.json"
  run "$FLEET" --local claudes --repo dwm --host laptop --unattended "go"
  [ "$status" -eq 0 ]
  grep -F 'nested 192.168.122.51 -> ' "$FLEET_FIXTURES/ssh.log" | grep -F -- '-p 2222 agentvm@100.64.0.1 bash -lc ' | grep -F 'methodology' | grep -qF 'next'
  grep -qF 'agentvm@100.64.0.1:2222 d=$(methodology clones --checkout dwm git@forge.example:thodkatz/dwm.git) && cd "$d" && AGENT_PLACED_FROM=nixos methodology next --unattended go' "$FLEET_FIXTURES/ssh.log"
}

@test "laptop: no pool guest answers: its agents and window all the same, and the header says who didn't" {
  laptop_machine running
  touch "$FLEET_FIXTURES/nomethodology-192.168.122.51" "$FLEET_FIXTURES/nomethodology-192.168.123.51"
  run "$FLEET" up
  [ "$status" -eq 0 ]
  [[ "$output" == *'no guest answered methodology hosts --json yet'* ]]
  [ "$(fwins)" = $'fleet|dashboard|\nfleet|laptop|laptop' ]
  wait_dash 'no guest answered methodology hosts --json (fleet doctor says why)'
  wait_dash 'Laptop tags'
}

@test "laptop: no smolvm, no agentvm, no machine of agentvm's, or --local: no window, no error" {
  laptop_machine running
  check_none() {
    run "$FLEET" "$@" up
    [ "$status" -eq 0 ]
    [ "$output" = 'fleet: discovering guests...' ]
    ! t list-windows -a -F '#W' | grep -qx laptop || false
    ! grep -q localhost "$FLEET_FIXTURES/ssh.log" || false
    t kill-server; rm -rf "$FLEET_STATE"
  }
  echo '[{"name": "other", "state": "running"}]' > "$FLEET_FIXTURES/smolvm.json"; check_none
  echo '[]' > "$FLEET_FIXTURES/smolvm.json"; check_none
  machine_is running
  rm "$BATS_TEST_TMPDIR/smol/smolvm"; check_none
  ln -s "$ROOT/tests/stub/smolvm-laptop" "$BATS_TEST_TMPDIR/smol/smolvm"
  mv "$FLEET_REPOS/personal/agentvm" "$BATS_TEST_TMPDIR/away"; check_none
  mv "$BATS_TEST_TMPDIR/away" "$FLEET_REPOS/personal/agentvm"; : > "$FLEET_FIXTURES/smolvm.log"
  AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos check_none --local
  [ ! -s "$FLEET_FIXTURES/smolvm.log" ]
}

@test "laptop: doctor says its state, running, off or none, and names its ssh when it fails" {
  printf 'theo@nixos\ntheo@thinkcentre\n' > "$FLEET_HOSTS_FILE"
  run "$FLEET" doctor
  [ "$status" -eq 0 ]
  [[ "$output" == *'ok    laptop: no window for it (no smolvm on PATH)'* ]]
  laptop_machine stopped
  run "$FLEET" doctor
  [ "$status" -eq 0 ]
  [[ "$output" == *'ok    laptop: agentvm-repos is off (Enter in its window starts it)'* ]]
  machine_is running
  run "$FLEET" doctor
  [ "$status" -eq 0 ]
  [[ "$output" == *'ok    ssh agentvm@localhost:29229 (agentvm-repos on the laptop): tmux, workmux'* ]]
  touch "$FLEET_FIXTURES/fail-localhost:29229"
  run "$FLEET" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *'FAIL  ssh agentvm@localhost:29229 (agentvm-repos on the laptop): no ssh'*$'\n      ssh: connect to host'* ]]
  [ ! -e "$FLEET_FIXTURES/vmssh.log" ]
}

# --- ctrl-n on the dashboard: a new session (Clarification 36) -----------------

# The laptop's checkouts and the guests' repos, fleet up and a client on its dashboard
new_setup() {
  laptop_machine "${1:-running}"
  git init -q "$FLEET_REPOS/personal/dwm"; git init -q "$FLEET_REPOS/dotfiles"
  git init -q "$FLEET_REPOS/dwm nixos laptop/tool"   # a path that matches what the tests type: names alone are searched
  git -C "$FLEET_REPOS/personal/dwm" remote add origin git@github.com:thodkatz/dwm.git
  mkdir -p "$FLEET_REPOS/dotfiles/vendored/.git" "$FLEET_REPOS/notes"
  printf 'nixed\ndotfiles\n' > "$FLEET_FIXTURES/repos-192.168.122.51"
  printf 'ethaae\nnixed\n' > "$FLEET_FIXTURES/repos-192.168.123.51"
  "$FLEET" up
  client
  wait_dash 'S3 clones'
  wait_log "agentvm@192.168.122.51 p='' k=laptop-fleet"; wait_log "agentvm@192.168.123.51 p='' k=laptop-fleet"
}

# ctrl-n until the repo list shows (a key typed as fzf reloads is dropped), then $1 typed there, narrowed to one
pick_repo() {
  for _ in 1 2 3; do t send-keys -t =fleet:dashboard C-n; wait_dash 'repo>' 2>/dev/null && break; done
  choose_line repo "$1"
  t send-keys -t =fleet:dashboard Enter
  wait_dash 'where>'
}
# $2 typed at the prompt $1>, until one line is left
choose_line() {
  wait_dash "$1>"
  t send-keys -t =fleet:dashboard -l "$2"
  for _ in $(seq 50); do t capture-pane -p -t =fleet:dashboard | grep -qE '^ *1/[0-9]+' && return 0; sleep 0.1; done
  t capture-pane -p -t =fleet:dashboard >&2; return 1
}
wait_where() { for _ in $(seq 80); do [ "$(where)" = "$1" ] && return 0; sleep 0.1; done; where >&2; return 1; }

@test "ctrl-n: the laptop's checkouts and the guests' repos, each once with where it is; then auto, the hosts and the laptop" {
  new_setup stopped
  for _ in 1 2 3; do t send-keys -t =fleet:dashboard C-n; wait_dash 'repo>' && break; done
  wait_dash 'ethaae'
  run t capture-pane -p -t =fleet:dashboard
  [ "$(grep -cE '(~|/).*repos/dotfiles$' <<<"$output")" = 1 ]
  [ "$(grep -c dotfiles <<<"$output")" = 1 ]
  grep -qE 'dwm .*repos/personal/dwm$' <<<"$output"
  grep -qE 'nixed +on nixos, thinkcentre$' <<<"$output"
  grep -qE 'ethaae +on thinkcentre$' <<<"$output"
  ! grep -qE 'vendored|notes' <<<"$output" || false
  choose_line repo ethaae
  t send-keys -t =fleet:dashboard Enter
  wait_dash 'no checkout of ethaae in'   # the last line
  run t capture-pane -p -t =fleet:dashboard
  grep -qE 'auto +the pick: the host with the most free memory' <<<"$output"
  grep -qE 'nixos +4.7 GiB free' <<<"$output"
  grep -qE 'thinkcentre +5.1 GiB free' <<<"$output"
  grep -qE 'box3 +unreachable: no answer in 6 s' <<<"$output"
  grep -qE 'laptop +no checkout of ethaae in ' <<<"$output"
}

@test "ctrl-n: auto is the pick's host, in the repo chosen; this terminal lands on the new agent there" {
  new_setup
  pick_repo dwm
  t send-keys -t =fleet:dashboard Enter     # auto is first
  wait_where fleet:thinkcentre
  grep 'methodology hosts --pick' "$FLEET_FIXTURES/ssh.log" | grep -q -- '--repo dwm'
  ! grep 'methodology hosts --pick' "$FLEET_FIXTURES/ssh.log" | grep -q -- ' --host ' || false
  grep -q 'agentvm@192.168.123.51 .*cd /workspace/dwm && AGENT_PLACED_FROM=laptop methodology next' "$FLEET_FIXTURES/ssh.log"
  grep -qx 'switch 192.168.123.51 laptop-fleet %7' "$FLEET_FIXTURES/selected"
  wait_dash 'started a session in dwm (auto)'
}

@test "ctrl-n: a host named takes it: nixos, thinkcentre" {
  new_setup
  for h in nixos:192.168.122.51 thinkcentre:192.168.123.51; do
    pick_repo dwm
    choose_line where "${h%:*}"
    t send-keys -t =fleet:dashboard Enter
    wait_where "fleet:${h%:*}"
    grep 'methodology hosts --pick' "$FLEET_FIXTURES/ssh.log" | grep -q -- "--repo dwm.* --host ${h%:*} --json"
    grep -q "agentvm@${h#*:} cd /workspace/dwm && AGENT_PLACED_FROM=laptop methodology next" "$FLEET_FIXTURES/ssh.log"
    grep -qx "switch ${h#*:} laptop-fleet %7" "$FLEET_FIXTURES/selected"
    t switch-client -c "$(t list-clients -F '#{client_name}')" -t =fleet:dashboard
  done
  [ ! -e "$FLEET_FIXTURES/vmssh.log" ]
}

@test "ctrl-n: the laptop named: its microVM, in the checkout's own folder, no host asked for a pick; off, it is started first" {
  new_setup stopped
  pick_repo dwm
  choose_line where laptop
  [ ! -e "$FLEET_FIXTURES/vmssh.log" ]
  t send-keys -t =fleet:dashboard Enter
  wait_where fleet:laptop
  [ "$(cat "$FLEET_FIXTURES/vmssh.log")" = 'vmssh --name agentvm-repos -c true' ]
  grep -q 'agentvm@localhost:29229 cd /workspace/personal/dwm && AGENT_PLACED_FROM=laptop methodology next' "$FLEET_FIXTURES/ssh.log"
  grep -qx 'select localhost:29229 %7' "$FLEET_FIXTURES/selected"
  ! grep -q 'methodology hosts --pick' "$FLEET_FIXTURES/ssh.log" || false
  # its window's attach, the VM off until now, is on the new agent
  wait_log "agentvm@localhost:29229 p=%7 k=laptop-fleet"
}

@test "ctrl-n: Esc at the repo or at the host starts nothing; a start that fails is said and stays until Enter" {
  new_setup
  for _ in 1 2 3; do t send-keys -t =fleet:dashboard C-n; wait_dash 'repo>' && break; done
  t send-keys -t =fleet:dashboard Escape
  wait_dash 'agent>'
  pick_repo dwm
  t send-keys -t =fleet:dashboard Escape
  wait_dash 'agent>'
  sleep 0.5
  ! grep -qE 'hosts --pick|AGENT_PLACED_FROM' "$FLEET_FIXTURES/ssh.log" || false
  [ ! -e "$FLEET_FIXTURES/vmssh.log" ]
  [ "$(where)" = fleet:dashboard ]
  touch "$FLEET_FIXTURES/pick-error"
  pick_repo dwm
  t send-keys -t =fleet:dashboard Enter
  wait_dash 'fleet: claudes: --host nope: no such host in the pool'
  wait_dash 'Enter: back to the dashboard'
  t send-keys -t =fleet:dashboard Enter
  wait_dash 'no session started in dwm (auto)'
  [ "$(where)" = fleet:dashboard ]
}

@test "ctrl-n --local: the host's own checkouts, the hosts, no laptop" {
  laptop_machine running
  git init -q "$FLEET_REPOS/nixed"
  export AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos
  "$FLEET" --local up
  wait_dash 'S3 clones' fleet-nixos
  run "$FLEET" --local _repos
  grep -qP '^nixed\tnixed ' <<<"$output"
  run "$FLEET" --local _places nixed
  [ "$(cut -f 1 <<<"$output")" = $'auto\nnixos\nthinkcentre\nbox3' ]
  [[ "$output" != *laptop* ]]
}

@test "claudes: a pick that chooses the laptop is refused: only a named choice goes there" {
  echo '{"host": "laptop", "ip": "192.168.125.51", "local": false, "me": "nixos", "why": "the most free memory", "hosts": []}' > "$FLEET_FIXTURES/pick.json"
  run "$FLEET" claudes --repo nixed "x"
  [ "$status" -eq 1 ]
  [[ "$output" == *'the pick chose the laptop, which only a named choice may'* ]]
  ! grep -q 'methodology next' "$FLEET_FIXTURES/ssh.log" || false
}

@test "attach script, the laptop's: a lost home session comes back; the last server's sessions only at Enter" {
  export GUEST_TMUX=$BATS_TEST_TMPDIR/tt TMUX_TMPDIR=$BATS_TEST_TMPDIR/tt AGENT_METHODOLOGY_REPO=$BATS_TEST_TMPDIR/am
  mkdir -p "$TMUX_TMPDIR" "$AGENT_METHODOLOGY_REPO/shared/tools"
  printf '%s\n' '#!/bin/sh' "echo \"resume \$*\" >> '$BATS_TEST_TMPDIR/resumed'" \
    "tmux new-session -d -s agents-dwm 'sleep 600'" > "$AGENT_METHODOLOGY_REPO/shared/tools/boot-resume.sh"
  chmod +x "$AGENT_METHODOLOGY_REPO/shared/tools/boot-resume.sh"
  run bash -c "'$FLEET' _attach-script '' '' 0 | bash"
  [ "$status" -eq 1 ]
  [[ "$output" == "no agents in the laptop's microVM yet: "* ]]
  [ ! -e "$BATS_TEST_TMPDIR/resumed" ]
  run bash -c "'$FLEET' _attach-script '' '' 1 | bash"
  [ "$(cat "$BATS_TEST_TMPDIR/resumed")" = 'resume --no-server' ]
  tmux has-session -t =agents
  tmux kill-session -t =agents
  run bash -c "'$FLEET' _attach-script '' '' 0 | bash"
  tmux has-session -t =agents
  [ "$(wc -l < "$BATS_TEST_TMPDIR/resumed")" = 1 ]
}

# --- claudes: the pick in a guest, the start in the chosen one, the view switched ---

@test "claudes: the pick on the asker, the start on the chosen guest in its clone, its window made and current" {
  mkdir -p "$BATS_TEST_TMPDIR/repos/nixed/docs"
  cd "$BATS_TEST_TMPDIR/repos/nixed/docs"
  FLEET_REPOS=$BATS_TEST_TMPDIR/repos FLEET_HOSTNAME=laptop TMUX=/fake,1,0 run "$FLEET" claudes --model opus "say hi"
  [[ "$output" == *'claudes: nixed on thinkcentre (192.168.123.51): thinkcentre: the most free memory, 5.1 GiB'* ]]
  [[ "$output" == *'Started a session in /workspace/nixed, attended.'* ]]
  [[ "$output" != *'@@pane'* ]]
  grep 'methodology hosts --pick' "$FLEET_FIXTURES/ssh.log" | grep -q 'agentvm@192.168.122.51 .*--repo nixed.* --json'
  grep -q "agentvm@192.168.123.51 cd /workspace/nixed && AGENT_PLACED_FROM=laptop methodology next --model opus say\\\\ hi" "$FLEET_FIXTURES/ssh.log"
  grep -q "agentvm@192.168.123.51 tmux display -p -t %7 .*tmux select-window -t %7" "$FLEET_FIXTURES/ssh.log"
  # its host's window, the current one of fleet's session (a real client's would be switched there: none here)
  [ "$(t display -p -t =fleet: '#W')" = thinkcentre ]
  [ "$(t show -gv @fleet-booted-fleet)" = f3 ]
}

@test "claudes: a pick that names an origin: the chosen guest clones the repo when it lacks it, and fetches, before the start" {
  jq '.origin = "http://agent-broker.internal:8702/thodkatz/nixed.git"' "$FLEET_FIXTURES/pick.json" > "$FLEET_FIXTURES/p" && mv "$FLEET_FIXTURES/p" "$FLEET_FIXTURES/pick.json"
  FLEET_HOSTNAME=laptop run "$FLEET" claudes --repo nixed --unattended "go"
  [ "$status" -eq 0 ]
  grep -q 'agentvm@192.168.123.51 d=$(methodology clones --checkout nixed http://agent-broker.internal:8702/thodkatz/nixed.git) && cd "$d" && AGENT_PLACED_FROM=laptop methodology next --unattended go' "$FLEET_FIXTURES/ssh.log"
}

@test "claudes: a repo no guest has: this machine's checkout names the origin; with none a guest can clone, said, nothing started" {
  local o=git@github.com:thodkatz/dwm.git d=$BATS_TEST_TMPDIR/repos/personal/dwm
  export FLEET_REPOS=$BATS_TEST_TMPDIR/repos FLEET_HOSTNAME=laptop
  git init -q "$d"; git -C "$d" remote add origin "$o"
  # no host fits (as with no origin, or every host vetoed): the pick names none, and the host chosen has no clone
  echo '{"host": "nixos", "ip": "192.168.122.51", "local": true, "me": "nixos", "why": "no host fits (x); here, as before", "hosts": [{"host": "nixos", "clone": false}]}' > "$FLEET_FIXTURES/pick.json"
  cd "$d"
  run "$FLEET" claudes --unattended "go"
  [ "$status" -eq 0 ]
  grep 'methodology hosts --pick' "$FLEET_FIXTURES/ssh.log" | grep -qF "|| o=$o; methodology hosts --pick --repo dwm"
  grep -qF "d=\$(methodology clones --checkout dwm $o) && cd \"\$d\" && AGENT_PLACED_FROM=laptop methodology next --unattended go" "$FLEET_FIXTURES/ssh.log"
  # from anywhere, by name
  cd "$BATS_TEST_TMPDIR"; : > "$FLEET_FIXTURES/ssh.log"
  run "$FLEET" claudes --repo dwm --unattended "go"
  [ "$status" -eq 0 ]
  grep -qF "methodology clones --checkout dwm $o) && " "$FLEET_FIXTURES/ssh.log"
  # a path of this machine, a URL with a password or a token, no remote: none of them reaches a guest
  for o in /srv/dwm.git https://me:secret@example.com/me/dwm.git https://secret@example.com/me/dwm.git ''; do
    git -C "$d" remote remove origin; [ -z "$o" ] || git -C "$d" remote add origin "$o"
    : > "$FLEET_FIXTURES/ssh.log"
    run "$FLEET" claudes --repo dwm --unattended "go"
    [ "$status" -eq 1 ]
    [[ "$output" == 'fleet: claudes: no guest to start dwm in: nixos has no clone of it'* ]]
    ! grep -qE 'methodology next|secret|/srv/dwm' "$FLEET_FIXTURES/ssh.log" || false
    git -C "$d" remote get-url origin >/dev/null 2>&1 || git -C "$d" remote add origin x
  done
}

@test "claudes: --unattended starts and shows nothing; --repo and --host go where they say; no repo is said" {
  FLEET_HOSTNAME=laptop run "$FLEET" claudes --repo everse --host nixos --unattended "go"
  [ "$status" -eq 0 ]
  grep 'methodology hosts --pick' "$FLEET_FIXTURES/ssh.log" | grep -q -- '--repo everse.* --host nixos --json'
  grep -q 'cd /workspace/everse && AGENT_PLACED_FROM=laptop methodology next --unattended go' "$FLEET_FIXTURES/ssh.log"
  ! grep -q 'tmux select-window' "$FLEET_FIXTURES/ssh.log" || false
  cd "$BATS_TEST_TMPDIR"
  FLEET_REPOS=$BATS_TEST_TMPDIR/repos run "$FLEET" claudes "x"
  [ "$status" -eq 1 ]
  [[ "$output" == "fleet: claudes: which repo? Run it in a git checkout or in $BATS_TEST_TMPDIR/repos/<repo>, or claudes --repo <repo>" ]]
}

@test "claudes: in a git checkout anywhere (the laptop's ~/repos/personal), the repo is its main checkout's folder" {
  git init -q "$BATS_TEST_TMPDIR/personal/selfhosted"
  git -C "$BATS_TEST_TMPDIR/personal/selfhosted" commit -q --allow-empty -m x
  git -C "$BATS_TEST_TMPDIR/personal/selfhosted" worktree add -q "$BATS_TEST_TMPDIR/personal/selfhosted/.claude/worktrees/w"
  mkdir -p "$BATS_TEST_TMPDIR/personal/selfhosted/.claude/worktrees/w/docs"
  cd "$BATS_TEST_TMPDIR/personal/selfhosted/.claude/worktrees/w/docs"
  FLEET_REPOS=$BATS_TEST_TMPDIR/repos FLEET_HOSTNAME=laptop run "$FLEET" claudes --unattended "go"
  [ "$status" -eq 0 ]
  grep -q 'cd /workspace/selfhosted && AGENT_PLACED_FROM=laptop methodology next --unattended go' "$FLEET_FIXTURES/ssh.log"
}

@test "claudes: a pick that fails is said, nothing started; a start that names no pane switches nothing" {
  touch "$FLEET_FIXTURES/pick-error"
  run "$FLEET" claudes --repo nixed --host nope "x"
  [ "$status" -eq 1 ]
  [ "$output" = 'fleet: claudes: --host nope: no such host in the pool (nixos, thinkcentre, box3)' ]
  ! grep -q 'methodology next' "$FLEET_FIXTURES/ssh.log" || false
  rm "$FLEET_FIXTURES/pick-error"; touch "$FLEET_FIXTURES/nopane"
  run "$FLEET" claudes --repo nixed "x"
  [ "$status" -eq 0 ]
  [[ "$output" == *'claudes: thinkcentre named no pane to show'* ]]
  ! grep -q 'tmux select-window' "$FLEET_FIXTURES/ssh.log" || false
  rm "$FLEET_FIXTURES/nopane"; echo 1 > "$FLEET_FIXTURES/next-exit"
  run "$FLEET" claudes --repo nixed "x"
  [ "$status" -eq 1 ]
  [[ "$output" == *'fleet: claudes: methodology next on thinkcentre ended with exit 1 (above)' ]]
}

# A stub vmssh, agentvm's: it runs what it is given with /workspace as this test's repos and claudes a stub that
# says where it is and what it got
laptop_vm() {
  mkdir -p "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/vmbin"
  printf '%s\n' '#!/usr/bin/env bash' 'echo "in $PWD"; printf "<%s>\n" "$@"' > "$BATS_TEST_TMPDIR/vmbin/claudes"
  cat > "$BATS_TEST_TMPDIR/bin/vmssh" <<EOF
#!/usr/bin/env bash
[ "\$1" = -c ] && [ \$# = 2 ] || exit 9
PATH=$BATS_TEST_TMPDIR/vmbin:\$PATH exec bash -c "\${2/#cd \/workspace/cd $BATS_TEST_TMPDIR/repos}"
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/vmssh" "$BATS_TEST_TMPDIR/vmbin/claudes"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH" FLEET_REPOS=$BATS_TEST_TMPDIR/repos
}

@test "claudes --host laptop: the laptop's own microVM, in the cwd's folder or the repo's checkout, no host asked" {
  laptop_vm
  local r=$BATS_TEST_TMPDIR/repos
  git init -q "$r/personal/dwm"; mkdir -p "$r/personal/dwm/a b"
  cd "$r/personal/dwm/a b"
  run "$FLEET" claudes --host laptop --model opus "it's \$HOME & \"q\""
  [ "$status" -eq 0 ]
  [ "$output" = "in $r/personal/dwm/a b
<--model>
<opus>
<it's \$HOME & \"q\">" ]
  cd "$BATS_TEST_TMPDIR"
  run "$FLEET" claudes --repo dwm --host=laptop
  [ "$status" -eq 0 ]
  [ "$output" = "in $r/personal/dwm
<>" ]
  [ ! -s "$FLEET_FIXTURES/ssh.log" ]
}

@test "claudes --host laptop: outside ~/repos, no such checkout, no vmssh: said, nothing started" {
  laptop_vm
  mkdir -p "$BATS_TEST_TMPDIR/repos" "$BATS_TEST_TMPDIR/repos-other"
  cd "$BATS_TEST_TMPDIR/repos-other"
  run "$FLEET" claudes --host laptop
  [ "$status" -eq 1 ]
  [[ "$output" == "fleet: claudes: --host laptop: $BATS_TEST_TMPDIR/repos-other isn't in $BATS_TEST_TMPDIR/repos,"* ]]
  run "$FLEET" claudes --host laptop --repo nope
  [ "$status" -eq 1 ]
  [[ "$output" == 'fleet: claudes: --host laptop: no checkout of nope in '* ]]
  rm "$BATS_TEST_TMPDIR/bin/vmssh"
  cd "$BATS_TEST_TMPDIR/repos"
  run "$FLEET" claudes --host laptop
  [ "$status" -eq 1 ]
  [[ "$output" == 'fleet: claudes: --host laptop: no vmssh on PATH'* ]]
}

@test "dashboard --local: the pick and the preview reach another host's guest through this host's own" {
  export AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos
  "$FLEET" --local up
  client fleet-nixos
  wait_dash 'S3 clones' fleet-nixos
  query 'S3 cl' fleet-nixos
  wait_dash 'screen of %5 on 192.168.123.51' fleet-nixos
  grep -q 'nested 192.168.122.51 -> .*agentvm@192.168.123.51 tmux capture-pane -p -e -t %5' "$FLEET_FIXTURES/ssh.log"
  enter_until '[ "$(where)" != fleet-nixos:dashboard ]' fleet-nixos
  [ "$(where)" = 'fleet-nixos:thinkcentre' ]
  grep -q 'nested 192.168.122.51 -> .*agentvm@192.168.123.51 tmux display -p -t %5 .*tmux select-window -t %5' "$FLEET_FIXTURES/ssh.log"
  grep -qx 'switch 192.168.123.51 nixos-fleet-nixos %5' "$FLEET_FIXTURES/selected"
  # its own host's agent straight
  t switch-client -c "$(t list-clients -F '#{client_name}')" -t =fleet-nixos:dashboard
  query 'native' fleet-nixos
  enter_until '[ "$(where)" != fleet-nixos:dashboard ]' fleet-nixos
  [ "$(where)" = 'fleet-nixos:nixos' ]
  grep -q '^ssh .*agentvm@192.168.122.51 tmux display -p -t %2' "$FLEET_FIXTURES/ssh.log"
  grep -qx 'switch 192.168.122.51 nixos-fleet-nixos %2' "$FLEET_FIXTURES/selected"
}

@test "claudes --local: another host's start and its window go through this host's own guest" {
  export AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos
  TMUX=/fake,1,0 run "$FLEET" --local claudes --repo nixed "x"
  grep -q 'nested 192.168.122.51 -> .*agentvm@192.168.123.51 cd /workspace/nixed && AGENT_PLACED_FROM=nixos methodology next x' "$FLEET_FIXTURES/ssh.log"
  grep -q 'nested 192.168.122.51 -> .*agentvm@192.168.123.51 tmux display -p -t %7 .*tmux select-window -t %7' "$FLEET_FIXTURES/ssh.log"
  [ "$(t display -p -t =fleet-nixos: '#W')" = thinkcentre ]
}

# --- the attach: one guest from this terminal, the dashboard window ---------------

@test "attach script: the agents session gets one dashboard window, first, workmux's dashboard again after each jump" {
  export GUEST_TMUX=$BATS_TEST_TMPDIR/tt TMUX_TMPDIR=$BATS_TEST_TMPDIR/tt
  mkdir -p "$TMUX_TMPDIR"
  # no tmux server, then one without the agents session: said plainly, nothing made
  run bash -c "'$FLEET' _attach-script | bash"
  [ "$status" -eq 1 ]
  [ "$output" = "no agents on $(hostname) yet: its tmux has no session agents (methodology next starts one)" ]
  ! tmux has-session 2>/dev/null || false
  tmux new-session -d -s other 'sleep 600'
  run bash -c "'$FLEET' _attach-script | bash"
  [ "$status" -eq 1 ] && [[ "$output" == "no agents on "* ]]
  ! tmux has-session -t =agents 2>/dev/null || false
  tmux new-session -d -s agents -n bash 'sleep 600'
  tmux new-window -d -t =agents: -n wm-a 'sleep 600'
  for _ in 1 2; do
    # no terminal here, so the attach itself fails; the window is made first, once, and swapped into the first place
    run bash -c "'$FLEET' _attach-script | bash"
    run tmux list-windows -t =agents -F '#I #W'
    [ "$output" = $'0 dashboard\n1 wm-a\n2 bash' ]
  done
  [[ "$(tmux display -p -t =agents:dashboard '#{pane_start_command}')" == *'while :; do '*'workmux dashboard || sleep 5; done'* ]]
}

@test "attach: the one guest of one host is attached from this terminal, on its dashboard; no fleet session (Clarification 29)" {
  export AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos
  touch "$FLEET_FIXTURES/single-192.168.122.51"
  run timeout 3 "$FLEET" --local
  [ "$status" -eq 124 ]   # the stub's attach holds, as a real one does
  grep '^ssh -t .*agentvm@192.168.122.51 ' "$FLEET_FIXTURES/ssh.log" | grep -qF 'att attach -t =agents \; select-window -t =agents:dashboard'
  ! t has-session -t =fleet-nixos 2>/dev/null
}

@test "attach: one guest here but a pool of hosts behind it gets the session, which spans them" {
  export AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos
  run timeout 3 "$FLEET" --local   # no terminal here, so its own tmux attach fails; the session is made first
  t list-windows -t =fleet-nixos -F '#W' | grep -qx thinkcentre
}

@test "attach GUEST: that guest from this terminal, of several; an unknown one dies" {
  run timeout 3 "$FLEET" attach agentvm-thinkrepos
  [ "$status" -eq 124 ]
  grep -q 'agentvm@192.168.123.51 .*att attach' "$FLEET_FIXTURES/ssh.log"
  ! grep -q 'agentvm@192.168.122.51 .*att attach' "$FLEET_FIXTURES/ssh.log" || false
  ! t has-session -t =fleet 2>/dev/null || false
  run "$FLEET" attach nope
  [ "$status" -eq 1 ]
  [ "$output" = "fleet: no guest nope" ]
}

# --- doctor and ssh ----------------------------------------------------------

@test "doctor: names the host and guest whose ssh fails, with ssh's own reason, and one without tmux; exits 1 (D14)" {
  touch "$FLEET_FIXTURES/fail-192.168.123.51"
  run "$FLEET" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *'FAIL  ssh theo@box3'* ]]
  [[ "$output" == *$'FAIL  ssh agentvm@192.168.123.51 (agentvm-thinkrepos): no ssh, or no tmux there\n      ssh: connect to host 192.168.123.51 port 22: Connection timed out'* ]]
  [[ "$output" == *'ok    ssh agentvm@192.168.122.51 (agentvm-repos): tmux'* ]]
  [[ "$output" == *'ok    methodology hosts --json on agentvm-repos (192.168.122.51): nixos ok, thinkcentre ok, box3 unreachable'* ]]
  rm "$FLEET_FIXTURES/fail-192.168.123.51"; touch "$FLEET_FIXTURES/notmux-192.168.122.51"
  run "$FLEET" doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *'FAIL  ssh agentvm@192.168.122.51 (agentvm-repos): no ssh, or no tmux there'* ]]
}

@test "doctor: fzf missing, or one without every(N), is named: the dashboard needs it" {
  mkdir -p "$BATS_TEST_TMPDIR/oldfzf"
  printf '#!/bin/sh\ncase "$*" in *--version*) echo "0.44.1 (abc)" ;; *every*) echo "unsupported key: every(1)" >&2; exit 2 ;; esac\n' > "$BATS_TEST_TMPDIR/oldfzf/fzf"
  chmod +x "$BATS_TEST_TMPDIR/oldfzf/fzf"
  PATH="$BATS_TEST_TMPDIR/oldfzf:$PATH" run "$FLEET" doctor
  [[ "$output" == *'FAIL  fzf 0.44.1 lacks every(N): the dashboard needs a newer one (0.74 has it)'* ]]
}

@test "doctor: all good exits 0 (D14)" {
  printf 'theo@nixos\ntheo@thinkcentre\n' > "$FLEET_HOSTS_FILE"
  run "$FLEET" doctor
  [ "$status" -eq 0 ]
  [[ "$output" != *FAIL* ]]
  [[ "$output" == *'ok    ssh theo@nixos'* ]]
  [[ "$output" == *'ok    fzf'* ]]
  [[ "$output" == *'ok    route to 192.168.123.51 via tailscale'* ]]
  [[ "$output" == *'ok    ssh agentvm@192.168.123.51 (agentvm-thinkrepos): tmux'* ]]
}

@test "doctor --local: every other host's guest through this one's, an unreachable one named with ssh's reason" {
  export AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos
  run "$FLEET" --local doctor
  [ "$status" -eq 1 ]
  [[ "$output" == *'ok    ssh agentvm@192.168.123.51 (agentvm-thinkrepos on thinkcentre) through agentvm-repos: tmux'* ]]
  [[ "$output" == *$'FAIL  ssh agentvm@192.168.124.51 (agentvm-box3 on box3) through agentvm-repos: no ssh, or no tmux there\n      ssh: connect to host 192.168.124.51 port 22: Connection timed out'* ]]
  grep -q 'nested 192.168.122.51 -> -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new agentvm@192.168.123.51 command -v tmux' "$FLEET_FIXTURES/ssh.log"
  # the guests' own trust missing: named too
  touch "$FLEET_FIXTURES/nonested-192.168.122.51"
  run "$FLEET" --local doctor
  [[ "$output" == *$'FAIL  ssh agentvm@192.168.123.51 (agentvm-thinkrepos on thinkcentre) through agentvm-repos: no ssh, or no tmux there\n      agentvm@x: Permission denied (publickey).'* ]]
}

@test "ssh: guests get accept-new, hosts don't; no -i by default" {
  "$FLEET" doctor || true
  grep -q 'StrictHostKeyChecking=accept-new agentvm@192.168.122.51 command -v tmux' "$FLEET_FIXTURES/ssh.log"
  ! grep -q 'accept-new theo@' "$FLEET_FIXTURES/ssh.log" || false
  ! grep -q -- ' -i ' "$FLEET_FIXTURES/ssh.log"
}

@test "ssh: discovery and the asks share a connection; the attach doesn't" {
  "$FLEET" up
  wait_log 'agentvm@192.168.122.51 .*att attach'
  grep -q "ControlMaster=auto -o ControlPath=$FLEET_STATE/ssh/%C -o ControlPersist=10m .* theo@nixos cat /etc/agentvm/projects.json" "$FLEET_FIXTURES/ssh.log"
  grep -q "ControlMaster=auto .* agentvm@192.168.122.51 out=" "$FLEET_FIXTURES/ssh.log"
  ! grep 'att attach' "$FLEET_FIXTURES/ssh.log" | grep -q ControlMaster || false
  [ "$(stat -c %a "$FLEET_STATE/ssh")" = 700 ]
}

@test "ssh: no shared connection with FLEET_SSH_MUX=0, or a socket path past 108 bytes" {
  FLEET_SSH_MUX=0 "$FLEET" ls
  ! grep -q ControlMaster "$FLEET_FIXTURES/ssh.log" || false
  FLEET_STATE=$BATS_TEST_TMPDIR/$(printf 'x%.0s' $(seq 80)) "$FLEET" ls
  ! grep -q ControlMaster "$FLEET_FIXTURES/ssh.log"
}

@test "discovery: reads the hosts at once, in the hosts file's order" {
  touch "$FLEET_FIXTURES/slow-nixos" "$FLEET_FIXTURES/slow-thinkcentre"
  start=$(date +%s)
  run "$FLEET" ls
  [ $(( $(date +%s) - start )) -lt 4 ]
  [ "$output" = $'nixos agentvm-repos 192.168.122.51\nthinkcentre agentvm-thinkrepos 192.168.123.51\nbox3 - -' ]
}

@test "ssh: AGENTVM_KEY is the guests' identity, in the guests' windows too" {
  export AGENTVM_KEY=/keys/agentvm
  "$FLEET" up
  wait_log 'agentvm@192.168.123.51 .*att attach'
  grep -q 'accept-new -i /keys/agentvm agentvm@192.168.123.51 .*att attach' "$FLEET_FIXTURES/ssh.log"
  ! grep -q -- '-i /keys/agentvm theo@' "$FLEET_FIXTURES/ssh.log"
}

@test "ssh --local: the host's agentvm key when it exists, in the guest's window too" {
  export AGENTVM_PROJECTS=$FLEET_FIXTURES/projects-nixos.json FLEET_HOSTNAME=nixos
  "$FLEET" --local doctor || true
  ! grep -q -- ' -i ' "$FLEET_FIXTURES/ssh.log" || false
  mkdir -p "$HOME/.agentvm/keys" && touch "$HOME/.agentvm/keys/id_ed25519"
  "$FLEET" --local up
  wait_log 'agentvm@192.168.122.51 .*att attach'
  grep -q -- "-i $HOME/.agentvm/keys/id_ed25519 agentvm@192.168.122.51 .*att attach" "$FLEET_FIXTURES/ssh.log"
}

@test "tmux.conf: resurrect's post-save hook drops fleet's sessions, its projects' too, from a save" {
  t -f "$ROOT/tmux/dot-config/tmux/tmux.conf" start-server \; show -gv @resurrect-hook-post-save-layout > "$BATS_TEST_TMPDIR/hook"
  save=$BATS_TEST_TMPDIR/tmux_resurrect_x.txt
  printf '%s\n' $'pane\tfleet\t1\t1\t:*\t1\tt\t:/\t1\tssh\t1\t0' $'pane\tfleet-nixos\t2\t0\t:-\t1\tt\t:/\t1\tssh\t1\t0' \
    $'pane\tfleet/nixed\t1\t1\t:*\t1\tt\t:/\t1\tssh\t1\t0' $'window\tfleet-nixos/nixed\t1\t:nixed\t1\t:*\tlay\t:' \
    $'pane\tmine\t1\t1\t:*\t1\tt\t:/\t1\tzsh\t1\t0' $'pane\tfleetwood\t1\t1\t:*\t1\tt\t:/\t1\tzsh\t1\t0' \
    $'window\tfleet\t1\t:overview\t1\t:*\ttiled\t:' $'window\tmine\t1\t:zsh\t1\t:*\tlay\t:' $'state\tfleet\tmine' > "$save"
  # As resurrect's execute_hook runs it: eval "$hook <quoted path>".
  eval "$(cat "$BATS_TEST_TMPDIR/hook") $(printf %q "$save")"
  run cut -f 1,2 "$save"
  [ "$output" = $'pane\tmine\npane\tfleetwood\nwindow\tmine\nstate\tfleet' ]
}

@test "guest.conf: loads clean on tmux's own keys, the mouse on, windows from 0, a closed session's client kept, the tabs ending in workmux's status" {
  run tmux -L "$FLEET_TMUX_SOCKET" -f "$ROOT/tmux/dot-config/tmux/guest.conf" new-session -d -s agents 'sleep 600'
  [ "$status" -eq 0 ] && [ -z "$output" ]
  [ "$(t show -gv prefix)" = C-b ]
  [ "$(t show -gv mouse)" = on ]
  [ "$(t show -gv base-index)" = 0 ]
  [ "$(t show -gv detach-on-destroy)" = previous ]
  [[ "$(t show -gv window-status-format)" == *'#{?@workmux_status, #{E:@tab_icon},} ' ]]
  [[ "$(t show -gv window-status-current-format)" == *'#{?@workmux_status, #{E:@tab_icon},} ' ]]
}

@test "guest.conf: prefix C-s is workmux's dashboard in a popup, prefix C-t its sidebar" {
  tmux -L "$FLEET_TMUX_SOCKET" -f "$ROOT/tmux/dot-config/tmux/guest.conf" new-session -d -s agents 'sleep 600'
  [[ "$(t list-keys -T prefix C-s)" == *display-popup*'workmux dashboard'* ]]
  [[ "$(t list-keys -T prefix C-t)" == *run-shell*'workmux sidebar'* ]]
}

@test "guest.conf: prefix H switches the client home, to the session named exactly agents" {
  tmux -L "$FLEET_TMUX_SOCKET" -f "$ROOT/tmux/dot-config/tmux/guest.conf" new-session -d -s agents-nixed 'sleep 600'
  t new-session -d -s agents 'sleep 600'
  [[ "$(t list-keys -T prefix H)" == *"switch-client -t =agents" ]]
}

@test "guest.conf: C-b w shows a window as its tab, then the task of the agent that started it" {
  local g=$'\uf418'
  tmux -u -L "$FLEET_TMUX_SOCKET" -f "$ROOT/tmux/dot-config/tmux/guest.conf" new-session -d -s agents -n "$g nixed-2" 'sleep 600'
  t select-pane -t agents:0 -T '✳ S1 guest latency'
  [ "$(t display-message -p -t agents:0 '#{E:@tree_window}')" = 'S1 guest latency' ]
  t set-option -w -t agents:0 @agent_parent_task 'Cross-host roadmap'
  [ "$(t display-message -p -t agents:0 '#{E:@tree_window}')" = 'S1 guest latency #[fg=#928374]↳ Cross-host roadmap#[default]' ]
  [[ "$(t list-keys -T prefix w)" == *choose-tree*'@tree_window'* ]]
}

@test "guest.conf: an agent's tab is its task, once its session has titled itself; no number" {
  g=$'\xef\x90\x98'   # U+F418 by its bytes, and tmux -u: neither follows the locale
  tmux -u -L "$FLEET_TMUX_SOCKET" -f "$ROOT/tmux/dot-config/tmux/guest.conf" new-session -d -s agents -n "$g selfhosted-2" 'sleep 600'
  t -u new-window -d -t agents: -n "$g ethaae" 'sleep 600'
  t -u new-window -d -t agents: -n "$g nixed-3" 'sleep 600'
  t -u new-window -d -t agents: -n "$g renai" 'sleep 600'
  t -u new-window -d -t agents: -n plain 'sleep 600'
  t -u select-pane -t agents:0 -T $'\xe2\x9c\xb3 voice-agent-guard-plan'                       # Claude's mark when idle
  t -u select-pane -t agents:1 -T $'\xe2\xa0\x90 Open source self-hosted voice assistants'    # a spinner frame
  t -u select-pane -t agents:2 -T $'\xe2\x9c\xb3 Claude Code'                                 # not titled yet
  t -u select-pane -t agents:4 -T 'Project status check'                                     # not an agent's
  fmt=$(t -u show -gv window-status-format) cur=$(t -u show -gv window-status-current-format)
  e=$'\xe2\x80\xa6'
  [ "$(t -u display -p -t agents:0 "$fmt")" = "#[fg=#d5c4a1] voice-agent-guard-pl$e " ]
  [ "$(t -u display -p -t agents:0 "$cur")" = '#[bg=#504945,fg=#fbf1c7,bold] voice-agent-guard-plan ' ]
  [ "$(t -u display -p -t agents:1 "$fmt")" = "#[fg=#d5c4a1] Open source self-hos$e " ]
  [ "$(t -u display -p -t agents:1 "$cur")" = "#[bg=#504945,fg=#fbf1c7,bold] Open source self-hosted voice assistants " ]
  [ "$(t -u display -p -t agents:2 "$fmt")" = '#[fg=#d5c4a1] nixed-3 ' ]
  [ "$(t -u display -p -t agents:3 "$fmt")" = '#[fg=#d5c4a1] renai ' ]      # no title: the host's name
  [ "$(t -u display -p -t agents:4 "$fmt")" = '#[fg=#d5c4a1] plain ' ]
  [ "$(t -u display -p -t agents:4 "$cur")" = '#[bg=#504945,fg=#fbf1c7,bold] plain ' ]
  [ "$(t -u display -p -t agents:0 '#W')" = "$g selfhosted-2" ]              # the window's name stays workmux's
}

@test "guest.conf: a tab draws workmux's status as a glyph of the font, in its colour; an unknown status as it is" {
  tmux -u -L "$FLEET_TMUX_SOCKET" -f "$ROOT/tmux/dot-config/tmux/guest.conf" new-session -d -s agents -n w 'sleep 600'
  fmt=$(t -u show -gv window-status-format) cur=$(t -u show -gv window-status-current-format)
  # by their bytes: the emoji, then U+F06A9, U+F0361, U+F0134
  while read -r emoji want; do
    t -u set -w -t agents:0 @workmux_status "$(printf "$emoji")"
    [ "$(t -u display -p -t agents:0 "$fmt")" = "#[fg=#d5c4a1] w $(printf "$want") " ]
    [ "$(t -u display -p -t agents:0 "$cur")" = "#[bg=#504945,fg=#fbf1c7,bold] w $(printf "$want") " ]
  done <<'EOF'
\xf0\x9f\xa4\x96 #[fg=#8ec07c]\xf3\xb0\x9a\xa9
\xf0\x9f\x92\xac #[fg=#fabd2f]\xf3\xb0\x8d\xa1
\xe2\x9c\x85 #[fg=#b8bb26]\xf3\xb0\x84\xb4
x x
EOF
}

@test "guest.conf: a project's session names it on the left; the right lists the projects with an agent waiting, across sessions" {
  tmux -u -L "$FLEET_TMUX_SOCKET" -f "$ROOT/tmux/dot-config/tmux/guest.conf" new-session -d -s agents -n dashboard 'sleep 600'
  t -u new-session -d -s agents-nixed -n a 'sleep 600'
  t -u new-window -d -t agents-nixed: -n b 'sleep 600'
  t -u new-session -d -s agents-selfhosted -n c 'sleep 600'
  t -u new-session -d -s agents-ethaae -n d 'sleep 600'
  left=$(t -u show -gv status-left) right=$(t -u show -gv status-right)
  [[ "$(t -u display -p -t agents-nixed:a "$left")" == *"#[default] #[fg=#83a598]#[bold]nixed#[default] #[fg=#928374]$(printf '\xe2\x94\x82')#[default] " ]]
  [[ "$(t -u display -p -t agents-nixed:a "$left")" != *'#[bg=#504945]'* ]]   # not the current tab's look
  [[ "$(t -u display -p -t agents:dashboard "$left")" == *'#[default] ' ]]
  [[ "$(t -u display -p -t agents:dashboard "$left")" != *'#[bold]'* ]]
  # nobody waiting: the date alone
  [[ "$(t -u display -p -t agents:dashboard "$right")" == '#[fg=#928374]'* ]]
  # by their bytes: 💬, 🤖, and the speech bubble's glyph U+F0361
  t -u set -w -t agents-nixed:a @workmux_status "$(printf '\xf0\x9f\x92\xac')"
  t -u set -w -t agents-nixed:b @workmux_status "$(printf '\xf0\x9f\x92\xac')"
  t -u set -w -t agents-selfhosted:c @workmux_status "$(printf '\xf0\x9f\x92\xac')"
  t -u set -w -t agents-ethaae:d @workmux_status "$(printf '\xf0\x9f\xa4\x96')"
  [[ "$(t -u display -p -t agents:dashboard "$right")" == "#[fg=#fabd2f]$(printf '\xf3\xb0\x8d\xa1') nixed selfhosted #[fg=#928374]"* ]]
}
