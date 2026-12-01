#!/usr/bin/env bats
# screen-layout (scripts/dot-local/bin/screen-layout) against a stub xrandr (tests/stub) answering from
# tests/fixtures/xrandr-*, with -n: the xrandr and feh commands it would run. Run from the repo root: bats tests/

setup() {
  ROOT=$(cd "$BATS_TEST_DIRNAME/.." && pwd)
  export PATH="$ROOT/tests/stub:$PATH" HOME=/home/t
  land=/home/t/repos/personal/dwm/best_wallpaper_jazz_2.png port=/home/t/.local/share/wallpapers/musashi.jpg
}

layout() { XRANDR_FIXTURE=$ROOT/tests/fixtures/xrandr-$1 run "$ROOT/scripts/dot-local/bin/screen-layout" -n; }

@test "Philips and ThinkVision: the Philips primary, the ThinkVision on its right in portrait, with the portrait wallpaper" {
  layout philips-thinkvision
  [ "$status" -eq 0 ]
  [ "$output" = "xrandr --output DP-1-2 --auto --primary --pos 0x0 --rotate normal --output DP-1-1 --auto --rotate right --right-of DP-1-2 --output eDP-1 --off --output HDMI-1 --off
feh --no-fehbg --bg-fill $land $port" ]
}

@test "ThinkVision and Dell: the ThinkVision primary, the Dell on its right in portrait, with the portrait wallpaper" {
  layout thinkvision-dell
  [ "$status" -eq 0 ]
  [ "$output" = "xrandr --output DP-3-2 --auto --primary --pos 0x0 --rotate normal --output DP-3-1 --auto --rotate right --right-of DP-3-2 --output eDP-1 --off --output HDMI-1 --off
feh --no-fehbg --bg-fill $land $port" ]
}

@test "one external monitor: it is the primary, the laptop's screen off" {
  layout philips
  [ "$status" -eq 0 ]
  [ "$output" = "xrandr --output DP-1-2 --auto --primary --pos 0x0 --rotate normal --output eDP-1 --off --output HDMI-1 --off
feh --no-fehbg --bg-fill $land" ]
}

@test "no external monitor: the laptop's screen alone" {
  layout laptop
  [ "$status" -eq 0 ]
  [ "$output" = "xrandr --output eDP-1 --auto --primary --pos 0x0 --rotate normal --scale 1x1 --output DP-1-2 --off --output HDMI-1 --off
feh --no-fehbg --bg-fill $land" ]
}
