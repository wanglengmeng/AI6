# Calls and voicemail

Applies to every SDK board exposing the documented QuecOpen voice/audio ABI.
There is one active SIM/protocol stack. Physical SIM selection remains an AT
operation; this package does not start DSDS or probe PS1. No modem firmware,
calibration, NVRAM or MCF partition is written.

On GEM6xxx, `ql-voice` is a default native SDK package, and this WebUI has an
explicit dependency on it, `mtk_phonecall_ioplugin` and `libspeech_drv`. LG6151M
and CyberCPE presets also select `ql-voice`; they must not omit the runtime
`libqlvoice.so` required by the existing dynamic adapter. A missing library
reports the call interface as unavailable before IMS registration is evaluated.
This packaging fix shares the supported native voice/audio path across boards;
it does not establish operator IMS provisioning or hardware audio compatibility.
The separate DSDS library exposes a different ABI and is not interchangeable
with `libqlvoice.so`; enabling DSDS does not add dual-SIM calling to this UI.

## Control and history

One worker owns `ql_voice_init`, dial/answer/hangup/DTMF and normal shutdown
(`ql_voice_call_status_cb(NULL)`, IMS callback removal, `ql_voice_deinit`). Vendor
callbacks only enqueue copied events. The HTTP event loop remains responsive
when a vendor call blocks; the existing 30-second watchdog bounds recovery.
The SDK's unused call-control ID argument remains 0; multiple simultaneous calls
are not presented as independently controllable.

Calls are grouped by the same `canonicalNumber()` used for SMS, newest group
first, records newest first within date groups. Unknown numbers form their own
group. Duration starts on the native **active** event and uses a monotonic clock,
not wall-clock subtraction. Finished records persist whole seconds. UI timers,
history and recordings share MM:SS / HH:MM:SS and tabular numerals.

The atomic `/etc/39wrt-fwa-webui/voice.json` journal keeps up to 200 calls and 256
terminal operations, preserving unfinished work. Operation IDs have the current
16-hex journal epoch followed by 16 random hex characters. Pruning rotates the
epoch: existing IDs still return their saved result, while an evicted old ID is
rejected instead of placing another call. Interrupted operations remain unknown;
service restart never redials them.

## Same-origin live audio

`/api/callaudio` reuses the existing authenticated HTTPS origin, including its
accepted certificate. There is no second TLS listener or port 7683 handshake.
A root-only private SOCK_SEQPACKET endpoint carries token-authenticated PCM
between the CGI bridge and one managed audio child. Tokens travel in request
bodies and private sockets, never URLs, process arguments or persistent history.
The normal login, onboarding and same-origin checks protect every request. The
bridge checks the auth session's **boot-time** expiry and stops when it is revoked.

The browser requests microphone access synchronously under the user's click.
Permission refusal does not prevent hardware dial/answer. The idle permission
button immediately releases preflight tracks; an active session supports mute.
The audio claim waits for dial/answer admission and refuses a delayed permission
result if the call has already ended. Output gain defaults to 1. Existing device
speaker gain is read and retained (command 24; the SDK dispatcher omits command
12). Closing a tab, denied microphone access or failed media releases audio;
it does not silently hang up an otherwise active hardware call.

Downlink is streamed 16 kHz mono S16_LE. Uplink is 32 kHz mono S16_LE, 1280 bytes
per 20 ms frame, in five-frame HTTPS batches. Queues are bounded and stale frames
are dropped rather than accumulating latency. FIFO exchanges have bounded waits;
cancellation consumes an outstanding response before PLAY_STOP and M2M cleanup.
A four-second heartbeat renews the 15-second media lease. Downlink requests end
after 20 seconds and reconnect to the same token/worker within a three-second
grace period, before uhttpd's 30-second CGI timeout. No modem route restart or
second certificate exception occurs at these request boundaries.

## Automatic answer and recording

An incoming ringing call gets a monotonic 10,000 ms timer. Manual answer/reject
or remote disconnect cancels it. At expiry, the normal serialized worker issues
`ql_voice_answer(0)`. After the native active event, 1,000 ms elapses before
starting the greeting. Browser audio and voicemail workers are mutually exclusive.
The UI shows the actual automatic-answer state.

The supplied `files/AutoVoice.mp3` is installed at
`/usr/share/39wrt-fwa-webui/AutoVoice.mp3`. A validated regular file at
`/data/voicemail/greeting/AutoVoice.mp3` takes precedence. Bundled minimp3 decodes
MP3 without a new device runtime dependency; samples are converted to 32 kHz mono
S16_LE for M2M_SPEECH/PLAY_START/PLAY_DATA. After PLAY_STOP acknowledgement, a
100 ms monotonic delay precedes SPH record commands 20/34/21. Downlink rates
8/16/32/48 kHz are converted to standard 16 kHz mono, 16-bit RIFF WAV.

