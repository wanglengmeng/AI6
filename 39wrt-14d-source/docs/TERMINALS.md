# WebUI terminals

AT 调试 (`#/toolbox/at`) and TTYD (`#/toolbox/ttyd`) are available on every board,
without device-capability or model gating. Both use the same locally bundled
xterm.js component and responsive panel. No CDN, iframe, external terminal port,
SSH service or `ttyd` package is required.

## Shell

The root-owned `39wrt-fwa-terminal` procd service allocates a separate POSIX PTY
and interactive `/bin/sh -l -i` for each page. There is no password prompt.
The fixed shell inherits a clean environment, `TERM=xterm-256color`, `/root` as
its working directory, and the configured terminal rows/columns. Resize reaches
the PTY using `TIOCSWINSZ`; job control, Ctrl+C, Ctrl+D, Tab and editors work as
they do in a local terminal. Each window has its own random 256-bit session key.

The browser uses POST JSON-RPC through `/api/terminal` on the existing WebUI
origin. The CGI forwards to a mode-0600 Unix socket at
`/var/run/39wrt-fwa-terminal.sock`. There is no TCP/UDP terminal listener.
Requests require matching Origin, JSON content type, and a device IP address or
the system hostname (also `.lan` / `.local`) as Host. Cross-site and DNS-rebinding
hosts are rejected. This is intentionally passwordless access through the
existing WebUI, not a separate authenticated terminal service.

Methods: `terminal.open`, `terminal.read`, `terminal.write`, `terminal.resize`,
`terminal.close`. Reads use monotonically increasing byte cursors and base64
bytes; the browser keeps the existing terminal DOM and parser. Writes carry an
increasing sequence number so a lost HTTP acknowledgement cannot replay input.
An uncertain write stops input instead of opening another shell automatically.
Read reconnects resume the same session and cursor.

Limits: eight sessions, 256 KiB output ring and 64 KiB input queue per session,
48 simultaneous local requests, one-second bounded output waits, 120 seconds
without a client request before orphan cleanup. Output overrun is explicitly
reported. Leaving the page closes the session; the deadline covers browser
crashes or lost close requests. Cleanup hangs up the PTY and terminates its shell.

## Native AT and command-line compatibility

The service speaks raw AT over the SDK's `/dev/adb_atci_socket`; it never invokes
`mipc_wan_cli`, a shell, or an AT command string through a shell interpreter.
atcid accepts only one ADB client and closes the previous connection, so all
participating clients must use the same queue.

The existing SDK `mipc_wan_cli --at_cmd` already negotiates the optional local
JSON-RPC broker at `/var/run/39wrt-dashboard-at.sock`. This package supplies that
backward-compatible endpoint (`at.info`, `at.submit`, `at.status`, `at.cancel`)
without depending on the old Dashboard or any other optional 39Wrt plugin.
Command-line behavior and binary remain unchanged. Without a broker the existing
CLI retains its native fallback. If another compatible broker already owns the
socket, the service leaves it alone and the CGI uses that provider; it takes over
only when the socket is absent or proven stale.

Commands are serialized across pages and CLI clients. Each submission has a
random request ID and broker instance ID. Duplicate IDs return the same result;
evicted results retain a ten-minute receipt and cannot cause resubmission during
that interval. Commands are never automatically retried after ambiguous failure.
Queue wait is capped at 30 seconds, modem execution at 300 seconds, with eight
queued commands, 24 retained results and a 256 KiB response cap per result.
Complete result lines are parsed across chunks; an ERROR is a modem result, not
a transport success falsely presented as OK. AT+ERFTX's initial acknowledgement
is distinguished from its final result.

Timeouts keep draining the current connection before allowing another command.
A marker in `/var/run/39wrt-fwa-at-pending.json` records only atcid's PID/start
time before a write, never command content. An interrupted connection or broker
restart quarantines uncertain results until atcid's old process is proven gone.
The service does not restart atcid, toggle RF, or reboot to clear uncertainty.
When stopping with an unresolved transaction, it also retains the stale broker
socket as a guard so the CLI cannot bypass quarantine through its native fallback.
Cancelling a queued command prevents sending; cancelling an already sent command
waits for its final result rather than pretending to reverse modem changes.

The AT console offers command history, cursor editing, Ctrl+C cancellation, and
single-command paste without submitting pasted newlines. It renders modem output
as text and does not interpret modem-supplied terminal escape sequences.
Interactive data-entry AT modes (for example a multipart SMS prompt) are outside
the single-command interface; ordinary command/result AT operations are supported.

## Touch and accessibility

Both pages provide 44-pixel touch targets for Ctrl+C, Ctrl+V (paste), Ctrl+X (the
actual terminal control key), Ctrl+D, Ctrl+L, Tab, Esc, arrows, Enter and keyboard
focus. Copy/paste is separate from terminal control keys. If browser clipboard
access is unavailable, an in-page text area supports native long-press paste and
selection/copy. Pasting into AT does not execute automatically.

The panel responds to its container and VisualViewport (including soft-keyboard
resize), light/dark appearance, and reduced-motion preferences. Expand/collapse
keeps the same terminal instance. Shell/AT pages are lazy-loaded; opening another
page does not download the terminal bundle.

## Bundled libraries

- [xterm.js 6.0.0](https://github.com/xtermjs/xterm.js), MIT, including its upstream
  third-party notices in `licenses/xterm.txt`.
- `@xterm/addon-fit` 0.11.0, MIT, `licenses/xterm-fit.txt`.
- [Terminal API](https://xtermjs.org/docs/api/terminal/classes/terminal/).

`tests/terminals.py` verifies isolated real PTYs, native-protocol AT fixtures,
queueing, idempotency, cancellation, timeout quarantine, recovery, and CGI origin
checks under ASan/UBSan. `tests/terminals.cjs` verifies the production frontend
with Chromium and WebKit across desktop/tablet/mobile layouts and touch controls.
Browser touch emulation is not physical phone-keyboard acceptance.
