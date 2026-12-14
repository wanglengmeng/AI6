# 39Wrt rootfs 源码树索引

对象：39Wrt 2026 December（r24106，gem6xxx/softbank）线刷包的 `root.squashfs`。
完整解包在上一级 `../rootfs/`（4,904 个普通文件、539 条符号链接、456 个目录、1 个字符设备 `/dev/console` 未建节点）；
符号链接清单在 `../rootfs-symlinks.txt`（解包未跟随，树内链接为原样重建）。
本目录 `source/` 是从中挑出的 39Wrt 自有源码与配置，共 832 个文件（含本索引与 binaries.md）、约 5.2 MB，供逐步检查。
全程只读复制，未执行任何解出的文件。

## 目录一览

| 目录 | 内容 | 性质 |
|---|---|---|
| `fwa-webui/` | FWA 面板前端：`index.html` + `assets/` 55 个文件（Vue 3 + Vite 按页分包：Overview/Messages/Calls/Wifi/Upgrade 等，含 `call-audio-worklet` 通话音频、xterm 终端） | **构建产物**（压缩混淆后的 JS/CSS，原样保留，非原始 .vue 源码） |
| `lua/fwa-webui/` | 面板模型层 28 个 Lua 模块（约 3,016 行）+ 机型档案 `profiles/`（含 `softbank,air6-a775.json`）+ `schema/` | **明文源码**（带 SPDX 头） |
| `lua/fwa-api/` | 后端 API 的 Lua 部分：`access.lua`/`wifi.lua`/`upnp.lua` 为完整实现，`callaudio`/`led`/`qos`/`system`/`toolbox`/`upgrade`/`cellular-advanced` 为薄封装；`_dispatch-stub.lua` 是 `/www/fwa/api/` 下 22 个相同分发桩的样本；`entry-*.lua` 为 modem-upgrade/raw1-restore/voicemail 三个独立入口 | **明文源码** |
| `lua/deviceinfo/`、`lua/raw1-restore/` | 设备信息与 raw1 恢复的 Lua 模块 | 明文源码 |
| `scripts/libexec/` | `/usr/libexec/39wrt-*` 中的文本脚本（modem 启动/交接、onboarding、mac 规划等 16 个） | 明文脚本（shell/Lua） |
| `scripts/netifd-proto/` | 蜂窝拨号协议脚本 `ql_datacall.sh`、`mipc.sh` | 明文脚本 |
| `init.d/` | `/etc/init.d/` 全部 86 个服务脚本（procd，含 20 个 39wrt-* 自有服务、ql_ims、speech_daemon 等） | 明文脚本 |
| `config/etc-config/` | `/etc/config/` UCI 默认配置 25 份 | 配置 |
| `config/uci-defaults/` | 首启脚本（含 `95-39wrt-fwa-webui` 面板端口划分、`99-air6-lan`） | 明文脚本 |
| `config/board.d/` | 板级默认（LED、网络、LAN IP） | 明文脚本 |
| `config/apncfg/` | 508 份运营商 IMS APN 档案（`MCC_MNC.conf`，如电信 `460_11.conf`） | 配置数据 |
| `config/audio_param/` | 语音音频参数 XML 28 份 | 配置数据 |
| `config/openwrt_release`、`config/quectel-project-version` | 版本标识 | 文本 |
| `docs/` | 镜像内自带设计文档 16 份 Markdown（SMS.md、VOICE.md、OVERVIEW-API.md、UPGRADE.md 等）+ LICENSE | 文档 |
| `binaries.md` | 二进制组件清单：75 个 ELF（39Wrt 守护、Quectel/MTK 蜂窝栈、libql*/libspeech* 库）的路径、大小、类型、DT_NEEDED 链接库 | 清单（未反编译） |

## 关键链路在哪看

- **短信**：前端 `fwa-webui/assets/` 的 Messages 分包 → API 入口分发桩 → 二进制 `39wrt-fwa-sms` / `39wrt-fwa-sms-native`（见 binaries.md）→ `libqlril.so` PDU 接口；设计说明 `docs/SMS.md`。
- **通话**：Calls 分包 + `call-audio-worklet` → `lua/fwa-api/callaudio.lua` → 二进制 `39wrt-fwa-voice` / `39wrt-fwa-call-audio` / `speech_daemon` → `libqlvoice.so`、`libspeech_dmn.so`（引用 `/dev/usip`）；说明 `docs/VOICE.md`，音频参数 `config/audio_param/`。
- **IMS**：二进制 `ql-ims-reconcile`（`init.d/ql_ims` 以 `--watch` 拉起）+ `config/apncfg/` 运营商档案。
- **面板后端模型**：`lua/fwa-webui/` 中 `cellular-advanced.lua`、`wifi-model.lua`、`traffic-model.lua`、`qos*.lua`、`upgrade.lua`、`modem-upgrade.lua`、`toolbox.lua` 等；对应 API 薄封装在 `lua/fwa-api/`。
- **开机顺序**：`init.d/` 脚本内的 START 值即启动次序（蜂窝链：ccci 三件套 → speech_daemon → ql_netd/ql_ril_service → ql_ims → FWA sms/voice）。

## 源码 / 字节码 / 二进制判定

- **Lua 全部为明文源码**，无字节码（逐文件查文件头，均为 `-- SPDX-...` 或注释开头，无 `\x1bLua` 魔数），不需要反编译工具。
- **前端 JS 为 Vite 构建产物**（已打包压缩），能读逻辑但不是原始 Vue 源码。
- **ELF 二进制**（守护进程、RIL/voice/speech 库、API 的 about/calls/cellular 等 10 个入口）只在 `binaries.md` 列清单，未反编译；原文件在 `../rootfs/` 对应路径。
- LuCI、OpenClash 等上游组件未收入本目录（在 `../rootfs/` 里原样保留）。

## 红线：激活/授权相关（仅文件名与位置，未解内容、未收入本目录）

- `/usr/libexec/39wrt-fwa-activation`
- `/usr/libexec/39wrt-air6-at`
- `/usr/share/39wrt-fwa-webui/air6-activation.lua`
- `/usr/share/39wrt-fwa-webui/auth.lua`、`auth-info.lua`、`auth-storage.lua`、`AUTH.md`
- `/usr/share/39wrt-auth/factory.json`
- `/lib/upgrade/keep.d/39wrt-auth`
- `/www/fwa/api/auth`

以上文件仅在完整解包 `../rootfs/` 中原样存在，本目录未收录、未分析其逻辑。
