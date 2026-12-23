#!/usr/bin/env zsh
# =============================================================================
# Live Ping (liveping.sh)
# =============================================================================
# Author: Pablo Meniño
# Source: https://github.com/pablomenino/liveping
# License: GPLv3 (see the LICENSE file)
# SPDX-License-Identifier: GPL-3.0-only
# Description: Continuous ping monitor with a live statistics panel (packet
#              loss, RTT, outages) below the log lines. Logs every check to
#              plain text and CSV, and sends desktop notifications and audio
#              alerts on state changes.
#
# Usage:
#   liveping.sh                       # Use the values in liveping.cfg.
#   liveping.sh [target]              # Custom target.
#   liveping.sh [target] [interval]   # Custom target and interval (seconds).
#   liveping.sh -c FILE [...]         # Use another configuration file.
#   liveping.sh -h                    # Show help.
#   liveping.sh -v                    # Show version.
#
# Default values are in liveping.cfg, next to this script.
# This is a Zsh script: run it directly or with "zsh", not with "sh" or "bash".
# =============================================================================

if [ -z "$ZSH_VERSION" ]; then
  echo "Error: Live Ping needs zsh. Run it directly: ./liveping.sh" >&2
  exit 1
fi

emulate zsh
zmodload zsh/datetime || exit 1   # EPOCHSECONDS and strftime.
zmodload zsh/system || exit 1     # syswrite: draws the panel in a single write.

APP_NAME="Live Ping"
APP_VERSION="1.0.0"
APP_AUTHOR="Pablo Meniño"
APP_URL="https://github.com/pablomenino/liveping"

SCRIPT_NAME="${0:t}"
SCRIPT_DIR="${0:A:h}"             # Real directory, also if run from a symlink.

# =============================================================================
# Configuration
# =============================================================================

# Values used if they are not set in the configuration file.
TARGET="8.8.8.8"
INTERVAL=1.5
TIMEOUT_MS=1000
PING_OPTIONS=""
SHOW_PANEL=yes
RECENT_CHECKS=20
LOSS_WARNING=5
LOG_ENABLED=yes
LOG_DIR="$HOME/Syslog/liveping"
NOTIFICATIONS=yes
SOUND=yes
SOUND_FILE="/System/Library/Sounds/Glass.aiff"

die() {
  echo "Error: $1" >&2
  exit 1
}

usage() {
  cat <<HELP
$APP_NAME v$APP_VERSION - Ping monitor with a live statistics panel.

Usage: $SCRIPT_NAME [-c FILE] [target] [interval]

  target     Host to monitor (default: $TARGET)
  interval   Check interval in seconds (default: $INTERVAL)
  -c FILE    Configuration file (default: liveping.cfg next to the script)
  -h         Show this help
  -v         Show version

© $APP_AUTHOR - $APP_URL
HELP
}

# ---- Command line options --------------------------------------------------
config_file=""
show_help=0
while getopts ":c:hv" option; do
  case "$option" in
    c) config_file="$OPTARG" ;;
    h) show_help=1 ;;
    v) echo "$APP_NAME v$APP_VERSION"; exit 0 ;;
    :) die "option -$OPTARG needs a value." ;;
    *) die "unknown option -$OPTARG. Use -h for help." ;;
  esac
done
shift $(( OPTIND - 1 ))

# ---- Load the configuration file -------------------------------------------
if [[ -n "$config_file" ]]; then
  [[ -r "$config_file" ]] || die "cannot read configuration file: $config_file"
else
  config_file="$SCRIPT_DIR/liveping.cfg"
fi
if [[ -r "$config_file" ]]; then
  source "${config_file:A}" || die "invalid configuration file: $config_file"
fi

if (( show_help )); then
  usage
  exit 0
fi

