# Copying in tmux on a host or a guest doesn't reach the laptop's clipboard

Found 2026-12-07 (tmux 3.8 in a nixed-microvm guest, mosh 1.4.0 source), on the user's report: a copy in a Claude Code
session sometimes couldn't be pasted anywhere on the laptop.

- **The copy travels as OSC 52**: tmux writes `\e]52;<selection>;<base64>` to its terminal, which hops back
  (ssh, mosh, a tmux in between) to the laptop's alacritty, which sets the clipboard (alacritty's `osc52` default,
  `OnlyCopy`). Claude Code inside tmux copies with `tmux load-buffer -w -` (strings in its binary, 2.1.322).
- **mosh drops tmux's own copies**: tmux writes the selection empty, `\e]52;;…`, and mosh 1.4.0 forwards only
  `\e]52;c;…` (`Dispatcher::OSC_dispatch`, `src/terminal/terminalfunctions.cc`). Over ssh it arrived, over mosh it
  didn't: the "sometimes". Fixed in both `tmux.conf` and `guest.conf` with
  `terminal-overrides ',*:Ms=\E]52;c%p1%.0s;%p2%s\007'`.
- **`%p1%.0s` is needed**: `Ms=\E]52;c;%p2%s\007`, the form most often quoted, makes tmux 3.8 send nothing at
  all. ncurses has to consume parameter 1 first.
- **The guest's `set-clipboard` was tmux's default, `external`**, which drops a program's own OSC 52 in a pane
  (vim, a CLI that writes the sequence itself); `guest.conf` sets `on`, as `tmux.conf` does.
- **How it was checked**: a throwaway server (`unset TMUX; tmux -L <name> -f /dev/null new -d`, then `source-file`
  the config), a client attached under `TERM=alacritty script -qfc "tmux -L <name> attach" <out>`, then
  `printf x | tmux -L <name> load-buffer -w -` and `grep -ao $'\e]52;[^;]*;' <out>`. Not tried end to end
  through a real mosh link from a guest.
