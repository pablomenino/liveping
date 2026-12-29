# Changelog

## [1.0.0] - 2026-12-23

First version.

### Added

- Continuous ping monitor with one log line per check and UP / DOWN state detection.
- Live panel below the log lines, updated on every check without flicker:
  - Packet loss of the whole session and of the last checks.
  - Current, minimum, average and maximum RTT, and jitter.
  - Time running, check interval and outage counter.
  - Text logo, blue while the host is up and red while it is down.
  - Footer with the version, author and source code URL.
- Compact panel for windows with less than 80 columns or without UTF-8.
- Panel hidden when running in background or when the output is redirected.
- Logs of every check as plain text and CSV.
- Desktop notification and sound when the host goes down or comes back (macOS).
- Configuration file (`liveping.cfg`) for the default values, and `-c FILE` to use another one.
- Target and interval as command line arguments, with priority over the configuration file.
- `-h` and `-v` options to show the help and the version.
