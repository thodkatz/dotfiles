# Dotfiles

Managed with [GNU Stow](https://www.gnu.org/software/stow/). Each top-level directory is a
package whose contents mirror `$HOME`, using Stow's `--dotfiles` convention: a path segment
named `dot-foo` gets symlinked as `.foo`.

## Install

```shell
sudo pacman -S stow     # if not already installed
sudo pacman -S otf-monaspace-nerdfonts   # alacritty's font: Monaspace Neon with Nerd Font icons (workmux's); 0.5 GB, all five Monaspace fonts
sudo pacman -S noto-fonts-emoji          # the dashboard's status icons: 🤖 💬 ✅
mkdir -p ~/.config/agent-methodology ~/.config/systemd/user ~/.local/bin   # so stow links files into them, not the directories
stow -t "$HOME" --dotfiles -R zsh vim doom x11 git alacritty autostart dunst i3 nvim picom polybar rofi sxhkd systemd tmux vscode scripts claude wallpapers
npm install -g --prefix ~/.local @owloops/claude-powerline@$(sed -n 's/^version=//p' claude/dot-config/claude-powerline/pin)   # the status line's boxes (below), at the pin; needs npm (Arch: `sudo pacman -S npm`)
```

(run from the repo root; `-R` restows, so it's safe to rerun after editing a package or to
apply just the packages you list, e.g. `stow -t "$HOME" --dotfiles -R git` for a single one).

The `git` package includes `dot-config/git/ignore`, which Git treats as the default global
excludes file, so patterns there (currently `.agentvm.yml`, and `.claude/worktrees/`, where agents make their
worktrees) are ignored in every repo without touching any project's own `.gitignore`.

`scripts` holds standalone tools in `~/.local/bin`. `battery-notify` sends a notification (via `notify-send`,
shown by dunst) when the battery drops to 20% and 10%, and a critical one at 5%, each once per discharge; plugging
in resets it. The `systemd` package's `battery-notify.timer` runs it every minute:
`systemctl --user enable --now battery-notify.timer` (needs `libnotify`).

`repos-pull` keeps `~/repos-vault`, one Obsidian vault of the markdown and text files under every `~/repos`, about
a second behind, and sends back the notes you write in it. It has a folder per machine: `thinkcentre/`, `nixos/`,
`boubis/` and `laptop/`, this laptop's own `~/repos`. Each folder holds:
- `repos/<repo>`, each checkout;
- `worktrees/<repo>/<name>`, the agents' worktrees. They sit under `.claude/worktrees` there, a dot folder that
  Obsidian hides;
- `orphans/`, if ever needed: a note of yours whose place on the machine is gone (an agent deleted it, or
  removed its worktree). It's kept here, not sent back.

**The agents' files are read-only; your notes go to the machine.**
- Every file that came from the machine is read-only in the vault (Obsidian won't save an edit). An edit forced
  anyway, or a deletion, is undone by the next pass. A forced edit is kept beside the file as
  `<name>.laptop-conflict-<time>.md`, a note of yours.
- **A note you create** (an `.md` or `.txt` file anywhere in `repos/` or in a worktree) is sent to the machine,
  where agents read it in `/workspace`. It stays yours: edits and deletion in Obsidian follow it there.
- **The hosts refuse names that change what agents or tools do,** a guard against a note so named by mistake:
  - `CLAUDE.md`, `AGENTS.md`, `SKILL.md`, `GEMINI.md`, `requirements*.txt`, `CMakeLists.txt` and the like;
  - anything in a folder named `skills`, `commands`, `agents` or `hooks`.

  Such a note stays in the vault, and the log says the machine refused it. The laptop's own `~/repos` takes
  them: it's yours.
- **You and an agent both changed one of your notes since the last pass:** the machine's version stays, and yours
  is saved beside it as `<name>.laptop-conflict-<time>.md`, on both sides. The service's log says so.
- **The machine decides what's yours.** Its applier (nixed's `modules/repos-pull/apply.sh`):
  - creates a note only where there is no file;
  - keeps a list of what it created (`~/.local/state/repos-pull/owned`, outside `~/repos`);
  - changes or deletes only those, and only while they hold what the laptop last saw (an agent's change since is
    refused, and becomes a conflict on the next pass).
- **The laptop keeps its own state** in `~/.local/state/repos-pull/<machine>`: its list of your notes, and what both
  sides last agreed on. Delete that folder and the next pass starts over: the vault's read-only files are the
  machine's, and its writable ones are your notes.
- **A note lands in a git checkout as an untracked file.** An agent working there may commit it, or clean it away
  (it then lands in `orphans/`).
- Images, symlinks and other files you add in the vault stay on the laptop.
- **The key** (`~/.ssh/repos-pull`) has no passphrase, so the service can use it unattended. Each host takes it
  only from the laptop's tailnet address (`100.64.0.1`, nixed's `reposPull.from`), so a copy of it is useless
  elsewhere. If that address ever changes, update the option there.
