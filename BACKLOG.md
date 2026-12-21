# Backlog

Deferred items. One item each, about three lines at most: the item, where it came from (PR, review thread, spec),
and why it waits. The PR that fixes an item deletes its line.

## Next

Due soon: what someone said to do next, and what waits on the user. Keep it short.

<!-- - <item> — from <investigation / review / handoff>; <waits on the user: what> | <due: why soon>. -->
- fleet's dashboard as an fzf list that lands on the agent (nixed's any-host S2c, Clarifications 32, 33), live: the
  user liked its look (2026-12-21) and asked for one window per host, the pick moving the guest's client, and titled
  columns (Clarification 33). On the laptop: a pull, `tmux kill-session -t fleet` and `fleet`, then pick an agent on
  each host: the view stays on the host's window, the guest's tmux there on the agent; `fleet --local` on a host the
  same; dwm's one fleet terminal on tag 5 after its pull and build. Handed over as a throwaway script in nixed's main
  checkout; waits on the user.
- Claude Code's status line after PR #14, now that agent-methodology#177 (the hook that runs the renderer) has
  merged. A session: check `claude/dot-config/agent-methodology/statusline-render` against the hook as merged
  (`AGENT_STATUSLINE_RENDER`, the path `~/.config/agent-methodology/statusline-render`, `AGENT_SL_PLAIN`, `AGENT_SL_CTX`,
  `AGENT_SL_BUDGET`, where its stderr goes) and fix what differs, as a direct commit. The user, per
  machine: on the laptop `git pull`, `mkdir -p ~/.config/agent-methodology`, `stow -t "$HOME"
  --dotfiles -R claude` and the pinned `npm install` (`README.md`, *Install*); in a guest the three lines of `README.md`,
  *Claude Code's status line*; then look at the line: only they can judge it. If its last line runs past the terminal's
  edge (our boxes take up to 47 columns, claude-powerline keeps 45 free), set `display.widthReserve` in the config —
  from PR #14 and its review (finding 9); waits on the user.
- A gruvbox theme for Claude Code itself, the other half of what the user asked for with the status line (2026-11-15):
  `claude/dot-claude/themes/gruvbox.json` (`base: dark` plus `overrides`; the token names are in
  code.claude.com/docs/en/terminal-config.md, *Create a custom theme* and *Color token reference*), picked with `/theme`;
  their theme is plain `dark` now. Its own small change in the `claude` package — from PR #14's handoff; due: asked for,
  not built.
- The status line on the hosts and in every guest without hand setup, a change in nixed (the user asked how,
  2026-11-15): `modules/home.nix` links the renderer with `linkDotfile` as it does `fleet` (thinkcentre and nixos, one
  switch each) and installs the pinned claude-powerline; `microvms/guest/base.nix` does the same for the guests, where a
  guest whose `/workspace` is one project has no `/workspace/dotfiles` to link from, so nixed has to carry the renderer
  there. To check first: that the renderer finds its config through home-manager's link, and that Claude Code on a host
  runs `statusline.sh` outside a methodology repo — from PR #14's session; after #14 and agent-methodology#177.

## Unscheduled

<!-- - <item> — from <PR #n / review thread / spec Inputs for>, waits because <reason>. -->
- `tests/statusline.bats`' two "without claude-powerline" tests fail where claude-powerline sits in bash's own
  directory (a guest with it system-wide: `/run/current-system/sw/bin`): `NO_PL_PATH` drops that directory, and bash
  with it (exit 127). Seen in agentvm-repos, 2026-12-20, on master too — from S2c's session; waits: not S2c's.
- Spinner verbs for Claude Code (`spinnerVerbs` in the settings), offered to the user with the status line and not asked
  for — from PR #14's handoff; waits on the user: whether they want them.
- Two gotchas in `docs/knowledge/claude-code-appearance.md` belong in agent-methodology's `tooling-gotchas.md`, being
  about Claude Code and bash in any repo: a `! <command>` prints escape codes as text (show colours in a
  `tmux display-popup -E`), and `$'\ue0b0'` follows the locale while the Write tool turns `\ue0b0` into the glyph (write
  the bytes). Carry them as a change there, then cut them from the note — from PR #14's review (finding 20).
- repos-pull's vault layout collides when a folder of repos has worktrees itself: `<folder>/.claude/worktrees/r`
  and the repo `<folder>/r`'s worktrees both map to `worktrees/<folder>/r/`. Older than the notes going back;
  waits: no such tree yet.
- The bash gotcha in `docs/knowledge/bash-kill-setsid-group.md` (bash's `kill -- -<pid>` misses a group a child
  made with `setsid`) belongs in agent-methodology's `tooling-gotchas.md`, being about bash in any repo. Carry it
  there as a change, then cut the note to a pointer — from the 2026-12-08 session.
- `tests/statusline.bats` 85–86 ("without claude-powerline…", "claude-powerline off the PATH…") fail in a nixed
  guest. claude-powerline is in `/run/current-system/sw/bin` there (nixed#57), the folder of every system tool, so
  dropping it from PATH leaves `render` without its tools (exit 127). The tests want a stub PATH without the
  tool, not one without its folder. Seen 2026-12-08, not caused by repos-pull's change; waits: the laptop runs
  them fine, presumably (not checked).
