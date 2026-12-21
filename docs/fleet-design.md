# tmux fleet view: observing agent sessions across hosts

**Status:** approved by the user, 2026-11-05. **Repos touched:** `dotfiles` (slices 1–2), `nixed` (slice 3).
`agent-methodology` is consumed (its #298 added the `@@pane` line `claudes` reads). Since layout F (2026-12-17,
nixed's `docs/work/any-host.md` S2b, Clarification 31) the session tree spans every host: a dashboard, a window per
host's home, and a session per project with a window per host where it has agents. Since S2c (2026-12-20,
Clarification 32) the dashboard is an fzf list that lands on the agent picked, whatever its host; since 2026-12-21
(Clarification 33) the session is the dashboard and a window per host alone, the pick switching that window's own
client in the guest's tmux, and the dashboard is in titled columns. The laptop's own microVM is one of its
hosts since the same day (Clarification 35). Layout E (Clarifications 27 and
28) had a window per guest. Agent Deck, the supervisor and the inbox are gone. Clarifications 20–26 record layout C's
deck window, superseded.

**Who reads it:** the plan's author, each slice's implementer and reviewers, and the user, who approves the
decisions table.

**Problem.** Agent sessions run inside microVM guests (`agentvm-repos` on host `nixos`, `thinkrepos` on host
`thinkcentre`, more later), each under `dtach`, each guest with its own agent-methodology supervisor. The user
drives both hosts from an Arch laptop on the tailnet, and has no single place to see which agents are running,
which are stalled or blocked, or to jump into one. The host tmux config is also kept by hand in two copies
(this repo's `tmux` package and nixed's `programs.tmux`), which have already drifted (the OSC 52 commit is only
here).

**Decision.** This repo becomes the single source of the tmux config, with plugins (sessionx,
extrakto, yank, resurrect, continuum) and its own gruvbox theme, and gains a bash tool, `fleet`, that builds one tmux session on the
laptop: every host's agents in one session, a dashboard that lands on any agent and a window per host attaching that
host's guest's tmux (layout F, Clarifications 31 and 33). It discovers hosts' guests live from `/etc/agentvm/projects.json`,
and their agents from one guest's `methodology hosts --json`. The same tool runs on a host as `fleet --local`, from
that host's guest, for every host too. nixed stops carrying its own copy: home-manager links
`tmux.conf` and `fleet` to the host's `~/repos/dotfiles` checkout (the repo is private, so no flake input), and
generates a `plugins.tmux` that loads the plugins from `pkgs.tmuxPlugins`.

## Decisions taken

