# SMS

The Messages page and authenticated `/api/messages` endpoint are common to every
model. There is no board profile or model-name match. A root-local SMS worker
uses the SDK-provided `ql_sms.h` / `ql_sim.h` ABI when available and dynamically
loads the installed `libqlril.so`. Missing native capability is reported honestly;
it does not require the legacy Dashboard or Helper packages.

The UI groups inbound/outbound messages by normalized number. Chinese mobile
numbers with +86/0086 are folded only when the remaining number is a complete
11-digit mobile number. Foreign numbers, alphanumeric senders and short codes
remain distinct. Desktop right click, touch long press (cancelled by movement),
keyboard context-menu keys and the conversation action button open deletion.
Deletion requires confirmation. A failed outgoing message has a red retry button.
Retry changes the same message and moves it to the conversation tail with a new
time and sequence. It does not create a second bubble. Sent means modem submission
acknowledged, not an asserted delivery/read receipt.

Native modem calls execute in one persistent, supervised child process. The
vendor library is initialized once and reused, avoiding repeated MIPC client
registration. Each operation has a deadline; a stalled child is terminated. The main service never
blocks HTTP on a modem call. `ql_sms_set_pdu_recv_cb` signals new PDUs immediately;
the worker rechecks SIM identity before importing callback data. A 60-second
stored-PDU reconciliation covers missed indications, while older libraries without
a callback fall back to the original eight-second scan. SIM health is checked
every five seconds. The visible conversation view refreshes every 750 ms;
GSM 7-bit, UTF-16 and incoming concatenated messages are decoded. Sending uses
one PDU for up to 160 GSM septets or 70 UTF-16 code units, and up to 32 multipart
PDUs beyond that. A 16-bit concatenation header leaves 152 septets or 66 UTF-16
units per part; escape sequences and surrogate pairs are never split. The client
and server enforce the same UTF-8/body and part limits without truncation.
Confirmed parts and the concatenation reference are journaled, so an explicit
retry sends only the definitely failed suffix. Unknown submissions are not retried.

Both documented callback PDU variants (0 and 6) are accepted. Direct deliveries
arriving during library initialization are held until the first SIM binding;
changing the active SIM discards that old SIM's pending queue. This SDK uses one
active SIM stack. Physical switching remains under the user's AT controls.

Sending calls `ql_sms_send_pdu` directly. On a new active SIM, the optional native
AT service checks `CGSMS` once and repairs CS-only/preferred policy to PS preferred.
PS-only/preferred settings are retained. Failed checks are rate-limited and do
not block native SMS. Only a definite CMS 331 rejection can trigger an extra check
and one retry, and only if that check actually repaired the domain setting. No RF
reset or Internet bearer change is used for SMS recovery.

Each operation has a durable random ID. Repeating an ID returns its existing
result, while changing its payload is rejected. A child timeout, missing result
or a restart during submission produces `unknown`, never an automatic resend.
Only a definite failure offers instant retry. Before each native send/delete,
the active SIM identity is verified. Histories are separate for each SIM and
survive service restart and normal configuration-preserving upgrade.

The journal is under `/etc/39wrt-fwa-webui/sms` (0700 directory, 0600 files), with
atomic file replacement, fsync and a process lock. Writes stop on storage errors
or corruption rather than overwriting history. Limits are 2,000 messages, 10,000
operation tombstones and 8 MiB per SIM. Deletion removes exact saved PDU bytes
from modem storage before removing local history; an index is re-read before
deletion to avoid deleting a newly received message that reused that index.
Deleted-message operation IDs remain as tombstones to prevent replay. Tombstones
do not retain message text. Incoming fragments are merged up to 32 parts.

The public endpoint uses the shared same-origin, authenticated, first-password-
change gate. The internal Unix socket is 0600 and verifies the peer UID. No
message body or phone number is written to diagnostic logs. RPC methods are
`sms.state`, `sms.history`, `sms.mark_read`, `sms.send`, `sms.operation`, and
`sms.delete`. All operations after state require the returned SIM key. Mutation
operations additionally require a 32-hex operation ID.

The PDU decoder derives from the existing RG620 Helper (GPL-2.0-only). The codec
and SMS journal use GPL-2.0-only; UI and native/HTTP adapters use MIT. Alphabet and
PDU references: 3GPP TS 23.038 and TS 23.040.
