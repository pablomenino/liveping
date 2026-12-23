# Live Ping

Ping monitor for the terminal with a live statistics panel. It prints one line per check, like `ping`, and keeps a panel below with the packet loss, RTT and outages. It also saves logs and alerts you when the connection goes down or comes back.

![Live Ping while the host is up](images/liveping-up.png)

The logo turns red while the host does not reply:

![Live Ping while the host is down](images/liveping-down.png)

## Features

- **Live panel** that stays below the log lines and updates on every check, without flicker.
- **Packet loss** for the whole session and for the last checks, to see how the connection is right now.
- **RTT:** current, minimum, average, maximum and jitter.
- **Outage counter** and time running.
- **Logs** of every check as plain text and CSV.
- **Desktop notification and sound** when the host goes down or comes back (macOS).
- **Configuration file** for the default values.

## Requirements

- **Zsh** 5.3 or later (included in macOS)
- **ping**, **ps** and **stty** (included in macOS and most Linux distributions)
- A terminal with UTF-8 and 80 columns or more for the full panel. Otherwise, a compact panel without the logo is shown.

Notifications and sounds only work on macOS. On other systems they are skipped.

## Installation

```bash
git clone https://github.com/pablomenino/liveping.git
cd liveping
./liveping.sh
```

To run it as `liveping` from any directory, add an alias to your `~/.zshrc`, with the path where you cloned it:

```bash
alias liveping="$HOME/liveping/liveping.sh"
```

A symbolic link in a directory of your `PATH` also works. The script still finds the `liveping.cfg` in its real directory.

> Live Ping is a Zsh script. Run it directly, not with `sh` or `bash`.

## Usage

```
liveping.sh [-c FILE] [target] [interval]
```

| Argument | Description |
|---|---|
| `target` | Host to monitor: name or IP address |
| `interval` | Check interval in seconds |
| `-c FILE` | Use another configuration file |
| `-h` | Show help |
| `-v` | Show version |

```bash
./liveping.sh                  # Use the values in liveping.cfg
./liveping.sh github.com       # Monitor another host
./liveping.sh github.com 5     # Check every 5 seconds
./liveping.sh -c office.cfg    # Use another configuration file
./liveping.sh github.com 5 &   # Run in background
```

Press `Ctrl+C` to stop. The last panel stays on screen as a summary.

The panel is hidden when running in background or when the output is redirected. If you bring it back with `fg`, the panel appears again.

## Configuration

The default values are in `liveping.cfg`, next to the script. The command line arguments have priority over it.

| Variable | Default | Description |
|---|---|---|
| `TARGET` | `8.8.8.8` | Host to monitor |
| `INTERVAL` | `1.5` | Check interval (seconds) |
| `TIMEOUT_MS` | `1000` | Time to wait for each reply (milliseconds). Rounded up to seconds on Linux |
| `PING_OPTIONS` | `-D` | Extra options for `ping`. On macOS, `-D` sets the "don't fragment" bit |
| `SHOW_PANEL` | `yes` | Show the live panel |
| `RECENT_CHECKS` | `20` | Checks used for the "last N" packet loss |
| `LOSS_WARNING` | `5` | Loss is yellow below this percentage, and red from it up |
| `LOG_ENABLED` | `yes` | Write the log files |
| `LOG_DIR` | `$HOME/Syslog/liveping` | Directory for the log files |
| `NOTIFICATIONS` | `yes` | Desktop notification on state changes (macOS) |
| `SOUND` | `yes` | Play a sound on state changes (macOS) |
| `SOUND_FILE` | `/System/Library/Sounds/Glass.aiff` | Sound to play |

The configuration file is loaded as shell code, so only use files that you trust.

## Panel

| Field | Description |
|---|---|
| **UP / DOWN** | State of the last check, with the target and the current RTT |
| **Time** | Time since Live Ping started |
| **Interval** | Check interval in use |
| **Outages** | Times that the host went from UP to DOWN |
| **Loss** | Packet loss of the session (lost/sent) and of the last checks |
| **RTT** | Minimum, average, maximum and jitter, in milliseconds |

Jitter is the average difference between one RTT and the next.

## Logs

Each run creates two files in `LOG_DIR`, with the date, time and target in the name:

```
20261223_103340_liveping_8.8.8.8.log
20261223_103340_liveping_8.8.8.8.csv
```

Plain text:

```
2026/12/23 10:33:40 - Status: UP - Host: 8.8.8.8 - RTT: 11.621 ms
```

CSV:

```
date,time,status,target,rtt
2026/12/23,10:33:40,UP,8.8.8.8,11.621
```

## License

Copyright © 2026 Pablo Meniño

Live Ping is free software, licensed under the [GNU General Public License v3.0](LICENSE). It comes with no warranty.