| # | Decision | Section | Acceptance check |
|---|---|---|---|
| 1 | One tmux config, `tmux/dot-config/tmux/tmux.conf`, shared by the laptop and the hosts; plugins are loaded from a separate per-platform `plugins.tmux` it sources, so `tmux.conf` names neither TPM nor a Nix path | *Where things live* | `grep -nE 'tpm\|/nix/store' tmux/dot-config/tmux/tmux.conf` prints nothing; `tmux -L t -f tmux/dot-config/tmux/tmux.conf start-server \; show -g @sessionx-bind` works on the laptop and on `nixos` after slice 3 |
| 2 | The laptop gets plugins through TPM, from `tmux/dot-config/tmux/plugins.tmux`: tmux-sessionx, extrakto, tmux-yank, tmux-resurrect, tmux-continuum | *Plugins, keys, theme* | On the laptop after stow + `prefix I`: `tmux list-keys \| grep -E 'sessionx\|extrakto'` shows both bindings, and `tmux show -g @continuum-save-interval` prints `15` |
| 3 | nixed drops `programs.tmux` (it writes its own `tmux.conf`, which would clash with the link): `tmux`, `jq`, `fzf` go in `home.packages`; `tmux.conf` and `fleet` are `mkOutOfStoreSymlink`s into `~/repos/dotfiles`; `plugins.tmux` is generated with one `run-shell` per plugin from `pkgs.tmuxPlugins` | *Where things live* | In the VM: `grep -n 'programs.tmux' modules/home.nix` prints nothing. On `nixos` after switch: `readlink ~/.config/tmux/tmux.conf` points into `~/repos/dotfiles`; `grep -c '^run-shell' ~/.config/tmux/plugins.tmux` prints `6`; `tmux list-keys \| grep -E 'sessionx\|extrakto'` shows both |
| 4 | `fleet` discovers hosts from `~/.config/fleet/hosts` and each host's guests from `ssh theo@<host> cat /etc/agentvm/projects.json`; `--local` reads this machine's file and no hosts list. Since layout F these are the guests asked (D15); the windows come from the answer | *Discovery* | bats: with a stub `ssh` serving two hosts' `projects.json`, `fleet ls` prints one line per guest with its host; with `--local` and `AGENTVM_PROJECTS=<fixture>`, only that file's guests |
| 5 | The sessions are one guest's `methodology hosts --json`, which gathers every host's `workmux status` (Clarification 31; before, each guest's own tmux alone, Clarification 28) | *Discovery* | bats: `"dashboard: every host, an unreachable one said so, then each project's agents with their host"` |
| 6 | Session `fleet` (`fleet-<host>` under `--local`): `dashboard`, then a window `<host>` per host (the laptop's own microVM last, D21), and nothing else: no session per project (Clarification 33; Clarification 31's `<fleet>/<project>` sessions are gone) | *Layout* | bats: `"up: a dashboard and a window per host; no session per project (Clarification 33)"` |
| 7 | A window attaches its guest session (`agents`, or `agents-<project>`): `ssh -t` to `tmux -u attach -t =<session>`, again at Enter or in 15 s after a detach, a dropped link or a host down; it closes when that session is gone there (Clarification 31) | *Layout* | bats: `"up: the windows attach each guest session over the guest's ssh, unshared, a host's home on its dashboard"`, `"attach: a guest session that ends there closes its window here"`, `"attach: a host down says so, keeps its window, and attaches again at Enter or once it answers"` |
| 8 | The dashboard asks again every `FLEET_REFRESH` s (15) or at `ctrl-r` (Enter before S2c, Clarification 32), and adds the windows the answer has and fleet lacks; it closes none. `fleet sync` stays an unknown command and `prefix F` unbound (Clarification 31; before, no sync at all, Clarification 27) | *Layout* | bats: `"sync: a host new in the answer gets its window at the next ask; an unreachable host's window stays"`, `"fleet sync, status and hint are unknown"` |
| 9 | One unreachable host or guest never fails `fleet up`: ssh runs with `BatchMode=yes`, `ConnectTimeout=5`, hosts in parallel; the down host still counts (its windows stay, and attach once it answers), and a window that can't attach says so and tries again (Clarifications 28, 31) | *Discovery* | bats: `"ls: one line per guest with its host, an unreachable host one '- -' line, not a failure (D4, D9)"`, `"attach: a host down says so, keeps its window, and attaches again at Enter or once it answers"`, `"sync: a host new in the answer gets its window at the next ask; an unreachable host's window stays"` |
| 10 | No hint: the status bar's right side is the date (Clarification 28) | — | bats: `"fleet sync, status and hint are unknown"` |
| 11 | Keys (prefix `C-a`, `C-a C-a` sends it, so the guest's tmux keeps `C-b`; nothing else rebound): `f` sessionx, `Tab` extrakto, `y` in copy mode tmux-yank; fleet binds none (a guest's window attaches; the guest's `C-b d` detaches) (Clarification 22) | *Plugins, keys, theme* | `tmux show -g prefix` prints `prefix C-a`; `tmux list-keys -T prefix` shows `C-a` as `send-prefix`, `f`, `Tab` bound as stated and `h j k l r c " %` unchanged |
| 12 | Theme: gruvbox, written in `tmux.conf` (no theme plugin); `pane-border-status top` naming a guest's window (`@fleet-guest`), else the pane's command and directory; the focused pane's border is blue. The guests' own tmux takes `guest.conf`, the same palette (Clarification 30) | *Plugins, keys, theme* | Early output (below); bats: `"guest.conf: loads clean on tmux's own keys, the mouse on, windows from 0, the tabs ending in workmux's anchor"` |
| 13 | resurrect leaves `ssh` out of restored processes (its default) and continuum auto-restores on the laptop only; `fleet` rebuilds a fleet session it finds without its server-lifetime marker `@fleet-booted-<session>` (a restore into a new server), and leaves one with the marker alone (Clarification 3) | *Plugins, keys, theme* | bats: with the marker unset, `fleet up` rebuilds the session (an older layout's project sessions gone) to the fresh layout and sets it; with it set, a window made by hand survives `fleet up`; `"up: an older fleet's session isn't rebuilt from inside it, or one of its projects', which would end the pane fleet runs in"`; `tmux show -g @continuum-restore` is `on` on the laptop and not `on` on `nixos` |
| 14 | `fleet doctor` checks each prerequisite (`tmux`, `jq`, `ssh`, fzf with its `every` event; ssh to each host, the tailnet route to each guest, ssh to each guest and `tmux` there) and names the one that fails, with ssh's own reason | *Discovery* | bats: `"doctor: names the guest whose ssh fails, with ssh's own reason, and one without tmux; exits 1 (D14)"`, `"doctor: all good exits 0 (D14)"`, `"doctor: fzf missing, or one without every(N), is named: …"` |
| 15 | A guest is asked `methodology hosts --json` (its own workmux's agents, when it has no host status file) and, by `claudes`, `--pick` and `methodology next`: the one that answered last first, then each of discovery's in turn (Clarification 31) | *Discovery* | bats: `"sync: the asker down, the next guest answers; the one that answered is asked first next time"`, `"sync: no guest answers: the session and its dashboard, which says so, and no other window"` |
| 16 | `claudes` on the laptop (`fleet claudes`): the pick in a guest, the start in the chosen guest's `/workspace/<repo>` under `AGENT_PLACED_FROM`, and this terminal switched to its host's window, the guest's tmux there on the pane `@@pane` names (as the dashboard's Enter, D20); `--unattended` shows nothing (Clarifications 31, 33). `--host laptop`: no pick, the laptop's own microVM through agentvm's `vmssh`, the guest's `claudes` in the cwd's folder under `/workspace`, in this terminal (Clarification 34) | *claudes* | bats: the `"claudes: …"` tests; `--host laptop` live: from the laptop, in a repo |
| 17 | `--local` spans every host: its own guest answers, and another host's guest is reached through it, by a nested ssh (Clarification 31) | *Discovery* | bats: `"up --local: … another host's guest through it"`, `"doctor --local: every other host's guest through this one's …"`, `"claudes --local: …"`; live: `fleet --local doctor` on each host |
| 18 | No grouped or linked session on a guest: workmux fails on a pane in two sessions (Clarification 31) | *Layout* | — |
| 19 | One guest with no other host behind it is attached straight, as before (Clarification 29) | *Layout* | bats: `"attach: the one guest of one host is attached from this terminal …"`, `"attach: one guest here but a pool of hosts behind it gets the session, which spans them"` |
| 20 | The dashboard is an fzf list, one line per agent of every reachable host (project, host, status in colour, task) in columns as wide as their widest cell under a line of titles, beneath a table of each host's state; no `·` separators. Typing filters, a preview shows the agent's last lines (`tmux capture-pane` on its guest), and Enter lands on it: this client on the host's window, and that window's own client in the guest's tmux (tagged by its attach) switched to the agent's window by its `pane_id`, the window made or its attach started again on the pane when that client isn't there. An agent gone or a host down since the last ask is said when picked, and the hosts asked again. Under `--local`, through the host's own guest (D17) (the user's calls, Clarifications 32 and 33) | *Dashboard* | bats: the `"dashboard: …"` tests, `"dashboard --local: …"`; live: from the laptop, an agent on each host picked and landed on |
| 21 | The laptop's own microVM is host `laptop`: a window after the hosts', its agents in the list and landed on like any host's, in the laptop's fleet alone (none under `--local`, none and no error without agentvm, smolvm or a machine). fleet asks smolvm whether it runs and starts it only at Enter in its window; it is asked beside the hosts, so off or slow it holds up neither `up` nor the dashboard (Clarification 35) | *The laptop's microVM* | bats: the `"laptop: …"` tests, `"attach script, the laptop's: …"`; live: `fleet doctor`, then `fleet` on the laptop, the VM off and on |
| 22 | `ctrl-n` on the dashboard starts a session: a repo from a list, then `auto`, a host, or `laptop`; the start as `claudes`', and this terminal lands on it. `auto` is the pick and never the laptop, which can be off; Esc at either list starts nothing (Clarification 36) | *Dashboard* | bats: the `"ctrl-n: …"` tests, `"claudes: a pick that chooses the laptop is refused: …"`; live: from the laptop, `auto` and `laptop` |

## Early output

The user's own fleet, on the laptop, layout E (agent-methodology's step 5 slice 6, its check): `fleet` started with
both hosts live, a window per guest attached to its `agents` session, on its dashboard, in the guests' gruvbox. The
user judges whether it answers "what is running, what needs me" at a glance. (Layouts A to D asked the same of
fleet's own overview; Clarifications 20, 27.) Slice 1 has its own smaller sample: the restyled bar and borders on
the laptop.

## Where things live

**dotfiles**, `tmux` package (stowed on the laptop):

- `dot-config/tmux/tmux.conf`: today's settings, the theme, the keys, and `source-file -q
  ~/.config/tmux/plugins.tmux` last.
- `dot-config/tmux/plugins.tmux`: laptop only: `set -g @plugin …` for TPM and the six plugins, their options,
  `run ~/.config/tmux/plugins/tpm/tpm`.
- `dot-local/bin/fleet`: the tool.
- `dot-config/fleet/hosts`: one host per line, `nixos` and `thinkcentre`.
- `tests/fleet.bats` and `tests/fixtures/`: not stowed (outside the package).
- `README.md`: the Arch setup: `pacman -S tmux jq fzf xclip bats`, clone TPM, stow `tmux`, `tailscale up
  --accept-routes`, the guest-key `~/.ssh/config` stanzas, `fleet doctor`.

**nixed** (slice 3):

- `modules/home.nix`: `programs.tmux` goes, since it generates `tmux.conf` itself and would collide with the link;
  `tmux`, `jq` and `fzf` go in `home.packages`. `xdg.configFile."tmux/tmux.conf".source` and
  `home.file.".local/bin/fleet".source` are `config.lib.file.mkOutOfStoreSymlink "/home/theo/repos/dotfiles/…"`.
  Its agent-deck lines (links to the `agent-deck` package, its install) went with agent-methodology's step 5 slice 5
  (nixed#44; Clarification 27).
  `xdg.configFile."tmux/plugins.tmux".text` sets the plugins' options (continuum's restore off) and has one
  `run-shell` per plugin, from `pkgs.tmuxPlugins.{tmux-sessionx,extrakto,yank,resurrect,continuum}`
  (attribute names and each plugin's `.tmux` entry path checked against nixpkgs in the plan).
- `docs/guides/tmux.md`: becomes a short host note pointing here for keys and `fleet`.
- `docs/guides/host-operations.md`, new-machine setup: clone dotfiles into `~/repos`.

Why symlinks, not a flake input: dotfiles is private, and a `nixos-rebuild` as root would need a GitHub token
to fetch it. A link to the checkout the host already has needs none, takes edits without a rebuild, and is the
same kind of hand-checked host path as nixed's `repoRoot`. The cost: a host without `~/repos/dotfiles` gets
dangling `tmux.conf` and `fleet` links, which the guide's setup step checks with `readlink -e` (`fleet doctor`
can't: it dangles too).

## Discovery

For each host in `~/.config/fleet/hosts` (or, under `--local`, this machine alone, from
`/etc/agentvm/projects.json` directly): read its `projects.json` (guest name, IP). Those are the guests fleet asks
`methodology hosts --json` (agent-methodology's `hosts.py`): the one that answered last first (`<state>/asker`), so
discovery runs only when it doesn't, then each in turn. The answer lists every host's pool guest (`host`, `guest`,
`ip`), whether it answered, its memory, pressure and load, and its agents (workmux's, each with its tmux `session`);
a host the answering guest couldn't reach is `ok: false` with its `error`. A guest with no host status file (one
host) answers its own workmux's agents, as that one host. The windows come from the answer (D15, Clarification 31).

Under `--local` the one guest asked is this host's own, and another host's guest is reached through it: `ssh -t` to
the own guest running `ssh -t` to the other (`BatchMode`, `ConnectTimeout=5`, `accept-new`, the guest's own key).
A host trusts only its own guests, and the guests trust each other (nixed's S2); a ProxyJump would offer the other
guest the host's key, which it doesn't trust (D17).

All ssh calls: `-o BatchMode=yes -o ConnectTimeout=5`. Hosts are read in parallel, joined in the hosts file's order.
The hosts' `projects.json` reads share one ssh connection per destination (`ControlMaster=auto`,
`ControlPath=<state>/ssh/%C`, `ControlPersist` `FLEET_SSH_PERSIST`, 10m), so a window looking its guest up again pays no
handshake; the attach never does, so a master's end can't take it with it. `FLEET_SSH_MUX=0` turns it off, as does a
state path too long for the 108-byte socket path. The asks share them too. State lives in
`${XDG_RUNTIME_DIR:-/tmp}/fleet-$UID/`: `ssh/`, the shared connections, and per session `<session>/`: `asker`, the
guest that answered last, `answer`, `up`'s answer for the dashboard's first pass, and the sync's lock. The laptop reaches guests directly over the tailnet routes each
host advertises; on a host, over its own bridge.

Guest ssh also adds `-o StrictHostKeyChecking=accept-new`, and `-i "$AGENTVM_KEY"` when that is set, else, under
`--local`, `-i ~/.agentvm/keys/id_ed25519` when it exists (the host's own agentvm key); never `IdentitiesOnly`.
On the laptop the key comes from `~/.ssh/config`: one stanza per guest subnet (`192.168.122.*` nixos,
`192.168.123.*` thinkcentre) naming `User agentvm` and a copy of that host's key; `fleet doctor` shows ssh's own
error for a guest it can't reach (Clarification 5). Every ssh to a guest is fleet's own, the guests' windows included,
so a host needs no `~/.ssh/config` block (deck's own ssh did, Clarification 24).

## Layout

Session `fleet`, or `fleet-<host>` under `--local`, built by `fleet` (or `fleet up`) and marked
`@fleet-booted-<session>` = `f3` (`f` named a host's window `home · <host>`, `f2` had a session per project); a session
without that value (resurrect's, or an older fleet's) is killed with any `<session>/<project>` sessions an older layout
made and rebuilt, but not by a `fleet` run inside one of them, which would die with it: that one says so and exits 1.
A session with it is left as it is.

Its windows: `dashboard` first, then a window named for each host of the answer (`nixos`, `thinkcentre`), in its order,
and nothing else (Clarification 33). Each carries `@fleet-target` (its host, how fleet finds it) and `@fleet-guest`
(its name, on the pane border). Its pane runs `fleet _attach <host> <ip> <via> [pane]`: `ssh -t` to the host's guest
and the attach script there, which attaches its tmux on the home session `agents` (its workmux dashboard first, as
layout E made it), or on the pane named, in whichever session it is. The attach tags its client: server option
`@fleet-client-<key>` = `<client_name> <client_pid>`, `<key>` this machine and fleet session (`laptop-fleet`,
`nixos-fleet-nixos`), which the dashboard's pick switches (*Dashboard*). There `C-b` is the guest's tmux, whose
sessions (`agents` and `agents-<project>`, agent-methodology#285) `C-b s` and `C-b w` move between. When the attach ends
(a detach, a dropped link, a host down) the pane says so and attaches again at Enter or in 15 s. The dashboard asks
again every `FLEET_REFRESH` s and at `ctrl-r` (*Dashboard*), lists the answer, and adds any window it lacks (D8): it
closes none, so a host that doesn't answer keeps its window, and a window closed by hand comes back at the next ask.
Its first pass draws the answer `up` just synced, so a start asks once.

No grouped session on the guest (D18): workmux's status fails on a pane listed in two sessions (Clarification 31). One
client per host here, moved between the guest's sessions by the pick.

## Dashboard

The `dashboard` window runs `fleet _dashboard`: fzf (0.74 or newer, for `every(N)`) over a list fleet writes in the
session's state directory (`list`, `header`, `msg`), from the last answer of `methodology hosts --json`.

- **A line per agent** of every host that answered (`ok` not false), each with a `pane_id`: hidden fields host, guest
  IP, the guest to go through (`-`, or under `--local` the own guest for another host's, D17), guest session and pane
  (fzf's `{1}` to `{5}`), then what shows: project (`(home)` for the `agents` session), host, status in colour
  (working yellow, waiting bold red, done green) and task, each column as wide as its widest cell and three spaces
  more. Sorted by guest session, then host order. `--track --id-nth=1,5` keeps the cursor on its agent (host and
  pane) across reloads. The list's first line is the columns' titles (`PROJECT HOST STATUS TASK`, bold), fzf's
  `--header-lines=1`, so it stays over the agents as they filter and scroll.
- **The header:** the asking guest and the time, a table of each host's state (`HOST STATE FREE PSI LOAD/CPU AGENTS`,
  or `unreachable: <why>`), what the last pick did, and the keys; columns, not `·` (Clarification 33).
- **Asked again** every `FLEET_REFRESH` s (`every(N)`) and at `ctrl-r`, both as `bg-transform`, so the ask (ssh,
  seconds) never blocks the cursor or the typing: `fleet _ask` asks, syncs the windows (D8), writes the list, and
  answers fzf with `reload-sync` of the file and the header again. A tick forgets what the last pick said. Its first
  list is `up`'s answer (`answer`), so a start asks once.
- **The preview,** `fleet _preview`: `tmux capture-pane -p -e -t <pane>` on the agent's guest over the shared
  connection, without the blank lines below the last written one, its foot when the preview is shorter.
- **Enter,** `fleet _jump` (fzf's `transform`), through `land` (which `claudes` shares): on the guest, `tmux display
  -p -t <pane> '#{session_name}'` (none: exit 3, gone), `tmux select-window -t <pane>`, then the client tagged
  `@fleet-client-<key>`, when it is still attached (name and pid), `switch-client -c <it> -t <pane>`, else exit 4.
  Here this client goes to the host's window. On 4 (the window's attach not up yet, or from before the tag) the
  window's attach is started again on the pane (`respawn-pane`), and a window missing is made with its first attach
  on it (`attach_script`'s `p`), since the attach otherwise opens on the guest's own dashboard, undoing the pick. A
  failure is said in the header, by ssh's exit: 255, the host (or the guest between) doesn't answer; else the agent is
  gone since the last ask. Then the hosts are asked again.
- **`ctrl-n`,** `fleet _new` (fzf's `execute`, in the dashboard's pane): a list of repos (`_repos`: this machine's main
  checkouts in `~/repos` and its folders at once, then those only a reachable host's guest has, as they answer), then of
  places (`_places`: `auto`, then each host of the last answer with its state, from the state directory's `places`).
  `auto` runs `fleet claudes --repo R`, a host adds `--host H`, `laptop` is `fleet _claudes-laptop R`: its microVM
  started when it is off (the person named it), then `methodology next` in the checkout's folder under `/workspace`,
  over ssh, as on a host. All of them end in `start_in`, which lands on the pane the start names. A failed start stays on
  the screen until Enter.
- `Esc` clears the filter; `C-c` ends fzf, which starts again on the list as it is.

The dashboard is these functions alone (`dash_write`, `dash_places`, `_new`, `_header`, `_ask`, `_show`, `_preview`, `_jump`,
`_dashboard`), so another one (workmux's, Clarification 32) can replace them without touching the tree.

## The laptop's microVM

agentvm's SmolVM guest on the laptop, `/workspace` its `~/repos`, as host `laptop` (D21). It is in no
pool, and the laptop's fleet asks it itself and adds it to the hosts' answer (`hosts_json`: `pool_json`, then
`laptop_entry`'s, run at the same time), in place of the one the hosts may name there (below).

- **Found, not started** (`laptop_find`): `smolvm machine ls --json` names the machine and its state; the machine is
  `agentvm-<basename of ~/repos>`, else the only `agentvm-*`. agentvm's own wrappers aren't asked: `vmssh`, `vmagents`
  and `vmstart` start a stopped machine. Its folder is `vmssh`'s on `PATH`, else `agentvm` in `~/repos` or a folder of it.
- **Reached over its sshd,** which agentvm forwards to a port of `localhost` it derives from the machine's name
  (`_agentvm_ssh_port`, read from its `lib/agentvm-run.sh`). The address `localhost:<port>` stands where a host's guest
  has its IP, and `gssh` gives it smolvm's key, no kept host key and a login shell (the guest's `PATH` and
  `AGENT_METHODOLOGY_REPO`), so the list, preview, pick and attach are a host's. An ask is cut off at 10 s.
- **Its agents** are its own workmux's: with no host status file, `methodology hosts --json` has no JSON to give. Its
  memory, pressure and load in the table are the laptop's.
- **Off** (any state but running): `ok: false`, `off: true` in the answer; the table and the window say so. The window
  (`laptop_window`) looks again every 15 s and starts the machine at Enter alone, through `vmssh -c true`, whose steps a
  guest needs after a boot (DNS, the agents' logins, sshd). Enter also does that when the VM runs and its ssh is silent.
- **After a boot** its guest has no tmux server, having no boot unit: the attach script brings the last one's sessions
  back (`boot-resume.sh --no-server`, as `vmagents`) when that attach came of an Enter, not on the window's own retry.
- **From a host** (`fleet --local`) it is a peer of the hosts' (Clarification 37): the hosts' answer names it, with
  `peer` and a `port`, and `pool_json` makes its address `<ip>:<port>`. `gssh` then goes through this host's guest with
  that port and a login shell. Off is said as the answer says it ("off or asleep"), no fault to `doctor`; its window
  attaches again when it is back, and starts nothing.
- With no pool guest answering, its part stands alone and the header says no guest answered (`pool: false`).

## claudes

`claudes` (`tmux/dot-local/bin/claudes`) runs `fleet claudes`: a person's start, placed. The repo is `--repo R`,
else the main checkout's folder of the git checkout the cwd is in (a worktree's too; the laptop's clones sit under
`~/repos/personal`, so a folder of `~/repos` alone named `personal`), else the folder under `FLEET_REPOS` (`~/repos`)
the cwd is in.
1. The pick, on the guest asked first (D15): `methodology hosts --pick --repo R [--origin <its clone's>] [--host H]
   --json`. With no clone there, the origin is this machine's checkout's (the cwd's, else the one under `FLEET_REPOS`;
   never a local path or a URL with a password or token), so a repo no guest has can start (2026-12-21: `claudes` in the laptop's
   dwm found no host). An error ends it, said; no host chosen (one host) is the guest asked.
2. The start, in the chosen guest: `cd <its checkout> && AGENT_PLACED_FROM=<this machine> methodology next <the rest>`,
   its output shown but for the `@@` lines. When the pick names an origin (`.origin`), or the host chosen has no clone (this
   machine's origin then; with none, it ends here, said), it
   takes the folder `methodology clones --checkout R <origin>` prints: the chosen guest's checkout, `/workspace/R` or, as
   the laptop keeps its own, one a folder down, cloned when it has none, and fetched; else it is `/workspace/R`. So the start is the forge's current state (nixed's any-host S3, agent-methodology#299). A placed start shows nothing there (agent-methodology's `show`); an
   attended one prints `@@pane <id>` once its pane is known (agent-methodology#298).
3. With a pane: `tmux select-window -t <pane>` on the guest (its session's current window becomes the agent's), then
   the window of that guest session made if missing, and this terminal switched to it (inside tmux) or attached.
   `--unattended`, or no pane named (a guest that predates #298, or a slow start): nothing switched; the dashboard
   lists it.

## Hint

None since layout E: `status-right` is the date (Clarification 28).

## Plugins, keys, theme

| Plugin | Why | Key / option |
|---|---|---|
| tmux-sessionx | fuzzy jump to any session/window with preview | `prefix f` (not its default `O`) |
| extrakto | pick hashes, paths, URLs, `#PR` from agent output | `prefix Tab` (its default) |
| tmux-yank | copy mode to the system clipboard on the laptop | `y` in copy mode; hosts keep OSC 52 (`set-clipboard on`) |
| tmux-resurrect | restore the user's own windows after a laptop reboot | `@resurrect-processes` without `ssh`; `@resurrect-hook-post-save-layout` drops `fleet`, `fleet-*` and `fleet/*` from each save (Clarification 6) |
| tmux-continuum | save every 15 min; auto-restore on the laptop only | `@continuum-restore on` in the laptop's `plugins.tmux` only |

Theme: gruvbox dark, set in `tmux.conf` itself, so the status line stays fleet's and the laptop and the hosts look
the same. `pane-border-status top`; the format names a guest's window (`@fleet-guest`), and shows any other pane's
command and directory (Clarification 4). The focused pane's border is blue. The guests' own tmux takes `guest.conf`,
the same palette on tmux's own keys (Clarification 30).

## Contract consumed

Each host's `/etc/agentvm/projects.json` (`vmName`, `ip`); on each guest, a tmux session `agents` and one per project,
`agents-<project>` (agent-methodology's window mode on workmux, its #285), and agent-methodology's `methodology hosts
--json` (each agent's `pane_id` and `session`), `methodology hosts --pick --json`, and `methodology next` under `AGENT_PLACED_FROM` with its `@@pane` line
(#295, #298); nixed's host status files behind them (its S2).

## Testing

- **dotfiles, every slice:** `bash -n` and `shellcheck` on `fleet`; `bats tests/fleet.bats`, which runs against a
  private tmux server (`tmux -L fleet-test`, killed in teardown) with a stub `ssh` first on `PATH` that answers
  from `tests/fixtures/` by host or IP and command. The checks in the decisions table are its cases.
- **Laptop, manual:** `fleet doctor` passes; `fleet` has the dashboard and a window per host, nothing else (`C-a w`);
  `claudes --repo <r> "<prompt>"` switches to the new agent's host window, on the agent (Clarification 31); an
  agent of each host picked on the dashboard lands on it, and `fleet --local`'s does the same on a host (D20);
  `fleet --local doctor` on each host reaches every other host's guest.
- **nixed (slice 3):** its *Setup* check in the VM; on the host, `nixos-rebuild build`, then after the user's
  switch, decision 3's check and `fleet --local` on `nixos`.

## Slices

1. **dotfiles: config and plugins.** `tmux.conf` restructured (decision 1), `plugins.tmux` with TPM (2), keys
   (11, minus `F`), theme (12), resurrect/continuum (13's options), README. Early output: the restyled laptop
   session.
2. **dotfiles: `fleet`.** Discovery, layout, sync, hint, doctor, `--local` (4–10, 13's re-adopt, 14, 15),
   `prefix F`, `fleet/hosts`, bats suite. Early output: the user's fleet (above).
3. **nixed: hosts use dotfiles.** `programs.tmux` replaced by links and Nix plugins (3), guide updates. Needs the user's
   `nixos-rebuild switch` on both hosts; `~/repos/dotfiles` cloned on `thinkcentre` first.

## Out of scope, and follow-ups

- None open.

## Clarifications

1. **Pane title is `@fleet-title`, not `pane_title`** (decision 7) — `superseded by 20`. An agent CLI sets the terminal
   title itself, which overwrites `pane_title`; the border reads the tmux user option `@fleet-title` instead.
2. **Hint check string** (decision 10) — `folded`. The bats fixtures have, on `nixos`, two plain live rows (one
   under dtach, one in a person's terminal), one stalled and one blocked, plus a new attachable live row added
   after `up`; on `thinkcentre` one live row. That gives `nixos 3▶ 2⚠ · thinkcentre 1▶ 0⚠ · ↻1`.
3. **Restore rebuilds instead of replacing tagged panes** (decision 13) — `folded`. resurrect does not save tmux
   user options, so a restored pane is untagged and decision 8 would leave it alone forever. A global
   `@fleet-booted-<session>` set by `fleet up` lives only as long as the tmux server, so its absence on an
   existing fleet session means a restore; `fleet up` then kills and rebuilds that session. Windows of the user's
   own belong in other sessions.
4. **The accent is on the border title, not a per-pane border style** (decision 12) — `folded`. Adjacent panes share
   a border line, so a per-pane `pane-border-style` cannot mark one pane; `pane-border-format` colours the title
   of panes with `@fleet-entry` instead, which needs no per-pane setting from `fleet`.
5. **Guests are reached with their host's agentvm key** (decisions 4, 9, 14) — `folded`. Guests trust only the
   per-host key `~/.agentvm/keys/id_ed25519` and their host keys are in no `known_hosts`, so plain `BatchMode`
   ssh to a guest IP was refused. Guest ssh adds `StrictHostKeyChecking=accept-new` and an identity
   (`AGENTVM_KEY`, else the host's own under `--local`), never `IdentitiesOnly`, so the laptop's
   `~/.ssh/config` stanzas per guest subnet supply the key there. Rewritten in *Discovery*.
6. **resurrect saves leave fleet's sessions out** (decision 13) — `folded`. A restore adds panes into sessions
   that already exist, so one after `fleet` started its session left untagged shells and duplicate
   `<host>·<repo>` windows in it. `tmux.conf` sets `@resurrect-hook-post-save-layout` to a `sed` that deletes the
   `pane` and `window` lines of sessions `fleet` and `fleet-*` from the save file (resurrect appends the file's
   path; field 2 is the session). Rewritten in *Sync* and *Plugins, keys, theme*.
7. **A pane follows its socket across hops** (decisions 7, 8) — `superseded by 20`. Keyed by entry alone, a sync after a hop
   (new entry, same dtach) added a second pane on the same socket and left the old one attached forever. Panes now
   carry `@fleet-sock`; sync retags a live pane whose entry is gone onto the live entry on its socket, and the hint
   counts a socket with a pane as paned. Panes made before this change have no `@fleet-sock`, so each gets one
   duplicate on its first hop. Rewritten in *Layout* and *Sync*.
8. **Titles lead with a state icon** (decision 7) — `superseded by 10`. Asked by the user (2026-11-05) to make a pane's state
   readable at a glance: one icon per `live` value (🟢 alive, ⏳ waiting, 🟡 stalled, ✋ blocked, 🔴 dead, ⚫ ended,
   ✅ done, 👻 gone, none for `-`/`?`), each a single default-wide code point, since a VS16 emoji (`⚠️`, `⏹️`)
   misaligns tmux borders. agent-methodology's `status.sh` table uses the same icons. Sync now also retitles a pane
   whose entry is still attachable, so its icon follows `live` instead of keeping the one it was made with.
   Rewritten in decision 7. Superseded by Clarification 10.
9. **An ended pane closes; a socket has one pane** (decisions 7, 8) — `superseded by 20`. Reported by the user (2026-11-05):
   two live `impl/machine-3` panes on `agentvm-thinkrepos`, scrolling together, and a `session ended; prefix F
   syncs` pane that a sync left in place. The first was clarification 7's duplicate: the pane predated
   `@fleet-sock` and the chain hopped twice (a move, then a hand-off), and sync, keyed by entry, never closed the
   old live pane, whose stale `alive` title kept it looking current. Sync now reads a missing `@fleet-sock` from
   the pane's start command and closes a second live pane on one socket. The second was decision 8 as written: an
   ended pane whose entry was blocked or stopped stayed, retitled, until its row went away, which for a `dead` or
   `done` row can take days; it now closes, the overview still showing the state. `prefix F` had shown nothing at
   the end, so a sync that changed nothing (status.sh can take 13 s on a guest with many blocked rows) looked like
   none ran; it now shows the line `sync` prints. Rewritten in decision 8 and *Sync*.
10. **herdr-style glyphs, a gruvbox theme, no `·` in tabs** (decisions 6, 7, 10, 12) — `folded`, its pane tags and window colours superseded by 20. Asked by the user
   (2026-11-05): a gruvbox theme, better pane titles, no `·` divider in tab names, and icons like herdr's. herdr
   draws state as one narrow Unicode glyph (`●○◐✓×`) coloured by its theme, not as emoji or Nerd Font icons, so it
   needs no font change; Clarification 8's emoji were double-width and fixed-colour. fleet now tags each agent pane
   with a glyph, a gruvbox colour, its branch and live value (the guest dropped: the window already names host and
   repo), and `tmux.conf` draws them; windows are named for the repo alone and carry the host as `@fleet-host` and
   a colour (`@fleet-host-colour`: tmux resolves a pane option before a window one, so it cannot share
   `@fleet-colour`), which tabs and the hint use instead of `<host>·`. catppuccin is dropped for a gruvbox palette
   in `tmux.conf`, matching nvim and doom. agent-methodology's `status.sh` table (its PR #71) is to take the same
   glyphs. Rewritten in decisions 6, 7, 10, 12, *Layout*, *Hint* and *Plugins, keys, theme*.
11. **Emoji back, overview borders, an update that reaches running fleets** (decisions 6, 7, 8, 12) — `superseded by 20`.
   Reported by the user (2026-11-05) after updating the laptop: "it looks wrong", no glyphs, an agent window's
   panes with no titles, and the overview's titles unchanged. Reproduced in the VM by starting the pre-10 fleet with
   catppuccin, then `source-file` of the new config (their `prefix r`) and screenshots of real alacritty: the panes
   still carried the old tags, which the new border format drew as nothing; sync renamed a `<host>·<repo>` tab only
   when it added a pane there; the overview panes and the hint loop kept running the old fleet's code (a pull
   changes the file, not a running process), so the old `== guest` headers and `2▶ 2⚠` hint stayed. Now: the border
   falls back to the entry, a sync renames every such tab, respawns old overview panes and replaces an old hint
   loop, and the hint loop calls the fleet on disk. Overview borders take the herdr look (guest in its host's
   colour, host, `●N ◆M`, ip and time; the `==` header is gone). The user then chose the emoji over the glyphs
   ("let's use your original approach, i could even change terminal to make it look better"), as
   agent-methodology's `status.sh` table now does; the hint keeps `●`/`◆`. Truecolor was a suspect too: tmux 3.8
   with a current alacritty finds it by asking the terminal, and `terminal-features ",alacritty*:RGB"` covers an
   older pair. Then (same day) the user found no sign of which host an agent pane runs on, and a gap in the
   agent-methodology border, which was its `?` branch: the border now ends with the host in its colour and leaves
   a `?` branch out (`@fleet-branch` keeps it, decision 15). And the emoji showed without colour on the laptop:
   colour emoji come from the font, which fontconfig's fallback picks, not tmux. The user chose the glyphs again
   (tmux colours them, any font), so the emoji above lasted one day. Rewritten in decisions 6, 7, 8, 12, *Layout*, *Sync*
   and *Plugins, keys, theme*.
12. **Discover skips the forge** (decision 5) — `folded`. Reported by the user (2026-11-05): prefix F was slow.
   `status.sh --json` spent most of its time on forge calls one after another (13 s in all on agentvm-repos);
   agent-methodology #72 runs them at once and adds `--no-forge`, which discover now passes (the user: "let's do
   both"; a cache was rejected, it would show stale data). An older `status.sh` reads only its first argument, so
   `--json` stays first. Rewritten in decision 5 and *Discovery*.

13. **Overview rows in colour** (decision 6) — `superseded by 20`. Reported by the user (2026-11-06): "still no colors on the
   status from the fleet tmux session, i can see the glyphs not colors". `status.sh` colours only on a tty, and over
   `ssh … bash -s` its stdout is a pipe. fleet now colours the table itself (`colour_table`, from `live_look`'s
   colours, so the pane borders and the rows can't disagree): each row by its leading glyph, the header bold, the
   rule and the supervisor line grey, anything already coloured or not a table row as is. Forcing colour in
   `status.sh` over ssh was rejected: it would need an agent-methodology change and still use the basic ANSI colours,
   not fleet's gruvbox ones. The overview pane's version goes to 3, so a sync restarts the panes an older fleet
   started.

14. **The pane that ran `claudes -d` becomes its pane** (decision 8) — `superseded by 20`. Asked by the user (2026-11-06):
   after opening a pane, ssh-ing into a guest and running `claudes -d`, prefix F added the session's pane beside it,
   and the first pane had to be closed by hand. `claudes -d` now attaches in its own terminal once it has started the
   chain under `dtach` (nixed, agentvm), and prefix F passes its pane (`-p "#{pane_id}"`): a plain shell pane of the
   fleet session ssh'd into a guest is respawned as fleet's attach to that guest's newest attended session with no
   pane, so a later sync adds no second pane on its socket. Attended only: the supervisor's unattended sessions get
   their own panes, as before. A guest-side signal to the laptop's tmux, with no prefix F at all, was rejected: the
   guest can't reach it, a terminal title is overwritten by Claude Code, and ssh's source port need not survive the
   tailnet's NAT.

15. **Each guest's resources beside its status** (decision 6) — `folded`, its one btop per guest superseded by 20 (the first guest's only). Asked by the user (2026-11-06): "a nice
   bashtop or htop to the overview pane on the right side of the status … an overview of the resources, VM exhausted
   or not, by checking CPU, RAM, disk". Each overview pane gets a second pane to its right (`@fleet-res-guest`)
   running btop over ssh with only its cpu and mem boxes (mem holds the disks): btop's four boxes need 80x24, more
   than a pane beside a status table has (checked by rendering it: "Terminal size too small" at 79x23), and those two
   fit down to 70x20. Rendered at 200 columns, the status table runs to 110, so the resources pane is 72 wide and the
   status gets the rest (half each on a window too narrow for that). One row per guest, built with
   break-pane/even-vertical/join-pane: tiled pairs them only for two guests, and tmux 3.8 changed the layout
   string's format. Sync adds them to a fleet from before them; a guest with no btop gets htop.

16. **Panes follow hops between syncs** (decisions 8, 10) — `superseded by 20`. Reported by the user (2026-11-06): "when a pane
   hops then the pane on the tmux isn't updated and we have to manually do refresh again; panes should be updated
   to each hop when a session closes and is handed over, whether due to ctx or limit or whatever." A hop under one
   `chain.sh` (a hand-off, a usage-limit account move) is a new entry on the same dtach, so the attach went on but
   its border kept the old entry's tags until a sync; a hop or resume with a dtach of its own ended the attach, and
   the next sync closed that pane and added the successor's elsewhere. The hint loop's tick now follows both in place
   (*Hint*), and a sync does the same first (*Sync* step 3). This narrows the rejected auto-sync, not reverses it:
   nothing appears, closes or moves, and a respawned pane is one whose attach had already ended, so no typing goes
   astray. The successor link is `status.sh --json`'s `prev`, already there (agent-methodology #86), so that repo
   needs no change.

17. **Each session in a window of its own** (decision 6) — `superseded by 20`. Asked by the user (2026-11-06): "open another PR
   to have each session on a window and not split panes within one". A repo's window tiled every session in it, each
   pane smaller with every session added, until tmux refused the split. Sync now opens a window per attachable
   session, named for its repo and tagged with its host as before, right after that host's last window for the repo,
   so the tabs still group by host and repo; and it breaks an older fleet's tiled window apart (`break-pane`, the
   attaches going on, a hand-opened shell staying), so a `git pull` and one prefix F reach a running fleet. The
   pane cap of the follow-up *Caps* is moot; its window cap stays a follow-up. Rewritten in decision 6, *Layout* and
   *Sync* step 2.
18. **A window says what its session works on** (decision 6) — `superseded by 20`. Asked by the user (2026-11-07): a fleet
   window's title should say what its session works on, not only its repo; every agent-methodology window read
   `agent-methodology`, the branch only on the pane border. Windows are now named `<repo>/<branch>`, the branch's
   last `/`-part (`change/accounts-view-2` gives `agent-methodology/accounts-view-2`), at most 24 characters, and
   renamed on every sync and tick when the branch changes, a hop's or the worktree's (agent-methodology's
   `status.sh` follows a session that moved worktrees, branch `change/status-follow-hop-worktree`). `/`, not `·`:
   Clarification 10 dropped `·` from tabs, and `<host>·<repo>` is the old name the migration renames. With the name
   no longer the repo, a window carries `@fleet-repo`, which groups a repo's windows, and `@fleet-name`, the name
   fleet gave it, so one a person renamed is left alone. Rewritten in decision 6, *Layout* and *Sync* step 2.
19. **Layout C's overview and hint** (decisions 6, 10) — `folded`, its window name `overview2` superseded by 20. agent-methodology's Agent Deck adoption (its
   #127, D20; slice 0, dotfiles PR #6) adds layout C beside fleet's own windows: window `deck` (Agent Deck's TUI,
   the guests as its remotes) and `overview2` (each guest's open inbox items, read from the item files, which carry
   `continue`, unlike INBOX.md's lines). Discovery's probe reads the inbox in the same ssh (mode `inbox-json`), so
   the hint gains `✉I` per host from it; live and asking come from a row's `activity` once status.sh reports deck's,
   the old rules until then; the overview borders' `●N ◆M` count the same way. Rewritten in decisions 6 and 10
   (their checks gain `overview2|` and `✉1`), *Layout* and *Hint*.
20. **Layout C whole: the session windows and sync go** (decisions 6, 7, 8, 10, 11, 12, 14, 15) — `folded`.
   agent-methodology's Agent Deck adoption (D20, slice 3b) makes deck's TUI the place to attach a session, so fleet's
   own session machinery goes: the per-session windows and their panes, `fleet sync` and `prefix F`, the hint loop and
   its hop following in panes, the per-guest overview panes and their colours. Window `overview2` takes the name
   `overview`; its loop writes the hint, from the rows' `activity` only. In their place, the TUI follows a hop it was
   attached to (*Hops*). This supersedes Clarifications 1, 7, 9, 11, 13, 14, 16, 17 and 18, and in part 10 (pane
   tags, window colours), 15 (one btop per guest) and 19 (`overview2`), which stay as written; the out-of-scope items
   about auto-sync, read-only panes, the all-down overview pane, a window cap and agent sessions under tmux (deck's, now) went with them. The user approved
   the change in agent-methodology's spec (D20). Rewritten in the decisions named, *Layout*, *Hops*, *Hint*, the theme and *Contract
   consumed*; *Sync* is gone.
21. **Deck on this machine: doctor checks it; a deck-less session is rebuilt once deck is installed** (decisions 6, 13,
   14) — `folded`; its closed deck window `superseded by 23`. Reported from thinkcentre (2026-11-08): `fleet --local` built the overview alone and `fleet --local
   doctor` passed, with agent-deck not installed on the host; nothing said so. Doctor now checks this machine's
   agent-deck (on PATH, `--version` at the pin in `agent-deck-install` of the checkout fleet runs from, its config), and
   `fleet up` says on stderr when there is no deck window. A session built without deck carries `@fleet-nodeck` and is
   rebuilt once deck is on PATH, killing the user's own windows in it as a layout change does (decision 13); a deck
   window closed later is not, since every `fleet` would then wipe the session. The guests' agent-deck keeps its
   presence check only, with no pin. The hosts get deck from nixed (`change/host-agent-deck`). Rewritten in decisions
   13 and 14, *Layout* and the nixed list. dotfiles PR #8.
22. **Prefix `C-a`** (decision 11) — `folded`. Asked by the user (2026-11-10), after an attach from the deck window
   broke on the laptop: "yes let's do the c-a". The outer tmux and the guest's (where deck attaches a session) both had
   `C-b`, so reaching the attached session took `C-b C-b` (agent-methodology's deck trial, `session-2-notes.md`), and
   agent-methodology's layout C had drawn the laptop's outer tmux with `C-a`. The outer prefix is now `C-a`, with `C-a
   C-a` sending it; the guests keep tmux's default. Rewritten in decision 11 and `README.md`'s tmux section.
23. **A closed deck window comes back with the next `fleet`** (decision 13) — `folded`. Reported from nixos
   (2026-11-10): `fleet --local` showed only the overview. `q` in deck's list quits the TUI, which closes its window,
   and Clarification 21 had left a closed one closed, so only a session rebuilt by hand got it back. Rebuilding the
   session would wipe the user's windows, but nothing needs rebuilding: `fleet` adds the deck window alone, first,
   when deck is on PATH and no window carries `@fleet-deck`. Rewritten in decision 13, *Layout* and `README.md`.
24. **Deck's own ssh: doctor checks it; a host's `~/.ssh/config` names the agentvm key** (decision 14) — `folded`.
   Reported from nixos (2026-11-10): the deck window showed the `repos` guest `unreachable`, `auth failed`, while the
   overview and `fleet --local doctor` were fine. fleet's guest ssh adds `-i ~/.agentvm/keys/id_ed25519` under
   `--local`; agent-deck runs plain ssh and has no key setting, and nixos's `~/.ssh/config` named no key for
   `192.168.122.*`, so its ssh offered theo's own key, which the guest refuses. Doctor now also tries each guest
   reachable at all with fleet's `SSH_OPTS` alone, when a deck window is wanted, and names the `IdentityFile` to add;
   `README.md`'s host setup gives the block. Rewritten in decision 14, *Discovery* and `README.md`. dotfiles PR #10.
25. **Deck's config is built at each `fleet`, from shared settings and per-machine remotes** (decision 14, *Layout*) —
   `folded`. Asked by the user (2026-11-10, in a nixed session) after a one-line `[hotkeys]` edit needed a `nixos-rebuild
   switch` on each host, since nixed's `home.activation.agentDeckConfig` (nixed #30) wrote the hosts' `config.toml` at
   switch time and overwrote deck's own writes. The user's rulings: `settings.toml` is shared by every machine, never
   varied per host; the laptop's remotes are tracked here as `remotes.toml`, the hosts' written by nixed from
   `projects.nix`. `agent-deck-config` merges the two into `config.toml` (settings win, deck's own keys and tables kept,
   every `[remotes.*]` remotes.toml's) and rewrites it only when it changed, since deck reloads it on its mtime; `fleet`
   runs it before the deck window, every run, and a failure leaves the config as it is. agent-methodology's
   `deck-config.py render` was not reused: it forces `[claude] command` and never drops a table, and it needs Python,
   which a host's PATH may not have; nor were the TOML tools (`dasel`, `taplo`, `tomlq`, mikefarah's `yq`): none is on
   the laptop's or the hosts' PATH, and installing one on each for a ~70-line awk merge was not worth a package. Rewritten in *Where things live*, *Layout*, decision 14 and `README.md`. dotfiles
   PR #11.
26. **A followed hop selects its successor, no `--attach`** (decision 8, *Hops*) — `folded`. Since agent-methodology's
   agent-deck Clarification 9 (agent-methodology#158, 2026-11-11), a hop's end moves every tmux client of the old
   session to the successor, a host TUI's ssh'd attach included (a client on the guest's tmux server), so the person
   is already looking at the successor; `focus --attach` on top re-opened it after their Ctrl+Q (two to leave). The
   loop now only puts the cursor on it once the TUI is back on its list; `FOLLOW_ARGS` and the retry without it go.
   PR #12.
27. **Layout D: workmux's agents, a window per guest; deck, its hops, the supervisor and the inbox gone** (decisions 5,
   6, 7, 8, 10, 13, 14, 15) — `folded`. agent-methodology's step 5 replaced Agent Deck with workmux as the sessions'
   host, and dropped the supervisor and the inbox (its `docs/work/2026-11-22-deck-replacement.md`, the user's
   rulings of 2026-11-22; its slice 6 is this change). workmux has no view across machines, so fleet's overview reads
   each guest's `workmux status --all --json` and its windows' `@am_mode`, and deck's window, the one place that
   attached a session, becomes a window per guest attaching its `agents` session over fleet's own ssh (so a host's
   `~/.ssh/config` block for deck, Clarification 24, is no longer needed). A `fleet attach <guest>` command was
   weighed: the same code, plus a command to remember. Gone: the `agent-deck` package (its install, config builder,
   settings and remotes; Clarifications 21, 23, 25), the hop follow (decision 8; dead since agent-methodology#212),
   the inbox items and `✉` (decision 10), the `status.sh` probe (decision 5), doctor's deck checks (decision 14), and
   the status line's inbox box. Rewritten in the decisions above, *Discovery*, *Layout*, *Hint*, *Contract consumed*,
   *Testing*, `README.md` and `AGENTS.md`; *Hops* deleted.
28. **Layout E: a window per guest, nothing else** (decisions 5, 6, 7, 10, 13, 15) — `folded`; supersedes 27's
   overview. The user, 2026-11-22, on trying layout D: "we don't need any more the overview tab let's use the vanilla
   tmux setup as it is", and a window per host, not panes side by side (one guest per host today). The guest's own
   `agents` session already shows its agents (workmux's status icons and the `UNATTENDED` block in its bar), so the
   overview, its loop, the hint, the btop pane, the workmux probe and `fleet status` go. A window looks its guest up
   at each attach, so a host down at the start gets a window that attaches once it answers. Rewritten in the decisions
   above, *Discovery*, *Layout*, *Hint*, *Contract consumed*, *Testing*, `README.md` and `AGENTS.md`.
29. **One guest, one tmux; a dashboard window** (decisions 6, 7) — `folded`. The user, 2026-11-22, on `fleet --local`
   on nixos: "why we have nested tmux we should have one right? also can we have a window that will be only the
   workmux dashboard? and when i click to one of the sessions there to be redirected?" With one guest (a host's
   `--local`, or `fleet attach <guest>`), fleet attaches the guest's tmux from the terminal, with no session of its
   own; several guests (the laptop's two, two servers on two machines) keep a window per guest, which nests by
   necessity. The attach first gives the guest's `agents` session a window `dashboard` running `workmux dashboard` in
   a loop, and opens on it. Tried on agentvm-repos (a grouped session and a client of a private server, so no one
   else's view moved): Enter on a row moved that client to the agent's window, and the dashboard exited, hence the
   loop. Rewritten in `README.md`, `AGENTS.md` and `fleet help`.
30. **The guest's tmux in gruvbox; the dashboard first** (decision 12) — `folded`. The user, 2026-11-22: the dashboard
   in window 0, and the gruvbox look on the guest's tmux, styled the way workmux allows rather than our old
   `tmux.conf` adapted. `guest.conf` carries the palette on tmux's own keys (`C-b`: the agents', and
   agent-methodology's `C-b u`), windows from 0 and the mouse on (the dashboard's clicks). workmux's `status_format`
   stays on: tried on a private server, it copies the server's tab format into each agent window at its first status
   update and puts its icon before a `#{?window_flags…}` piece (else at the end), so the format ends in an empty one.
   Nerd Font icons and no `wm-` prefix are agent-methodology's workmux config (its #237, at the user's choice);
   alacritty takes a Nerd Font build (JetBrains Mono's then, Monaspace Neon's since 2026-11-23). The attach
   swaps `dashboard` into the first place.
31. **Layout F: one tree across hosts; `claudes` on the laptop; `--local` spans every host** (decisions 4–8, 13–19) —
   `folded`; supersedes 28's window per guest. nixed's S2 (2026-12-15) places a session on whichever host has the
   most free memory, so a project's agents are on several hosts, and a window per guest left each host's tree apart.
   Its S2b (the user, 2026-12-15): one view, a window per agent session named `<project> · <host>` and grouped by
   project, a dashboard of every host's agents built on `methodology hosts --json`, and a laptop `claudes` that
   places and shows. Three findings decided the shape (2026-12-16/17):
   - **No grouped session on a guest.** The roadmap's direction was a window per agent through a grouped tmux
     session on its guest. With one (`tmux new-session -d -t =agents-everse -s fleet-view-test` on agentvm-repos),
     `workmux status --all --json` failed: `Error: tmux returned duplicate pane ID: %2`. `tmux display -t %2
     '#{session_name}'` named the view session. A linked window lists its pane twice in the same way. So a window
     attaches a guest session itself, and the "agent session" a window stands for is the guest's tmux session of a
     project's agents, `agents-<project>`. That is also the reading under which `<project> · <host>` names one
     window: one project has several agents on a host. Inside, the guest's tab row and `C-b w` are that project's
     agents there.
   - **The list is one guest's answer.** `hosts.py` already asks every pool guest, in parallel, with a timeout, and
     says which didn't answer. So fleet asks one guest rather than each, and an unreachable host is a line, not a
     failure (D9).
   - **`--local` spans every host.** A host's view of its own guests would miss the sessions placed elsewhere, the
     thing S2b is for. A host trusts only its own guests, and they trust each other, so it goes through its own.
     That needs no new key or route in nixed. It is verified live by `fleet --local doctor` on each host.

   The window of an ended session closes itself (the attach script's exit 3), and the sync only adds. So a session
   started a moment ago, which workmux may not list yet, is never closed by a sync. `claudes` needs the new agent's
   pane, and a placed start printed none: agent-methodology#298 added `@@pane`. Rewritten in the decisions above,
   *Discovery*, *Layout*, *claudes*, *Contract consumed*, *Testing*, `README.md` and `AGENTS.md`.
32. **S2c: the dashboard is an fzf list that lands on the agent** (decisions 8, 14, 20) — `folded`. nixed's any-host
   S2c (2026-12-20): after S2b the view still went by machine, and the dashboard was a read-only text that Enter
   asked again. The user chose fzf (2026-12-20, through the session planning the cross-host layout) over keys drawn
   by fleet itself: one line per agent with its project, host, coloured status and task; a header of each host's
   memory or "unreachable"; arrows and typing to pick; Enter to land; a preview of the agent's last lines, which is
   what workmux's dashboard gives and so the point; a key to ask now, and the periodic ask kept. Should it not look
   good, workmux's dashboard is next, so it is kept small and replaceable (*Dashboard*). Tried while building it,
   on fzf 0.74.5 (nixpkgs; Arch's is as new):
   - **A reload that sleeps blocks the UI under `--id-nth`.** `load:reload(sleep 15; list)`, the usual timer trick,
     froze the cursor and the typing for the whole sleep: with `--id-nth`, fzf blocks input until it finds the tracked
     item in the new stream. fzf 0.74's `every(N)` event is the timer instead, and the ask runs as a `bg-transform`
     whose answer is a `reload-sync` of a file, so the block lasts as long as a `cat`.
   - **`--id-nth` is what keeps the cursor on its agent;** without it `--track` is by index, and a new agent above
     moves the cursor to another one. The price: a key typed in the instant fzf reloads the list (a file
     read, milliseconds) is dropped.
   - **A pick sent before the filter's count changed lands elsewhere:** the tests wait for the count after each
     change of the query, not before.

   Rewritten in the decisions above, *Dashboard*, *Testing*, *Contract consumed*, `README.md` and `fleet help`.
33. **One window per host; the pick moves the guest's client; titled columns** (decisions 6, 8, 16, 20) — `folded`.
   The user, 2026-12-21, after S2c's first look ("it looks nice"): no `·` as a separator (the pane border read
   `dotfiles · nixos`); the outer tmux should stay the dashboard and the two machines, the pick jumping only in the
   corresponding inner tmux; the dashboard in columns with titles and room between them ("agent-methodology collides
   with nixos": the project column was 16 wide). And one terminal for the laptop on dwm's tag 5, not one per machine:
   dwm's own `autostart.sh` (github.com/thodkatz/dwm, built from `~/repos/personal/dwm`) had opened an `ssh … fleet
   --local` terminal per host; it now opens one alacritty running `fleet` (dwm `e331608`). So the project sessions
   (`<fleet>/<project>`, Clarification 31) are gone, and with them the `<project> · <host>` names and the attach
   script's exit 3 for an ended guest session: a host's window attaches the guest's tmux on `agents`, and the pick
   switches that window's own client to the agent in whichever guest session it is. That client is found by a tag
   its attach leaves (`set -sF @fleet-client-<key> '#{client_name} #{client_pid}'`, chained after `attach-session`,
   which runs it as the new client): tried on tmux 3.8, `switch-client -c <name> -t <pane>` then moves it across
   sessions, and a stale name or a gone pane fails with exit 1. The pid guards against a tty name reused by another
   client. Columns are as wide as their widest cell and three spaces, the titles kept over the list as fzf's
   `--header-lines=1`, which fzf 0.74.5 draws right above the agents, below the prompt.

   Rewritten in the decisions above, *Layout*, *Dashboard*, *Testing*, `README.md`, `AGENTS.md` and `fleet help`.
34. **`claudes --host laptop`: the laptop's own microVM** (decision 16) — `folded`. The user, 2026-12-21, whose plain
   `claudes` on the laptop had gone to nixos: a way to start one on the laptop with the same command, and in its
   microVM, not straight on the laptop. It runs agentvm's `vmssh -c 'cd /workspace/<the cwd under ~/repos> && exec
   claudes …'`: `vmssh` hands its arguments to a login shell in the guest and starts a stopped VM, so agentvm needs no
   change. The folder is the cwd, not the repo's main checkout as on a host: the laptop's files as they are are the
   point. Not in the pick or the dashboard: the hosts' guests can't reach that VM (nixed's `BACKLOG.md`, the laptop's
   SmolVM guest), and the laptop sleeps.

   Rewritten in decision 16, `README.md` and `fleet help`.
35. **A `laptop` window: the laptop's own microVM as a host** (decisions 6, 16, 20, 21) — `folded`. The user, 2026-12-21
   (a session in dwm): the outer tmux stays the laptop's own, outside any VM, with the windows dashboard, nixos,
   thinkcentre and laptop; the laptop's shows its guest's tmux as a host's does, and never boots the VM by itself. This
   undoes Clarification 34's "not in the dashboard": the hosts still can't reach that VM, but the laptop's fleet can.
   What decided the shape:
   - **ssh, not `vmssh -c`.** Every agentvm entry point starts a stopped machine first, and runs `smolvm machine exec`
     some eight times before its command. The guest's sshd takes smolvm's key, as agentvm's `vscode-connect` uses it,
     shares a connection between asks, and lets the laptop go through the code the hosts go through.
   - **`vmssh` is not on fleet's PATH.** `vminit` writes it to `~/.zshrc`, and dwm starts fleet in a login shell that
     isn't interactive, so fleet looks for the checkout too.
   - **`vmstart` is not enough to start it:** it leaves out the guest's DNS and login links, which `vmssh` sets.

   Rewritten in the decisions above, *The laptop's microVM*, `README.md` and `fleet help`.
36. **`ctrl-n`: a new session from the dashboard** (decisions 16, 20, 22) — `folded`. The user, 2026-12-21 (the same
   session): the dashboard is home and where sessions start; the laptop's window isn't the launch point, and `claudes`
   typed in a guest stays in that guest. `auto` never chooses the laptop, since it can be off: the pick is among the
   hosts' pool, and `claudes` refuses a pick that names `laptop` all the same, should it join the pool. `claudes --host
   laptop` keeps its own terminal (Clarification 34); the key shows the session in the `laptop` window instead, being in
   fleet already. `ctrl-n` was fzf's `down-match`, which the down arrow and `ctrl-j` do as well.

   Rewritten in the decisions above, *Dashboard*, `README.md` and `fleet help`.
37. **The laptop's microVM from a host: `fleet --local` lists it** (decisions 16, 21) — `folded`. The user, 2026-12-21
   (nixed's `docs/work/laptop-guest.md`): that microVM is linked with the hosts' guests on one tailnet port, seen while the
   laptop is on, and started on only by name. This undoes "never under `--local`" and Clarification 35's "the hosts still
   can't reach that VM". A start there uses the checkout the laptop has, not a second clone, hence `clones --checkout`.

   Rewritten in *The laptop's microVM*, *claudes* and `README.md`.