- **Each host's key runs nothing but:**
  - `rrsync -ro` on `~/repos`;
  - a push into an empty folder, which the applier then moves in: md or txt only, no dot folder (except an
    existing worktree's), never through a symlink;
  - a watcher that sends a line for each change to an md or txt file (nixed's `modules/repos-pull.nix`).
- The laptop's own `~/repos` is read and written directly, with the same watcher run locally (`repos-pull
  watch-local`, which needs `inotify-tools`).
- The loop passes on those lines, on changes in the vault (`repos-pull watch-vault`), and every 5 minutes anyway. A
  machine whose watcher is unavailable is passed every 10 s.
- `node_modules`, Python venvs and other dot folders stay out.
- The vault is outside the backup: the originals are the machines' and the git remotes.

The `systemd` package's `repos-pull@<host>.service` runs that loop, one per machine. The `autostart` package's
`obsidian-repos-vault.desktop` opens the vault at login. Setting it up:

```shell
sudo pacman -S rsync obsidian inotify-tools
repos-pull key        # makes ~/.ssh/repos-pull; its public half goes into nixed (every host switched after)
repos-pull once       # the first pass, for every machine; then, to keep them current:
systemctl --user enable --now repos-pull@{thinkcentre,nixos,boubis,laptop}.service
```

Then, once, in Obsidian: *Open folder as vault* with `~/repos-vault`. Its name, `repos-vault`, is what the autostart
entry opens. `journalctl --user -u 'repos-pull@*'` says:
- when a machine's passes start failing (the host or the tailnet away), and when they work again;
- a conflict, or an orphaned note;
- a push the host refused. A host not yet switched to nixed's write path answers `sending to read-only server is
  not allowed`; your notes wait in the vault and go once it is.

**Upgrading from the read-only vault:** switch both hosts to nixed's write path first. Then, on the laptop,
`git pull` and `systemctl --user restart 'repos-pull@*'`. The first pass takes the vault as it is (read-only
files), sends nothing, and from then on a new file in the vault is a note.

`~/.config/systemd/user` must be a real directory (the `mkdir -p` above), not a stow link into this repo: otherwise
`systemctl --user enable` writes its `*.wants/` links into the checkout (they're git-ignored). To move an existing
link out:

```shell
cd ~/repos/dotfiles
stow -t "$HOME" --dotfiles -D systemd
mkdir -p ~/.config/systemd/user
mv systemd/dot-config/systemd/user/*.wants ~/.config/systemd/user/   # keeps what's enabled
stow -t "$HOME" --dotfiles -R systemd
systemctl --user daemon-reload
```

Volume, mic mute and brightness keys (`XF86AudioRaiseVolume`/`LowerVolume`/`Mute`/`MicMute`,
`XF86MonBrightnessUp`/`Down`) work under any window manager: `.xinitrc` (`x11`) starts
`sxhkd -c ~/.config/sxhkd/media-keys` (`sxhkd` package), which runs `media-key` (`scripts`). It steps by 5% and shows
the new level in a dunst notification. It needs `sudo pacman -S sxhkd brightnessctl libpulse` (`libpulse` gives
`pactl`, which works on PulseAudio and PipeWire); if brightness doesn't change, add yourself to the `video` group. Log in again to
start it, or run that `sxhkd` command once now.

`screen-layout` (`scripts`) sets the screens for whatever is plugged in: `.xinitrc` runs it at login, and the display
key (Fn+F7, `XF86Display` in `media-keys`) runs it again after docking or re-plugging a monitor. No external monitor:
the laptop's screen, 192 dpi. One: it is the primary, the laptop's screen off, 96 dpi. Two: the Philips
primary, the ThinkVision on its right in portrait, the laptop's screen off (with the ThinkVision and a Dell, the
ThinkVision primary and the Dell in portrait). The outputs' names change with the dock and the ports, so the monitors
are told by their EDID maker (`PHL`, `LEN`, `DEL`): `primary_rank` in the script orders the makers for the primary,
`rotate` names the ones standing vertically and their turn (`right`; if one comes out upside down, `left`). Every
other output is switched off. Then it sets the wallpaper with `feh` (`sudo pacman -S feh`): a screen in portrait gets
`~/.local/share/wallpapers/musashi.jpg`, every other one `jazz.png` beside it. All the wallpapers live in the
`wallpapers` package: to change one, add the image there, run `stow -t "$HOME" --dotfiles -R wallpapers` and set its path
in the script (`landscape`, `portrait`). `screen-layout -n` prints the `xrandr` and `feh` commands without running them.

## Terminal

Alacritty uses [Monaspace](https://monaspace.githubnext.com/) Neon 12, its Nerd Font build (`sudo pacman -S
otf-monaspace-nerdfonts`, family `Monaspace Neon NF`: the guests' workmux draws Nerd Font icons) with 4px extra
between lines, off-white `#e0e0e0` on `#141414`, and a lighter grey (`#808080`) for the secondary text Claude Code, git
and comments use. Alacritty shapes no ligatures, so neither Neon's nor its texture healing (a contextual alternate) show.
Alacritty reloads `alacritty.toml` on save.

For reading long output:

- In Claude Code, `/config` → theme → **dark-ansi**, so it draws with alacritty's colours (set per machine, in
  `~/.claude.json`, not here). `ctrl+o` opens the full transcript.
- Prose reads best at 80–110 characters a line, and Claude Code wraps to the full width: on a wide screen, run it
  in a tmux split rather than full-screen.
- `glow` (`sudo pacman -S glow`) shows a Markdown file formatted in the terminal.

## tmux

`tmux/` is the one tmux config for this laptop and the NixOS hosts: nixed links each host's
`~/.config/tmux/tmux.conf` to its own checkout of this repo (`~/repos/dotfiles`). `tmux.conf` sources
`plugins.tmux` last; here that file loads the plugins through TPM, on the hosts nixed generates one that loads
them from nixpkgs. Prefix is `C-a` (`C-a C-a` types a literal `C-a`). In fleet's window of a guest, `C-b` is the
guest's own tmux, where its agents run.

Laptop (Arch) setup, once:

```shell
sudo pacman -S tmux jq fzf xclip   # xclip: tmux-yank's clipboard on X11
mkdir -p ~/.config/fleet ~/.local/bin      # so stow links files into them, not the directories themselves
stow -t "$HOME" --dotfiles -R tmux
git clone https://github.com/tmux-plugins/tpm ~/.config/tmux/plugins/tpm
tmux                                  # then prefix I installs the plugins
```

| Key | Does |
|---|---|
| `prefix f` | sessionx: fuzzy-jump to any session or window, with preview |
| `prefix Tab` | extrakto: pick a hash, path, URL or `#PR` from the pane's text |
| `y` (copy mode) | tmux-yank: copy to the system clipboard; on a host or in a guest, to the laptop's as OSC 52, over ssh or mosh (`docs/knowledge/tmux-clipboard-osc52.md`) |
| `prefix h/j/k/l`, `"`, `%`, `c`, `r` | as before: vi pane moves, splits and windows in the current directory, reload |

tmux-resurrect saves every 15 minutes (continuum) and the laptop restores the last save when its tmux server
starts. Saves leave out the `fleet`, `fleet-*` and `fleet/*` sessions (a hook in `tmux.conf`; a restore would merge into a
fleet session already up), and `ssh` panes are not restored anyway (resurrect's default): fleet rebuilds its own
session (below).

### Update and run

After pulling changes to `tmux/` (e.g. the gruvbox theme, which dropped catppuccin):

```shell
# Laptop
cd ~/repos/dotfiles && git pull
stow -t "$HOME" --dotfiles -R tmux    # links any new file; edits to linked ones are live already
# in tmux: prefix alt-u removes plugins no longer listed (catppuccin), then prefix r reloads the config

# Each NixOS host: the config is linked to ~/repos/dotfiles, so a pull is the update
cd ~/repos/dotfiles && git pull
# a plugin added or removed also needs nixed's switch (it lists the hosts' plugins); then, in tmux: prefix r
```

Once, after the pull that removed the `agent-deck` package (2026-11-22): on the laptop, its stowed links dangle; take
them off, and Agent Deck with them (a host's go with nixed's switch):

```shell
find ~/.config/agent-deck ~/.local/bin -maxdepth 1 -xtype l -lname '*dotfiles/agent-deck/*' -delete
rm -rf ~/.local/bin/agent-deck ~/.config/agent-deck   # deck itself and its config, if you keep no use for them
```

`prefix r` restyles everything already open. A session an older fleet built (its `deck` or `overview` window, or a
window per guest) is rebuilt in the new layout by
running `fleet` once, from outside that session (from inside it, `fleet` says so and stops: detach first, or run it
in another session). If a reload leaves stale styling behind, `tmux kill-server` starts clean;
resurrect brings your own sessions back, and `fleet` rebuilds its own.

Running it: `fleet` on the laptop (every host in `~/.config/fleet/hosts`), `fleet --local` on a host (every host
too, from that host's guest), `claudes` on the laptop to start a session wherever there is room, and `fleet doctor`
says what is missing when something doesn't show. Details in *fleet* below.

### fleet: every host's agents in one tmux session

agent-methodology's sessions run in the microVM guests on [workmux](https://github.com/raine/workmux), a window per
agent, in a tmux session per project, `agents-<project>`, beside the home session `agents` (its dashboard and the
windows outside a project). Placement (`methodology hosts --pick`) puts a session on whichever host has the most free
memory, so a project's agents can be on several hosts. `fleet` (`tmux/dot-local/bin/fleet`) shows them all in one
session, `fleet`, whatever host they run on, and nothing more: its windows are the dashboard and one per host.

- **`dashboard`**, an fzf list of every agent on every host, in columns with titles (project, host, status in colour,
  task), under a table of each host's state (free memory, memory pressure, load, its agents, or unreachable). Arrows
  move, typing filters (by project, host, status or task), and the pane below shows the selected agent's last lines,
  read from its guest. **Enter lands on the agent:** this terminal switches to its host's window, and the guest's tmux
  in that window switches to the agent's window, in whichever of the guest's sessions it is. So you move by agent,
  whatever host it runs on. The list is asked again every 15 s and at `ctrl-r`; an unreachable host's agents aren't
  listed, and an agent gone or a host down since the last ask is said when you pick it.
  **`ctrl-n` starts a session** from there: pick a repo (the laptop's checkouts in `~/repos` and its folders, and those
  only a guest has), then where: `auto` (first: the host with the most free memory, as plain `claudes`; never the
  laptop), a host, or `laptop`, its own microVM, started first when it is off. It starts as `claudes` does it, with no
  prompt, and this terminal lands on it; `Esc` at either list starts nothing. (`ctrl-n` is fzf's "down" elsewhere: here
  the arrow and `ctrl-j` are.)
- **The laptop's own microVM** is one more host, `laptop`, in the laptop's `fleet`, when it has one:
  agentvm's `agentvm-repos`, whose `/workspace` is `~/repos`. While it runs, its agents are in the list and its window,
  the last, shows its tmux, as a host's does. **`fleet` never starts it by itself:** off, the table and the window say so,
  and Enter in the window starts it. After a start its last sessions come back at that Enter, as with agentvm's
  `vmagents` (never unasked). fleet reaches it over its sshd, on the port of `localhost` that agentvm forwards, with
  smolvm's key (`~/.smolvm/keys/id_ed25519`): nothing to set up. A machine without `smolvm` and agentvm (on `PATH`, or
  checked out in `~/repos` or a folder of it) has no such window; `fleet doctor` says why.
- **A window per host**, named for it (`nixos`, `thinkcentre`, `boubis`): that host's guest's tmux, attached over ssh, opening
  on its home session `agents` and workmux's dashboard there (Enter on an agent goes to its window). `C-b` is the
  guest's tmux: `C-b s` its projects' sessions, `C-b w` the tree of them and their agents, `C-b H` home.

A host's window comes when the host is first in the answer and stays: a host down is listed as unreachable, and its
window attaches again once it answers. The list comes from one guest's `methodology hosts --json` (the one that
answered last, else each in turn), which asks every host's guest. Two guests are two tmux servers on two machines, so
the guest's tmux nests in fleet's: `C-a` is fleet's, `C-b` the guest's.

- **One guest, one tmux.** With `fleet attach <guest>`, or `fleet` where there is one guest and no other host, the
  guest's tmux is attached straight from your terminal. Run it from a terminal outside tmux: inside one, the guest's
  nests in it (fleet says so).
- **On a host**, `fleet --local` builds the same session as `fleet-<host>`, from that host's guest. A host
  trusts only its own guests, so it reaches another host's guest through its own (`ssh` from there; the guests trust
  each other): no key or route to set up. The laptop's microVM is listed there too, as `laptop`, once agentvm's `vmlink`
  has linked it with the hosts' guests: "off or asleep" while the laptop is, and its window attaches again when it is
  back. `ctrl-n` or `claudes --host laptop` there starts a session on it, in the checkout the laptop has.
- **`claudes` on the laptop** (`tmux/dot-local/bin/claudes`, `fleet claudes`): in a checkout of a repo (anywhere: its main checkout's
  folder names it, as `~/repos/personal/<repo>`), or with `--repo <repo>`, it runs the pick in a guest, starts the session in the chosen guest's clone of the repo as that
  guest's own `claudes` would, and switches this terminal to its host's window, on the new agent.
  `--host <name>` picks the host; `--unattended` starts it and shows nothing, as in a guest; the rest of `methodology
  next`'s flags (`--attended`, `--agent`, `--model`, `--artifact`, the prompt) go through. A guest whose
  agent-methodology predates `@@pane` (#298) starts it but can't say where: the dashboard lists it.
  A repo no guest has yet is cloned in the chosen one, from the `origin` of the laptop's checkout (the one you are in,
  else `~/repos/<repo>` or `~/repos/<folder>/<repo>`): what is on the forge, not the laptop's uncommitted or unpushed
  changes. The pick is among the hosts' guests, never the laptop.
- **`claudes --host laptop`** starts the session in the laptop's own microVM instead (agentvm's `agentvm-repos`, entered
  with its `vmssh`, which starts it when it is stopped), on the laptop's own files, uncommitted changes included: in the
  folder you are in, anywhere under `~/repos` (the VM's `/workspace`), or with `--repo <repo>` in `~/repos/<repo>` or
  `~/repos/<folder>/<repo>`. The other flags and the prompt go through. This terminal shows the VM's tmux (`C-b`);
  later, `fleet`'s dashboard lists the session and its `laptop` window shows it, as agentvm's `vmagents` does. It needs agentvm's wrappers on `PATH` (its `vminit`). Plain `claude` runs with no VM.

The hosts are in `~/.config/fleet/hosts` (one ssh destination per line, from this package).

The guest's tmux has its own config, `tmux/dot-config/tmux/guest.conf`: the gruvbox look on tmux's own keys (prefix
`C-b`, and agent-methodology's `C-b u` switches a session's mode), windows from 0, the mouse on (the dashboard takes
clicks), the host's name on a dimmed purple on the left, then the project. Each project's agents are a tmux session of
their own, `agents-<project>` (agent-methodology#285), so the tab row is one project's; `C-b w` is the tree of projects
and their agents (an agent another started shows that one's task after it, `↳ Cross-host roadmap`), `C-b s` the projects, `C-b H` goes home to `agents` (the dashboard's window and the windows outside a
project, which the dashboard can't jump to), and the right of the bar lists the projects with an agent waiting for you
(`󰍡 nixed selfhosted`). A tab names what its window is doing, with no number: an agent's is the task Claude Code titled its session with, `voice-agent-guard-pl…` (up to 40
characters on the current tab), and workmux's own name (`selfhosted-2`) until the session has titled itself; the windows'
names stay workmux's, which finds its agents by them. `C-b C-s` opens workmux's
dashboard in a popup over the window you are in; `C-b C-t` turns its sidebar, a column in every window with each
agent's status, on and off; it starts off. The tabs carry workmux's
status icon, drawn as a glyph of the font: a robot (working), a speech bubble (waiting), a check (done). It and
the dashboard's icons are Nerd Font's (agent-methodology's workmux config, `nerdfont: true`), so the
terminal you look through needs a Nerd Font, alacritty's (*Install*); the dashboard's own status icons are emoji, so
it needs an emoji font too. A host, with no desktop, needs neither. nixed links it as each guest's
`~/.config/tmux/tmux.conf` (nixed#45), so a guest's tmux server starts with it. A server already running reads it, and
its open windows and the agents session take the new tab formats, with:

```shell
tmux source-file ~/.config/tmux/tmux.conf
for w in $(tmux list-windows -t =agents -F '#{window_id}'); do
  tmux set -wu -t "$w" window-status-format; tmux set -wu -t "$w" window-status-current-format
done
tmux set -u -t agents status-left   # the UNATTENDED block comes back at the next start, or C-b u
```

Setup on the laptop, after the tmux setup above: `tailscale up --accept-routes` (the guests are reached over the
hosts' advertised routes). The guests trust only their own host's agentvm key, so copy each host's key once and
let `~/.ssh/config` pick it by subnet (nixos's guests are on `192.168.122.*`, thinkcentre's on `192.168.123.*`,
boubis's on `192.168.124.*`, which takes nixos's key: nixed's `new-host.sh seed` copied it there):

```shell
scp theo@nixos:.agentvm/keys/id_ed25519 ~/.ssh/agentvm-nixos
scp theo@thinkcentre:.agentvm/keys/id_ed25519 ~/.ssh/agentvm-thinkcentre
cat >> ~/.ssh/config <<'CONF'
Host 192.168.122.* 192.168.124.*
  User agentvm
  IdentityFile ~/.ssh/agentvm-nixos
  StrictHostKeyChecking accept-new
Host 192.168.123.*
  User agentvm
  IdentityFile ~/.ssh/agentvm-thinkcentre
  StrictHostKeyChecking accept-new
CONF
```

Then `fleet doctor`, which names the first thing missing: `tmux`, `jq`, `ssh` and fzf (0.74 or newer, for the
dashboard's `every` event) here, each host's ssh, the tailnet
route to each guest, each guest's ssh with tmux there (a guest ssh that fails shows ssh's own reason), and which guest
answers `methodology hosts --json`, with every host's state; the laptop's own microVM (running and reached, off, or why it has no window); under `--local`, each other host's guest through this
host's. Guest ssh always adds `StrictHostKeyChecking=accept-new`; `AGENTVM_KEY=<file>` makes it add `-i <file>`
too. On a host, `fleet --local` uses that host's `~/.agentvm/keys/id_ed25519` by itself: nothing to set up there.

| | |
|---|---|
| `fleet` | start the session if needed, then attach (or switch to it from inside tmux), on the dashboard; the one guest of one host attached straight |
| the dashboard | `fleet`'s first window: every host's agents. Arrows or typing pick one, `Enter` goes to it (its host's window, the guest's tmux there on that agent), `ctrl-r` asks the hosts now (else every 15 s), `ctrl-n` starts a session (a repo, then where), `Esc` clears the filter |
| `fleet attach <guest>` | that guest, attached from this terminal |
| `claudes [--repo R] [--host H] …` | a session where the pick says, this terminal switched to it |
| `claudes --host laptop …` | a session in the laptop's own microVM, on the laptop's files; `fleet`'s `laptop` window, or `vmagents`, comes back to it |
| the `laptop` window | the laptop's own microVM's tmux; with the VM off, `Enter` starts it |
| a host's window | `<host>`: that host's guest's tmux, attached over ssh. `C-b` is the guest's tmux there: its bar lists a project's agents (with workmux's status icons, and `UNATTENDED` on an unattended one), `C-b s` and `C-b w` pick a project or an agent, `C-b d` comes back to a line that attaches again at Enter or in 15 s (also after a dropped link or a host down). A window you closed comes back at the dashboard's next ask |
| `C-a w` | `fleet`'s windows: the dashboard and each host |
| `fleet ls`, `fleet doctor`, `fleet help` | guests, the checks, the rest |

Your own panes show their command and directory on their border; the focused pane's border is blue. The theme is
gruvbox, written into `tmux.conf` (no theme plugin), and needs no special font; the guests' workmux icons do (above). After a laptop reboot resurrect
restores your sessions, and `fleet` rebuilds its own.

Tests: `sudo pacman -S bats shellcheck`, then `bats tests/` from the repo root (stub ssh, private tmux
server; nothing reaches a real host).

### System files: manjaro-playbook

Everything here is stowed into `$HOME`, without root. Files under `/etc` (the touchpad's X config, TLP and its
battery charge thresholds, which dwmblocks' `sb-bat` pairs with a plug icon on the charger) are provisioned by the
`manjaro-playbook` repo instead (`./run.sh --tags touchpad,tlp`), so each file has one owner. They used to be the
`xorg-conf` and `tlp` packages here; the playbook's copy replaces their old symlinks in `/etc`.

## Claude Code's status line

The `claude` package draws Claude Code's status line in powerline style, gruvbox like alacritty and tmux:

```
 dotfiles  ⎇ master ✓  ✱ Fable 5.2  ✦ high  ◱ 31% (1h 59m)  ◑ 12% (3d 11h)  ctx ██░░░░░░░░ 42k/150k
```

Directory, git branch and its state (`✓` clean, `●` changes), model, effort level, the 5-hour and weekly usage with the time to each reset, then the
context against the session's budget (green, yellow from 80%, red with `HAND OFF` from 100%). The first six are
[claude-powerline](https://github.com/Owloops/claude-powerline)'s, set in `~/.config/claude-powerline/config.json`
(which boxes, their order and colours); the last is drawn by `~/.config/agent-methodology/statusline-render`, which
runs claude-powerline and joins its own box onto the end.
Alacritty draws the arrow between boxes itself, so no special font is needed. On a terminal too narrow for the line,
claude-powerline wraps its boxes onto a second line, and ours follow the last.

agent-methodology's `statusline.sh` runs the renderer when it is there (agent-methodology's settings, merged into
`~/.claude/settings.json`, set the status line to `statusline.sh`). Without claude-powerline or its config, or when it
fails, the line is the plain one.

Set up, per machine where Claude Code runs. The laptop: the two lines in *Install* (the `claude` package, the pinned
claude-powerline). A nixed guest gets both from nixed (`microvms/guest/base.nix`, nixed#57): claude-powerline as a
package at this pin, and the renderer as a link to the guest's checkout of dotfiles (it finds the config beside itself
in the checkout), so a pin bump is also a nixed change. A guest from before that switch, by hand:

```shell
mkdir -p ~/.config/agent-methodology
ln -sfn /workspace/dotfiles/claude/dot-config/agent-methodology/statusline-render ~/.config/agent-methodology/
# npm timed out on the registry in a nixed guest where curl did not (2026-12-03): fetch, check, install from the file
pin=/workspace/dotfiles/claude/dot-config/claude-powerline/pin; v=$(sed -n 's/^version=//p' $pin); t=$(mktemp -d)
curl -sSfL -o $t/c.tgz https://registry.npmjs.org/@owloops/claude-powerline/-/claude-powerline-$v.tgz
echo "$(sed -n 's/^sha256=//p' $pin)  $t/c.tgz" | sha256sum -c && npm install -g --offline --prefix ~/.local $t/c.tgz
```

Remove that `~/.local/bin/claude-powerline` once nixed's is installed: it comes first on the guest's PATH, so it would
keep its version after a pin bump.

A change to the config or the renderer shows at the line's next refresh. claude-powerline's version is pinned in
`claude/dot-config/claude-powerline/pin`, with its tarball's sha256, which agentvm's and nixed's guests install from and check.
To bump it, change both lines there, and try the new version first (`bats tests/statusline.bats` uses a stub, so also
run the renderer by hand): the join relies on how it closes its line, and a line that closes another way gets our box
after a gap.

## Forgejo at git.thodkatz.ts.net: a machine's setup

Forgejo runs on the nixos host as `git.thodkatz.ts.net` (it was `git.thodkatz.com` on the VPS until 2026-11-30,
selfhosted #16), with git over ssh on port 222 and the web on caddy's 443, both over the tailnet. Once per machine
(the laptop; the nixed guests are set up by nixed, below):

**1. The clones' remotes.** Every clone of a repo there (`~/repos/<repo>` or `~/repos/<folder>/<repo>`), from any
form of the old remote (`ssh://git@git-ssh.thodkatz.com/thodkatz/<repo>.git`,
`ssh://git@git-ssh.thodkatz.com:222/thodkatz/<repo>.git` or `git@git-ssh.thodkatz.com:thodkatz/<repo>.git`), and one
an earlier version of this snippet left as `ssh://git@git.thodkatz.ts.net:222/222/thodkatz/<repo>.git`. It runs in
bash and zsh, and a second run changes nothing:

```shell
find ~/repos -mindepth 2 -maxdepth 3 -name .git -prune | while IFS= read -r g; do
  d=${g%/.git}; u=$(git -C "$d" remote get-url origin 2>/dev/null) || continue
  case $u in
    *git-ssh.thodkatz.com[:/]*) p=${u#*git-ssh.thodkatz.com} ;;
    *git.thodkatz.ts.net:222/222/*) p=${u#*git.thodkatz.ts.net:222/222/} ;;   # the earlier version's /222/
    *) continue ;;
  esac
  p=$(printf %s "$p" | sed -E 's#^:[0-9]+/##; s#^[:/]##')   # drop a :<port>/, then the : or /
  git -C "$d" remote set-url origin "ssh://git@git.thodkatz.ts.net:222/$p" && echo "repointed $d"
done
```

The first connection asks about the host key. It is right only if it reads
`ED25519 key fingerprint is SHA256:CQZpQHyonvIdJx/M1FfiqPOOOYzhKKclJk7qKDY41g4` (nixed pins the same key for its
guests, `microvms/forgejo.nix`).

**2. `fj`.** Not a stow package: `fj`'s only config, `~/.local/share/forgejo-cli/keys.json`, holds its tokens (this
repo is public), and `fj` writes it itself. `fj` builds its API URL from the git remote, port included, so it would
call `https://git.thodkatz.ts.net:222`; an alias keyed by that host and port sends it to the web host. The token:
Forgejo keeps tokens in its database, which moved with it, so one from before the move still works, filed under the
new host; without one, it asks for a new one (Forgejo → Settings → Applications; scopes: repository and issue
read/write, user read). It needs `fj` (forgejo-cli) and `jq`:

```shell
( set -e; umask 077; f=~/.local/share/forgejo-cli/keys.json; mkdir -p "${f%/*}"   # 077: the file holds tokens
  [ -e "$f" ] || echo '{}' > "$f"
  jq -s -e 'length == 1 and (.[0] | type == "object")' "$f" >/dev/null || { echo "$f: not one JSON object, left as it is" >&2; exit 1; }
  # fj 0.7.0 rejects a file without "hosts": its empty shape, then the file's own keys, then the alias,
  # then the token from before the move filed under the new host, if there is one and the new host has none
  jq '{hosts: {}, aliases: {}, default_ssh: []} + . | .aliases["git.thodkatz.ts.net:222"] = "git.thodkatz.ts.net"
      | if .hosts["git.thodkatz.ts.net"] == null and .hosts["git.thodkatz.com"] != null
        then .hosts["git.thodkatz.ts.net"] = .hosts["git.thodkatz.com"] else . end' "$f" > "$f.new"
  mv "$f.new" "$f"
  if jq -e '.hosts["git.thodkatz.ts.net"]' "$f" >/dev/null; then echo "token: in place"
  else read -rsp 'forgejo token: ' t && echo && printf %s "$t" | fj -H git.thodkatz.ts.net auth add-token; fi )
fj -H git.thodkatz.ts.net whoami        # "currently signed into thodkatz@git.thodkatz.ts.net"
```

Check: `fj repo view` in a clone of a private repo prints it. The laptop reaches caddy's 443 over the tailnet, and
trusts its `tls internal` root CA already (selfhosted's `docs/guides/network-and-caddy.md`). Afterwards the old
`git.thodkatz.com` entry in `keys.json` can go.

The nixed guests differ: they reach forgejo's https only on 8443, and nixed writes their alias and pins the host key
itself (nixed #50, #51; `docs/knowledge/fj-ssh-port-alias.md` there), so in a guest only the token is by hand,
filed under `git.thodkatz.ts.net:8443` (`fj -H git.thodkatz.ts.net:8443 auth add-token`, or the old entry copied
there, as above).

## Code

Extensions aren't auto-installed (locally or on remote hosts) — install them on demand:

```shell
cat ./code/extensions.txt | xargs -L1 code --install-extension
```

For a remote SSH host, run the same command from a terminal on the remote (e.g. VS Code's
integrated terminal once connected), or use the `Remote-SSH: Install Local Extensions in SSH
Host...` command from the Command Palette.

After installing/removing extensions locally, run `./code/sync-extensions.sh` to refresh
`extensions.txt` from what's currently installed.
