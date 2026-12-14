# Cellular configuration integration

The network page reads and controls eight switches and network mode through `quectel-rg620-singal`. There are no browser-local defaults, hardware commands or durable preferences in the frontend.

`POST /api/cellular` is a same-origin CGI relay. Requests require `Content-Type: application/json` and an `Origin` matching the request's host (browsers send this automatically). OpenWrt uhttpd forwards Origin to CGI; arbitrary custom headers are not required. Requests are limited to 4096 bytes and these JSON-RPC 2.0 methods:

- `cellular.controls.index` with empty params: reads the persisted index directly, without connecting to the signal service or querying the modem. Returns only schema, revision and sanitized control values.
- `cellular.controls.get` with empty params.
- `cellular.controls.set` with the provider's whitelisted key, 0/1 (or the network-mode string), per-key revision and request ID.
- `telemetry.subscribe` for the single topic `cellular.configuration.controls`, with `interval_ms` 100–5000.

No arbitrary socket method, shell command, AT command or CORS permission is exposed. The relay uses the service's root-only local socket. This is the existing trusted-LAN WebUI model; same-origin protection is not authentication. A deployment that exposes management outside the trusted LAN must use its management authentication boundary.

The frontend receives a cached snapshot immediately, then notifications every 500 ms. This is delivery frequency, not eight independent modem queries per browser. The backend owns its shared sampling cadence. Each HTTP stream renews after 20 seconds; a 5-second liveness timeout reconnects without resetting switches. Hidden pages suspend subscriptions. Navigation only changes the routed view.

Unknown values use a distinct indeterminate thumb. Applied values use the custom on/off control. While saving, the thumb shows pending activity without moving to an unconfirmed value. Routine status captions (unknown, saved, confirming) are not rendered. Only a failed action initiated by this page produces a brief error message, outside the rows. A repeated network request uses the same operation ID. New/private browser windows need no localStorage.

SRS has no supported getter on the current vendor API: the provider applies an off default when no previous preference exists, then publishes the acknowledged state. Failure remains null; existing saved preferences are preserved. The UI never invents a default or labels an acknowledgement as independent readback. Other values are validated by native readback or persisted OpenWrt policy. Full provider protocol and recovery semantics are in the signal package's `docs/CONTROLS.md`.

## Network mode and first render

The mode selector uses the shared custom `AppSelect` combobox/listbox, with 自动 / 仅 4G / 仅 5G (`auto` / `only_4g` / `only_5g`). Selecting a different item immediately submits one revision-checked operation. There is no native select or extra apply button. The dropdown is disabled while a write is pending, storage is unavailable, or the live service is disconnected. The visible selection changes on confirmed notification. Keyboard, touch, outside-click and Escape behavior is shared with the rest of the UI.

On each page mount, the UI requests `cellular.controls.index` and opens its shared subscription in parallel. The file projection can render the persisted preference even while the subscription is unavailable. It is a cached preference, not a new modem measurement; writes wait for a live per-control revision. Once any live snapshot has arrived, a slower index response is ignored. Missing, malformed or unreadable indexes leave values unknown. No browser cache or localStorage is needed.

The index is atomically maintained by `quectel-rg620-singal`, not by WebUI. CGI only validates/project-reads it (16 KiB bound) with no-store headers. Factory defaults, strict 4G/5G semantics, verification and rollback are specified in the provider's `docs/CONTROLS.md`.

## Band groups

The locking page is board-independent and uses the provider's supported and verified active band arrays. Its group labels are 4G and 5G. Each group has a secondary 解除锁定 action that submits the entire supported array for that group and preserves the other group's observed selection. No additional apply or confirmation step is required. The action uses the same revision check, request deduplication, native readback and durable service index as individual switches. An already unrestricted group has its action disabled. Both groups block writes during a pending operation or when state/storage is unavailable. The last selected band in a group cannot be switched off. Routine reading/switching/confirming text is omitted; failures remain visible.

Neighbor reports on the metrics page consume the service's existing `radio.cells` and `radio.nr_neighbors` results. The native sources are `ql_nw_get_cell_info`, ECELL indications, and `ql_nw_get_errc_nr_meas_info`; neither `ql_nw_network_scan` nor `ql_nw_cell_band_scan` is used. Scrolling a neighbor table is a local presentation action. No mode change, disconnect or active scan is requested for missing LTE/NR data.

## Fixed metrics panels

Neighbor reports are always visible with five reserved rows, sticky column
headings and an independent scroll region. Short results leave blank rows.
The carrier panel shows PCC followed by activated SCCs in native slot order.
Unconfigured, inactive or unknown-state SCCs are hidden. The desktop uses one
to four flexible columns based on the visible count, without blank SCC slots.
Additional active SCCs scroll inside the same fixed-height desktop viewport.
Touch layouts use full readable carrier widths with horizontal swiping; carrier
details retain independent vertical scrolling.
Individual carrier fields also scroll without changing the panel height.
Each RAT has its own PCC/SCC strip, preserving separate NSA primary roles.
Native configured/inactive details remain in the service result, even though
those SCCs do not occupy the interface. A visible carrier has one status only.
Unknown states and serving-cell fallbacks never imply active aggregation.
Updates use stable native slot keys, never a page reload. The page's visible
section, carrier details and mobile carrier scroll position are retained when
carriers appear or disappear. Every column uses the same field order. Band, RSRP/SINR and bandwidth lead the
reading order; extended technical fields have quieter typography below them.
Shared card geometry, system fonts and tabular digits also apply to overview and
locking cards. Numeric values align right with units on their text baseline. CA, cell identity and primary band context come from
the signal service; the UI never joins RX/MEAS by array position. When CA is
unavailable a reported serving cell can fill a primary slot, without claiming
aggregation or supplying missing bandwidths. CSI is labelled as reporting
configuration, not a live channel quality measurement. All panels use the
shared theme, numeric typography and focus behavior; no details disclosure.
