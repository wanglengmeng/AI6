# System upgrade and HTTPS

The System Preferences upgrade page and authenticated `/api/upgrade` endpoint are available on every board. There is no UI capability allowlist. Firmware compatibility checks still apply.

A file is uploaded in chunks of up to 4 MiB to the root-owned, mode-0700 `/tmp/39wrt-fwa-upgrade` directory. The browser starts at 256 KiB and adjusts the size toward a one-second transfer, with at most fourfold growth per response and the server-advertised upper limit. This reduces repeated CGI/authentication overhead on fast links while retaining small requests on slow Wi-Fi; older servers remain compatible. Binary XMLHttpRequest transfers report byte progress during each chunk on Chromium and Safari; an acknowledged response still determines the next committed offset. Uploads are bounded by temporary storage and available memory. One staged job is allowed, with at most one chunk body held in memory under the staging lock. File names are display metadata, never paths or shell arguments. A job expires after one hour when the next API request checks it; reboot clears the entire temporary directory.

After upload, a detached worker checks archive structure, available extraction space and the firmware subtarget, then runs `sysupgrade -T` with `-n` only when the user chose to discard configuration. A native streaming preflight reads the SDK tar.gz once to check file types, flat paths, duplicates, size/count limits, tar headers/end markers, gzip CRC/length and `vendor_info`, without extracting image payloads. SDK regular-file GNU, POSIX and v7 headers are supported; archive extensions that override paths or sizes are rejected. OpenSSL computes the same full-file SHA-256 before and after native validation, with a child-local empty configuration that does not affect native signature verification. No native checks are skipped, cached or replaced. Metadata/signature trailers outside gzip remain in the original file for native checks. ZIP containers accept one `sysupgrade.bin`, optional `update.md` or three localized `update.<locale>.md` files, and an optional validated manifest. Signed private `.img` packages use the same ZIP container. Duplicate, unknown, oversized and non-flat entries are rejected. When native secure FOTA is enabled the original ZIP is passed to sysupgrade for its signature checks; otherwise its exact extracted sysupgrade image is validated. The public API never enables force or disables native signature validation.

A valid file remains staged if the user dismisses the confirmation. Starting requires the current job identifier and explicit confirmation. The worker checks the stored SHA-256 and repeats native validation before invoking `sysupgrade` for a settings-preserving upgrade, or `sysupgrade -n` when configuration retention is disabled. The upload records the user's explicit retention choice, defaulting to preservation. Repeated start requests for the same running job are idempotent. Existing platform upgrade, data cleanup and LED handling remain in sysupgrade.

Confirmation and upgrade waiting share one native modal dialog teleported to the document body. Its viewport backdrop, modal focus isolation and page scroll lock block the navigation and all other background content. Confirmation can be canceled; after launch, backdrop taps and Escape do not dismiss the wait. The confirmation displays the selected retention choice and explains that the router restarts, with an estimated 240-second countdown. The countdown uses a wall-clock deadline so background-tab throttling does not extend it. After the deadline, the page probes the FWA authentication endpoint and uncached home document every three seconds, with a three-second request timeout. Once both respond, it navigates to the home route with a full document reload. While offline it retains the global dialog and continues retrying. An Open Home button permits a direct attempt, including when a regenerated self-signed certificate needs browser approval. It never claims the countdown proves upgrade completion. Background authentication responses cannot replace the upgrade dialog with login. Timer and progress numerals use tabular figures with stable widths; reduced-motion preferences are honored.

The FWA uhttpd defaults explicitly enable `redirect_https=1` for new installs and package upgrades. HTTP port 80 redirects to HTTPS port 443. Standard uhttpd certificate generation remains in use; session cookies use Secure, HttpOnly and SameSite=Strict on HTTPS. The separate LuCI listeners are retained.

The SDK sysupgrade signed-FOTA path extracts into a unique temporary directory instead of the shared `/tmp/sysupgrade.bin`. Test/failure paths remove that directory; actual stage2 handoff retains it until reboot.

## Localized release notes

The confirmation dialog renders the selected UI language from the uploaded notes before flashing.
The current firmware card reads uploaded notes retained after a successful flash, falling back to
`/usr/share/39wrt-release-notes/current.json` bundled with the new firmware. Markdown never executes
raw HTML or loads external images. Signed-FOTA checks cover the entire uploaded ZIP, including notes.
The manifest binds the firmware SHA-256 and device target; a failed native validation cannot stage
current-version notes. Stage2 checks the raw firmware digest again and commits notes atomically only
after successful flashing. A later image without uploaded notes clears that dedicated cache.

The existing MT6990 reset and upgrade policy retains `/39wrt_info/`; this change does not remove or
repartition it. Air6 identity and factory credentials come exclusively from raw1, independently of
that volume. Settings-preserving upgrades retain the current root password, Wi-Fi configuration
and onboarding state. Factory reset and `sysupgrade -n` restore the raw1 SSIDs, wireless password
and initial management password, then require a new administrator password after successful login.
Modem activation is queried afresh and can be deferred for management access. Neither upgrade
mode restores or rewrites the module IMEI. Other model identity sources remain unchanged.

Build documentation and per-board three-language templates are in SDK `Update_Docs/README.md`.