(( $# <= 2 )) || die "too many arguments. Use -h for help."
target="${1:-$TARGET}"
interval="${2:-$INTERVAL}"

# From here, use "." as decimal separator (needed to read and print the RTT).
export LC_NUMERIC=C

# ---- Validate values -------------------------------------------------------
is_number() { [[ "$1" == (<->(|.<->)|.<->) ]] }

[[ "$target" == [[:alnum:]:]* && "$target" != *[^[:alnum:]._:%-]* ]] || die "invalid target: $target"
is_number "$interval" && (( interval > 0 )) || die "invalid interval: $interval"
[[ "$TIMEOUT_MS" == <1-> ]] || die "invalid TIMEOUT_MS: $TIMEOUT_MS"
[[ "$RECENT_CHECKS" == <1-> ]] || die "invalid RECENT_CHECKS: $RECENT_CHECKS"
is_number "$LOSS_WARNING" || die "invalid LOSS_WARNING: $LOSS_WARNING"
for name in SHOW_PANEL LOG_ENABLED NOTIFICATIONS SOUND; do
  [[ "${(P)name}" == (yes|no) ]] || die "$name must be yes or no."
done

# ---- Ping command ----------------------------------------------------------
command -v ping >/dev/null || die "ping not found in PATH."
if [[ "$OSTYPE" == darwin* ]]; then
  ping_timeout=$TIMEOUT_MS                        # macOS: milliseconds.
else
  ping_timeout=$(( (TIMEOUT_MS + 999) / 1000 ))   # Linux: seconds.
fi
ping_command=(ping -c 1 -W $ping_timeout ${(z)PING_OPTIONS} "$target")

# ---- Alerts: only if the macOS tools are available -------------------------
command -v osascript >/dev/null || NOTIFICATIONS=no
command -v afplay >/dev/null && [[ -r "$SOUND_FILE" ]] || SOUND=no

# =============================================================================
# State
# =============================================================================

typeset -i sent=0 received=0 outages=0 rtt_count=0 recent_lost=0
typeset -a recent=()                 # Last results: 0 = reply, 1 = lost.
typeset -F rtt_sum=0 rtt_min=0 rtt_max=0 rtt_prev=0 jitter_sum=0
typeset -i start_time=$EPOCHSECONDS
typeset -i panel_lines=0             # Panel lines currently on screen.
typeset -i panel_enabled=0 term_columns=80
typeset -a log_lines=()              # Log lines to print for this check.
last_state="UP"
current_state=""
rtt=""

typeset -i tty_fd=-1                 # Copy of the terminal, to read its size.
if [[ "$SHOW_PANEL" == yes && -t 1 ]]; then
  panel_enabled=1
  exec {tty_fd}>&1
fi

# ---- Text styles -----------------------------------------------------------
reset=$'\e[0m' bold=$'\e[1m' dim=$'\e[2m' eol=$'\e[K'
red=$'\e[31m' green=$'\e[32m' yellow=$'\e[33m' gray=$'\e[38;5;240m'

# ---- Logo ------------------------------------------------------------------
logo=(
  "───── L I V E ─────"
  "█▀▀█ ▀█▀ █▄  █ █▀▀▀"
  "█▄▄█  █  █ █ █ █ ▀█"
  "█    ▄█▄ █  ▀█ █▄▄█"
)
# Colors of each logo line: blue gradient while UP, red while DOWN.
logo_up=("$bold" $'\e[38;5;45m' $'\e[38;5;39m' $'\e[38;5;33m')
logo_down=("$bold" "$red" "$red" "$red")

# The logo needs UTF-8: without it, "─" counts as more than one character.
probe="─"
typeset -i utf8=$(( $#probe == 1 ))

# =============================================================================
# Functions
# =============================================================================

# ---- Logs ------------------------------------------------------------------
if [[ "$LOG_ENABLED" == yes ]]; then
  mkdir -p "$LOG_DIR" || die "cannot create log directory: $LOG_DIR"
  log_file="$LOG_DIR/$(strftime '%Y%m%d_%H%M%S' $start_time)_liveping_${target}.log"
  log_file_csv="${log_file:r}.csv"
  echo "date,time,status,target,rtt" >> "$log_file_csv" || die "cannot write to $LOG_DIR"
fi

# Write one result to the plain text and CSV logs.
# Usage: log_result <status> <rtt>
log_result() {
  [[ "$LOG_ENABLED" == yes ]] || return 0
  local now=$EPOCHSECONDS
  echo "$(strftime '%Y/%m/%d %H:%M:%S' $now) - Status: $1 - Host: $target - RTT: $2 ms" >> "$log_file"
  echo "$(strftime '%Y/%m/%d,%H:%M:%S' $now),$1,$target,$2" >> "$log_file_csv"
}

# ---- Alerts ----------------------------------------------------------------
# Usage: send_alert <message> <subtitle>
send_alert() {
  if [[ "$NOTIFICATIONS" == yes ]]; then
    osascript -e "display notification \"$1\" with title \"$APP_NAME\" subtitle \"$2\"" &>/dev/null &!
  fi
  if [[ "$SOUND" == yes ]]; then
    afplay "$SOUND_FILE" &>/dev/null &!
  fi
}

# ---- Statistics ------------------------------------------------------------
# Usage: update_stats <0 = reply, 1 = lost> [rtt]
update_stats() {
  (( sent += 1 ))
  (( $1 == 0 )) && (( received += 1 ))

  recent+=($1)
  (( recent_lost += $1 ))
  if (( $#recent > RECENT_CHECKS )); then
    (( recent_lost -= recent[1] ))
    shift recent
  fi

  # Only use valid numbers for the RTT statistics.
  is_number "$2" || return 0
  (( rtt_count == 0 || $2 < rtt_min )) && rtt_min=$2
  (( $2 > rtt_max )) && rtt_max=$2
  (( rtt_count > 0 )) && (( jitter_sum += $2 > rtt_prev ? $2 - rtt_prev : rtt_prev - $2 ))
  (( rtt_sum += $2, rtt_prev = $2, rtt_count += 1 ))
  return 0
}

# Set REPLY to the color for a packet loss percentage.
loss_color() {
  if (( $1 == 0 )); then REPLY=$green
  elif (( $1 < LOSS_WARNING )); then REPLY=$yellow
  else REPLY=$red; fi
}

# ---- Terminal --------------------------------------------------------------
# True if the panel can be drawn now: enabled and running in foreground.
panel_active() {
  (( panel_enabled )) || return 1
  local -a groups
  groups=($(ps -o pgid=,tpgid= -p $$ 2>/dev/null))
  (( $#groups != 2 )) || [[ "$groups[1]" == "$groups[2]" ]]
}

# Read the window width. Scripts do not get COLUMNS updated by Zsh.
update_columns() {
  local -a size
  size=($(stty size <&$tty_fd 2>/dev/null))
  [[ "$size[2]" == <1-> ]] && term_columns=$size[2] || term_columns=80
}

# Leave the terminal in its normal state (line wrap on, cursor visible).
finish() {
  (( panel_enabled )) && print -n $'\e[?7h\e[?25h\e[?2026l'
  exit $1
}

# ---- Live panel ------------------------------------------------------------
# Print log lines and redraw the panel below them.
# Usage: render <log line> [log line ...]
# To avoid flicker, the old panel is overwritten in place (never erased first)
# and everything is sent to the terminal in a single write.
render() {
  if ! panel_active; then
    print -rl -- "$@"
    panel_lines=0
    return 0
  fi
  update_columns

  local REPLY color_state=$red color_total color_recent line part frame
  local now="no reply" stats="N/A"
  local -i elapsed=$(( EPOCHSECONDS - start_time )) new_lines i
  local -F loss_total=$(( 100.0 * (sent - received) / sent ))
  local -F loss_recent=$(( 100.0 * recent_lost / $#recent ))
  local -a tint=("${logo_down[@]}") info=()

  if [[ "$current_state" == UP ]]; then
    color_state=$green
    tint=("${logo_up[@]}")
    now="N/A"
    is_number "$rtt" && printf -v now '%.1f ms' $rtt
  fi
  loss_color $loss_total;  color_total=$REPLY
  loss_color $loss_recent; color_recent=$REPLY

  # Statistics: one entry per panel line.
  local host="$target"
  (( $#host > 32 )) && host="${host[1,29]}..."
  printf -v part '%s%-4s%s %s%s%s   %s' "${color_state}${bold}" "$current_state" "$reset" \
    "$bold" "$host" "$reset" "$now"
  info+=("$part")
  printf -v part '%sTime%s   %02d:%02d:%02d   %sInterval%s %ss   %sOutages%s %d' "$dim" "$reset" \
    $(( elapsed / 3600 )) $(( elapsed % 3600 / 60 )) $(( elapsed % 60 )) \
    "$dim" "$reset" "$interval" "$dim" "$reset" $outages
  info+=("$part")
  printf -v part '%sLoss%s   %s%.1f%%%s total (%d/%d)   %s%.1f%%%s last %d' "$dim" "$reset" \
    "$color_total" $loss_total "$reset" $(( sent - received )) $sent \
    "$color_recent" $loss_recent "$reset" $#recent
  info+=("$part")
  (( rtt_count )) && printf -v stats '%.1f min  %.1f avg  %.1f max  %.1f jitter (ms)' \
    $rtt_min $(( rtt_sum / rtt_count )) $rtt_max \
    $(( rtt_count > 1 ? jitter_sum / (rtt_count - 1) : 0 ))
  info+=("${dim}RTT${reset}    $stats")

  # Start a synchronized update (ignored by terminals without support), hide
  # the cursor, and go back to the first line of the old panel.
  frame=$'\e[?2026h\e[?25l\r'
  (( panel_lines )) && frame+=$'\e['"${panel_lines}A"

  # Log lines. Each one clears what is left of the old line under it.
  for line in "$@"; do
    frame+="${eol}${line}"
    (( $#line % term_columns )) && frame+="$eol"
    frame+=$'\n'
  done

  # Line wrap is disabled while drawing, so every panel row uses one line.
  frame+=$'\e[?7l'
  if (( term_columns >= 80 && utf8 )); then
    # Full panel: box with the logo on the left and statistics on the right.
    local -i box=$(( term_columns < 88 ? term_columns : 88 ))
    frame+="${eol}${gray}╭${(l:21::─:)}┬${(l:$((box - 24))::─:)}╮${reset}"$'\n'
    for i in 1 2 3 4; do
      line="$info[i]"
      (( i == 1 )) && line="${color_state}●${reset} $line"
      # The right border uses an absolute column, so long text never moves it.
      frame+="${eol}${gray}│${reset} ${tint[i]}${logo[i]}${reset} ${gray}│${reset} ${line}"
      frame+=$'\e['"${box}G${gray}│${reset}"
      (( term_columns > box )) && frame+="$eol"
      frame+=$'\n'
    done
    # Footer: version and author on the left, source code URL aligned to the right.
    frame+="${eol}${gray}├${(l:21::─:)}┴${(l:$((box - 24))::─:)}┤${reset}"$'\n'
    frame+="${eol}${gray}│${reset} ${APP_NAME} v${APP_VERSION} ${dim}· ©${reset} ${APP_AUTHOR}"
    frame+=$'\e['"$(( box - $#APP_URL - 1 ))G${logo_up[3]}${APP_URL}${reset} ${gray}│${reset}"$'\n'
    frame+="${eol}${gray}╰${(l:$((box - 2))::─:)}╯${reset}"$'\n'
    new_lines=8
  else
    # Compact panel: narrow window or no UTF-8 support.
    local -i width=$(( term_columns < 65 ? term_columns - 1 : 64 ))
    frame+="${eol}${dim}${(r:$width::-:):--- Live Ping }${reset}"$'\n'
    for line in "${info[@]}"; do
      frame+="${eol} ${line}"$'\n'
    done
    new_lines=5
  fi

  # Clear anything below, restore wrap and cursor, end the synchronized update.
  frame+=$'\e[J\e[?7h\e[?25h\e[?2026l'

  syswrite -- "$frame"
  panel_lines=$new_lines
}

# =============================================================================
# Main loop
# =============================================================================

trap 'finish 130' INT
trap 'finish 143' TERM
trap 'finish 129' HUP

echo "$APP_NAME - Monitoring: $target..."
echo ""

while true; do
  timestamp=$(strftime '%Y/%m/%d %H:%M:%S' $EPOCHSECONDS)

  # Run a single ping and capture the output.
  if ping_output=$("${ping_command[@]}" 2>/dev/null); then
    current_state="UP"

    # Extract RTT from the ping output.
    rtt=""
    [[ "$ping_output" == *time=* ]] && rtt="${${ping_output#*time=}%%[^0-9.]*}"

    update_stats 0 "$rtt"
    log_lines=("$timestamp | $target | Status: UP | RTT: ${rtt:-N/A} ms")
    [[ "$last_state" == DOWN ]] && log_lines+=(">>> Connection restored with $target!")
    render "${log_lines[@]}"
    log_result UP "${rtt:-N/A}"

    [[ "$last_state" == DOWN ]] && \
      send_alert "${timestamp}: Connection restored with $target" "Status: ONLINE"
  else
    current_state="DOWN"
    rtt=""

    update_stats 1
    log_lines=("$timestamp | $target | Status: DOWN")
    if [[ "$last_state" == UP ]]; then
      (( outages += 1 ))
      log_lines+=(">>> Connection lost with $target!")
    fi
    render "${log_lines[@]}"
    log_result DOWN "N/A"

    [[ "$last_state" == UP ]] && \
      send_alert "${timestamp}: Connection lost with $target" "Status: OFFLINE"
  fi

  last_state="$current_state"
  sleep "$interval"
done
