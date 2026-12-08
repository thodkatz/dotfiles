# Project knowledge index

<!-- One line per entry: [topic.md](topic.md) — the symptom or question, and the answer in brief. -->
- [claude-code-appearance.md](claude-code-appearance.md) — restyling Claude Code in a guest: the status line is agent-methodology's `statusline.sh` (the renderer is the way to restyle it), tweakcc can't patch `/nix/store` (read-only `erofs`), `! <command>` prints escape codes as text (show colours with `tmux display-popup -E`), `$'\ue0b0'` follows the locale (write `$'\xee\x82\xb0'`)
- [tmux-clipboard-osc52.md](tmux-clipboard-osc52.md) — a copy in tmux on a host or guest (Claude Code's too) can't be pasted on the laptop, sometimes: mosh 1.4.0 forwards only `\e]52;c;`, tmux writes `\e]52;;`; both configs set `Ms=\E]52;c%p1%.0s;%p2%s\007` (without `%p1%.0s` nothing is sent), the guest `set-clipboard on` (also what lets a `claudes` session started outside a repo, which has no `TMUX`, copy)
- [bash-kill-setsid-group.md](bash-kill-setsid-group.md) — a process started with `setsid … &` outlives the TERM trap meant to end it (bats hangs after a test): bash's `kill -- -<pid>` answers "No such process" for that group; `env kill -TERM -- -<pid>` works
