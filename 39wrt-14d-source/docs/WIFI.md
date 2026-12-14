# Wi-Fi configuration

The adapter discovers kernel AP netdevs with `^ra[0-9]+$`, `^rai[0-9]+$`, and
`^rax[0-9]+$`. It never reads a board profile. An interface must also map to an
AP section and an installed `mtkwifi` radio before configuration is allowed.
Unknown adapters remain visible as detected hardware but cannot receive writes.
There is no dependency on another 39Wrt plugin.

The navigation hides Wi-Fi and System preferences / Wi-Fi country when no matching
netdev exists. Independent mode exposes only discovered bands plus the mode
page. Linked modes expose one top-level Wi-Fi page. Additional APs can be selected
in independent mode; radio settings apply to the entire physical radio.

Independent 2.4/5 GHz: Open, OWE, WPA2-PSK, WPA/WPA2-PSK, WPA3-PSK,
WPA2/WPA3-PSK. Independent 6 GHz, unified, and MLO: OWE or WPA3-PSK only.
OWE/SAE enforce PMF; passwordless modes remove saved keys and WPS. Ordinary
configuration responses never include passwords. A logged-in administrator can
explicitly reveal the saved password through the separate on-demand method below.
Passwords are never stored in browser storage or passed in argv.
Keeping a saved key is explicit via an omitted password; changing to a keyed
mode without a valid saved key fails before any write.

Unified and MLO update only existing, mapped `ra0`, `rai0`, `rax0`. At least two
primary interfaces are required. MLO also requires the vendor MLD adapter,
EHT-capable PHYs, and EHT radio modes. Existing MLO groups that include additional
APs are protected from replacement. Leaving MLO materializes its effective SSID
and security before disabling the overlay, avoiding an unexpected old SSID.

Linked modes accept only SSID, security, password, and one shared power value.
Applying either mode enables participating primary APs and radios, sets every
participating channel to auto, and synchronizes power. Per-band writes are rejected
in both modes, including attempts through additional APs on the same radio.
Additional AP names and security are preserved. OWE hides the password field
with the shared expand/collapse animation.

The country page updates all detected radios together, resets channels to auto,
and verifies the country returned by `iw phy PHY reg get` on every actual PHY.
Its compact choices are exported by the installed SDK driver package from its
own `allCountry` support table; the generic iwinfo country dictionary is not used.
Older SDKs without this metadata expose only the confirmed current country.
Power choices use vendor TxPower
percentages 25/50/75/100, with PERCENTAGEenable enabled; this is not a dBm value or
a promise of unlimited regulatory power. Channel options come from the actual
PHY, excluding disabled/no-IR entries and marking DFS.

## API

Same-origin JSON-RPC POST `/api/wifi`; no added listener or port:

- `wifi.index`: inexpensive capability/mode/revision/operation snapshot.
- `wifi.get {scope}`: one AP, `mode` (actual primary APs), or `country`.
- `wifi.password {interface, revision}`: read the effective saved AP password on
  explicit reveal. Requires the existing complete authenticated session and a
  same-origin POST; responses use `Cache-Control: no-store`. Revision is checked
  both before and after reading. Open/OWE returns an empty value. Active MLO
  credentials and vendor SAE password storage use the same effective security
  resolution as configuration writes.
- `wifi.set`: expected `revision`, `kind` (`band`, `mode`, `country`, `radio`), plus values.
- `wifi.status`: current asynchronous operation, without submitted credentials.

The UI shares one capability request and caches details in memory for 60 seconds.
Revision changes invalidate the cache. Entering one band reads only that band's
channels. Country reads do not enumerate per-band settings. Saved passwords are
never included in this configuration cache. All three bands and linked modes
share the reveal/hide control. Revealed text is held only in that mounted field,
separately from the draft; hiding it, leaving the page, replacing its configuration
or hiding the document clears it. Canceled or late reads cannot restore it.
Viewing a password does not mark settings dirty or submit it on another change.
Only an actual edit puts the text into the pending password draft.
Unapplied Wi-Fi edits, including a newly typed password, stay in memory when the
user changes pages. Returning restores the draft; Apply or Discard clears it.
Drafts are never written to browser storage. A changed device revision requires
discarding the stale draft before applying settings, but never blocks navigation.

Package upgrades retain the immediately previous generation of hashed assets so
open tabs can continue to load pages. An older tab with missing assets can reopen
its destination once when a different entry bundle is detected. Failed recovery
leaves a dismissible notice and working navigation; retry refreshes asset cache
entries before reopening, including cached WebKit 404 responses. Automatic
recovery never discards an unapplied Wi-Fi draft.
Linked reads do not enumerate channel lists because channels are automatic.
Linked writes use `values: {ssid, encryption, password?}` and top-level `txpower`.
Radio writes take `interface` and `enabled`; `all` affects existing radios only.

Writes are serialized, revalidated in the worker, committed, and reloaded.
Success requires applied configuration, driver profiles, interface state and
hostapd readback. Failures restore the old configuration if it has not been
modified externally, then reload. The physical auxiliary Wi-Fi actions use this
same adapter and lock. External LuCI changes are detected by the expected
revision before a write; users should not apply simultaneous changes through
another tool during driver reload.

## SDK factory defaults

The SDK vendor configuration generator applies factory defaults only when no
wireless configuration exists. It uses actual `ra0`/`rai0`/`rax0` interfaces,
OWE + required PMF, no MLD group, and SSIDs:
`39Wrt-{DISTRIB_CODE}-2.4Ghz`, `39Wrt-{DISTRIB_CODE}-5Ghz`,
`39Wrt-{DISTRIB_CODE}-6Ghz`. The SDK base-files templates expose `%C` as
`DISTRIB_CODE` and `VERSION_CODENAME`. Existing configurations are preserved.
The release component is sanitized and capped at 19 bytes so each SSID fits
within the 32-byte limit. Defaults do not require the WebUI package.

国家码入口位于系统偏好设置，仅在发现无线接口时显示。国家码页只读取国家列表；各频段页面按需读取并缓存独立详情。多频合一和 MLO 都只提供 OWE、WPA3-PSK。

Wi-Fi 配置成功回读后调用基础系统 `/usr/libexec/wifi-led-feedback`。该接口不要求安装任何 39Wrt 插件；缺少指示灯或反馈服务不会影响配置。系统 LED 服务接管反馈，避免两个进程争抢灯。每次以 300 ms 亮、300 ms 灭闪烁三次，然后恢复实际无线状态。升级指示优先，关闭 LED 总开关时不闪。

X300 MAX 的辅助按钮模板新增 `wifi.all.off`（关闭全部 Wi-Fi 射频），三个手势都支持。操作仅关闭实际检测到的射频，保留 SSID、加密、额外 AP 和 MLO 组配置。射频开关不再改写安全设置或发射功率。辅助执行超时覆盖无线配置及失败回退所需时间。

模板的 `wifi_mode_blacklist` 在多频合一/MLO 下禁用三个单频段开关动作。页面隐藏可选项并将已有绑定标记为停用；服务拒绝新增禁用绑定，执行时再次由 Wi-Fi 策略检查。关闭全部射频保持可用。

The FWA HTTP instance always returns the current index document with `Cache-Control: no-store`, including conditional requests. This avoids stale HTML when reproducible package builds reuse file timestamps and sizes; immutable hashed assets retain normal caching. Custom uhttpd JSON hooks and the LuCI instance are preserved.
