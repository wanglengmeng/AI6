# 管理权

`/system/access` provides root password changes, per-instance Dropbear settings
and root authorized public keys. This is a global feature with no board matcher.

The page uses `/api/access` (POST JSON-RPC 2.0), behind the same global
session and completed first-login password requirement as every other FWA API.
`access.status` and `access.get` read authenticated state. Mutations are
`access.password`, `access.ssh`, `access.key_add`, and `access.key_remove`.
Login/logout and initial password setup live at `/api/auth`; see AUTH.md.

Passwords are sent only in the JSON request body and the fixed `passwd root`
process's standard input, never in command arguments, URLs or logs. The system
stores its normal password hash. The input's temporary reveal/eye control only
changes browser presentation. Responses never contain a password or shadow hash.

SSH settings update `/etc/config/dropbear`, preserving unmanaged options and
existing sections. The interface list comes from UCI `network` interfaces.
An empty Interface means all addresses; GatewayPorts maps to Dropbear `-a`
(remote forwarding), and does not open firewall ports. PasswordAuth and
RootPasswordAuth remain independent stored settings. Existing RootLogin is
preserved and its disabled state is explained in the UI.

Writes use an exclusive operation lock, revision checks, staged UCI editing and
atomic file replacement. Uncommitted LuCI SSH changes are rejected. A reload is
checked against procd's running commands, ports and authentication flags. A
failed apply restores the previous configuration and reloads it. Down interfaces
with no addresses are valid and wait for the normal OpenWrt interface trigger.
The service's boot enablement and firewall rules are not rewritten. The rollback
is a bounded live-apply check, not a guarantee against a power loss mid-operation.

Public keys use Dropbear's `/etc/dropbear/authorized_keys` with mode 0600.
Ed25519, RSA and ECDSA wire formats are validated. New key types must also be
advertised by the installed `dropbearkey -h`, including its enabled ECDSA curves.
This capability check never uses the model name. Private-key input, duplicate
keys, invalid/truncated base64 and excess sizes are rejected. Existing comments,
options and unrecognized entries are preserved. Removal is an explicit action
and uses a revision plus an exact line digest. Keys are read on each SSH login;
editing keys does not restart SSH or disconnect existing clients.

Limits: 16 SSH instances, 64 newly managed keys, 64 KiB authorized_keys, 32 KiB
per import, 8–16 Unicode characters per new password (uppercase English, lowercase
English, digits and ASCII punctuation required), and five failed authentications
per minute. Initial login accepts legacy/default passwords up to 256 bytes.
All subprocess calls have fixed executable paths, argument arrays and deadlines.
No provider-specific or optional 39Wrt package is required.

Validation: `tests/access-backend.py` runs in a disposable ARM64 root filesystem
with the SDK's real Lua/nixio/UCI/passwd, and a service fixture; `tests/access.cjs`
checks the production frontend in Chromium and WebKit. Device verification uses
read-only calls and confirms that password, SSH and authorized-key files are
unchanged by installation.