Recordings have a 300-second cap and a 32 MiB free-space floor. A non-empty result
is finalized by rewriting the 44-byte WAV header, fsync, atomic rename from `.part`
and directory fsync. An interrupted greeting produces no empty recording. If a
recording ends at its limit or fails while the auto-answered call is still active,
the broker submits one serialized hangup so an unattended call is not left open.

Storage is `/data/voicemail/records/<canonical-peer>/YYYYMMDD-HHMMSS_<peer>_<id8>.wav`.
Directory/file access uses openat/unlinkat, O_NOFOLLOW and strict names; an unmounted
`/data` fails closed. Reading status and startup reconcile missing files and pending
finalized WAVs. Reset and configuration-free upgrade clear `/data` under the SDK's
existing verified storage lifecycle. Keep-configuration upgrade retains it.
`/39wrt_info` remains outside this cleanup and retains device identity.

## Playback and API

The custom themed player uses SF Symbols, semantic tokens and reduced-motion
rules. Native audio controls are not exposed. Playback is single-owner, supports
pointer/keyboard seeking, and pauses for an incoming or outgoing live call.
Successful playback marks unread voicemail read. The same-origin authenticated
GET/HEAD `/api/voicemail?id=<call-id>` supports 206 byte ranges, suffix/open ranges,
416 and `?download=1`. Single voicemail, all voicemail for a peer, and complete
conversation deletion use custom confirmation dialogs and remove disk references.

RPC additions: `voice.voicemail.file`, `.read`, `.delete`, `.delete_all`,
`voice.conversation.delete`. Existing `voice.state`, `.operation`, `.dial`,
`.answer`, `.hangup`, `.dtmf`, `.audio.open`, `.audio.keepalive`, `.audio.close`
remain. API responses never contain audio tokens except the successful open reply.

## Verification

- `tests/voice/run.py <SDK root>`: real broker/native adapter with fake ABI,
  callback lifecycle, actual 10s/1s timers, manual control, journal idempotency,
  watchdog and shutdown, early SMS and format 6 callbacks, active-stack SIM identity.
- `tests/voice/media.py`: actual worker and supplied MP3 with FIFO/SPH fixtures,
  100ms transition, four sample rates, cancellation and semaphore release.
- `tests/voice/storage.py <SDK root>`: actual broker and Range CGI, 9,999-operation
  migration, expiry, pending-file recovery, delete, symlink rejection and data reset.
- `tests/calls.cjs`: production UI in Chromium/WebKit, desktop/mobile, Chinese,
  English and Japanese, grouped history, player, dialogs and microphone refusal.
- `tests/auth-streams.cjs`: actual fetch wrapper, EOF/error/cancel/logout cleanup.

These simulations do not replace incoming-call testing, operator-specific IMS
acceptance, or a physical NSA registration with an NR secondary carrier. See the
release audit report for measured physical coverage and remaining limitations.

minimp3 upstream: https://github.com/lieff/minimp3/blob/master/minimp3.h
Vendored header SHA-256: eb4b44812cfe77a358aa1820462cc877473a8d97206009ebecd18b60a123875a
License: CC0-1.0, `docs/licenses/minimp3.txt`. Supplied greeting is the user's asset.

## Calls workspace (1.1.4-r8)

Calls share one responsive list/detail workspace. Below 48rem the list and
detail alternate with an explicit back action. Avatar columns do not depend
on number length. Search, keyboard context menu, pointer context menu and
touch hold share the same conversation actions. The voicemail delete button
is inside its player, with an accessible keyboard/pointer range.

The ringing call and global incoming notice both offer manual voicemail. This
uses the exact same queued answer, one-second active wait, greeting and
recording path as ten-second automatic answer. Reservation precedes native
answer and rejects browser audio until cancellation. Invalid or repeated
commands cannot cancel recording. DTMF opens a dismissible popover; hangup is
a filled danger action. Idle microphone errors are cleared when the call ends.

The reducer binds provisional ID 0 and a later native ID to the sole live call
for documented continuation events, retaining its number and monotonic clock.
Distinct new incoming events remain separate. Never-connected history omits
duration; old records with unavailable timing are not reconstructed.

Startup reconciles both journal references and files. Valid orphan WAVs are
recovered as unread voicemail without inventing call-connected times. Stale
.part files are removed only before workers start. Traversal is bounded to
2048 entries and 200 history rows, uses verified directory descriptors, and
never follows links or touches the greeting directory.

The SDK asset collection lacks phone.down.fill, mic.slash.fill, and
circle.grid.3x3.fill. The imported phone.down, microphone and keyboard assets
are used with explicit accessible action names/pressed state. Source hashes
remain in icon-manifest.json; no business icon was redrawn by hand.
