# About this device

The authenticated `/api/about` endpoint is read-only. Empty POST and JSON-RPC
`about.get` with an empty object of parameters are accepted. No client-selected
commands, paths or identity setters are accepted. Responses are `no-store`.

## Sources

* Manufacturer, model, full SN and MAC: `/39wrt_info/DeviceInfo` once the expected
  partition is mounted. While the partition is pending, leave these fields null.
  On systems without that partition only, retain the existing ROM/config fallback.
  Air6 instead uses `/var/run/39wrt-air6-factory/DeviceInfo`, regenerated from the
  validated raw1 record; it never substitutes the legacy persistent identity file.
* Current IMEI and module model: fixed `AT+CGSN` and `AT+CGMM` queries through the
  authenticated local AT broker. Never substitute a DeviceInfo IMEI, saved custom
  IMEI, build target or previous successful response. A 15-digit nonzero readback
  is displayed as reported, including a user-customized value; this read-only path
  does not apply the identity setter's checksum policy.
* Firmware version: `DISTRIB_DESCRIPTION` in `openwrt_release`.
* Firmware build time: `Package Time` from `/rom/etc/quectel-project-version`.
  Only if the ROM file is absent, read `/etc/quectel-project-version`. This is the
  firmware package time, not this UI package's installation time or kernel date.
* Baseband version and build time: fresh `cellular.device.baseband` native telemetry
  (the SDK device-management API). Date/time values are displayed without invented
  timezones or conversions. Missing and stale fields remain null.

## Storage

`/overlay` and `/data` must be distinct, exact mounted filesystems. A plain directory,
bind/shared filesystem or temporary RAM filesystem is not presented as dedicated
storage. Check mount identity again after `fstatvfs`; mount changes invalidate the
sample. Read-only mounted storage can still report its capacity.

Use `f_frsize` (or `f_bsize` when zero). Total = blocks × unit; free = bfree × unit;
used = total − free. Percentage = used / total × 100. The separate diagnostic
`avail_bytes` excludes reserved blocks and is not mixed into the progress ratio.
All numbers use 64-bit arithmetic and must fit JavaScript's safe integer range.
For consistency with System Upgrade, displayed MB means bytes / 1,048,576, with
one decimal. Units remain MB at all sizes; values are never promoted to GB.

## Lifetime and presentation

One root-owned single-flight lock bounds concurrent requests. Busy callers receive
503. Socket ownership and peer UID are verified; broker request IDs are fresh;
unfinished jobs are cancelled when their local deadline expires. Total CGI lifetime
is capped at six seconds. There is no persistent identity cache.

The page uses existing SettingsGroup/SettingsRow, AppIcon and theme tokens. It has
ten fixed information rows, two storage cards and one page-level main/h1 supplied
by the application shell. Long identifiers wrap in full. Three application
languages are supported. Missing values show an em dash, not zero; unknown storage
does not announce a zero-percent progress bar.

Refresh every 15 seconds while visible, serialize requests, abort on hide/unmount,
and refresh immediately on return/online. Clear old data on failure or resume.
503 retries after two seconds. Local simulation and automated fixture results
are separate from physical device acceptance.

Air6 also exposes later activation after a user chooses to defer during setup.
The activation card distinguishes a valid license with RF still pending from a
fully ready result. Polling continues in that pending state with the dialog closed.
Activation failure leaves the management session and its services available.
