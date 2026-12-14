# 蜂窝流量限制

适用于所有 SDK 目标，无板型白名单。默认关闭，由 `39wrt-fwa-trafficd`
独立运行，关闭网页不会停止统计。依赖已安装的新版
`quectel-rg620-singal` 提供遥测和控制；缺失服务时明确显示不可用，不用
CCMNI 软件计数冒充硬件加速后的完整流量。

## 统计与持久化

`cellular.data.counter` 来自 LTE/NR MAC 吞吐通知积分，NSA 分别累加两条链路。
单位统一为十进制 GB（1 GB = 1,000,000,000 字节）。这是设备侧估算，存在
通知缺失、采样窗口、协议开销和运营商计费口径差异，不能作为精确账单。
用户可按运营商余量校准已用或剩余流量。

不调用 `ql_nw_get_total_traffic` 的 START/STOP：SDK 明确 START 清零、STOP
停止计数，不能当成无副作用的周期查询。没有额外 AT 轮询或计数清零命令。

历史保存在 `/data/traffic/state.json`，目录 0700、文件 0600。同一计数器按
新增差值累加；信号服务或设备重启产生新计数器时，在历史上追加新计数器的
已统计字节；计数回退仅重置差值锚点。暂停流量限制期间更新锚点但不累计，
首次启用不会补算此前未跟踪的用量。校准后继续在新基数上累加。

采用临时文件、文件 fsync、原子 rename、目录 fsync。常规写盘为每 60 秒，
或增加 10 MiB 且距上次写盘至少 5 秒；配置、校准、阈值状态、月度重置和正常
停止立即写盘。正常重启会最后采样并写盘。突然断电或强制杀进程可能丢失
最后一段尚未写盘的数据，不能承诺零丢失。存储未就绪、只读或落盘失败时不
继续执行短信/飞行模式副作用；不会悄悄以空历史替换损坏记录。

`/etc/config/fwa_traffic` 是持久事务的配置投影。管理配置请使用 RPC；直接
编辑 UCI 不会覆盖 `state.json`。保留配置升级会包含配置和历史，恢复出厂或
不保留配置升级不承诺保留流量套餐（与设备身份信息的保留策略独立）。

## 月度、预警与断网

- 月度套餐：本地时间每月 1 日 00:01 重置，API 不接受修改重置日或分钟。
  周期键使用 `localtime(now - 60)`；只允许向前，离线跨月在时间确认后补重置。
- 时间可信：本次开机有效 NTP 同步，或 SDK NITZ 时间严格解析后与系统时钟
  一致。未同步、时间回跳时不清零；未验证的未来时钟不会污染持久时间下界。
- 一次性套餐：不按日期清零，手动校准或清零继续计数。
- 预警号码可留空。填写时沿用现有短信服务的多语言、长短信和持久操作去重。
  保存同一个短信操作 ID 后才提交，等待最多 15 秒；完成、失败或超时后才
  允许执行超限断网。重启后不以新操作 ID 重发结果不明的短信。
- 断网复用 `cellular.controls.set` 的独立控制进程，通过官方
  `ql_dm_set_air_plane_mode` 设置，并由 `ql_dm_get_air_plane_mode` 回读确认。
  沿用现有拨号停启与失败回滚；守护进程不直接载入模组库。
- 每个飞行模式请求有持久归属 ID。月度重置、关闭限制或向下校准只恢复由
  本功能切断的网络，尊重用户后来手动设置的飞行模式。
- “恢复联网”解除本周期的自动断网，防止恢复后立即再次切断。下个周期、
  重新校准、修改上限或关闭再启用时重新执行限制，界面显示本期已解除限制。

超限有采样和控制延迟；配置短信时最多额外等待 15 秒。不能保证在配额字节
边界精确截断，也不能代替运营商侧防超额服务。

## RPC 与界面

登录后同源 POST `/api/traffic`；root 0600 socket
`/var/run/39wrt-fwa-traffic.sock`。方法：

| 方法 | 参数 |
| --- | --- |
| `traffic.get` | 空对象；返回 config、revision、usage |
| `traffic.config.set` | revision、config |
| `traffic.calibrate` | revision、mode（used/remaining/reset）、bytes |
| `traffic.resume` | revision |

配置字段：enabled、plan_type（monthly/one_time）、limit_bytes、warn_bytes、
alert_phone、sms_lang（zh-CN/ja/en）。所有写入使用乐观锁；冲突要求刷新，
不覆盖其他窗口的新配置。整数必须在 JavaScript 安全整数范围内；
`0 < warn_bytes <= limit_bytes`，校准范围为 0 至配额。

首页只接收 enabled、plan_type、used_bytes、limit_bytes、remaining_bytes、
warn_bytes、stage、cutoff_active 八个展示字段，不广播号码、短信正文或操作 ID。
配额栏位于左侧蜂窝卡片的 IP 地址下方，原两列布局不变。

设置页、下拉框、开关、校准弹窗、图标均使用现有组件和设计令牌；支持中日英、
深浅主题、键盘操作及桌面/Pad/Phone 布局。放大文字时用量指标自动分行。

## 验证入口

- `tests/test-traffic-model.py`：Lua 5.1 状态机、重启续计、回退、存储失败、
  NTP/NITZ、月界、短信顺序/去重、恢复失败、手动飞行模式归属。
- `tests/test-traffic-runtime.py`：真实 ARM64 程序及 nixio/UCI 在隔离目录内
  运行，模拟 broker/SMS socket，验证落盘权限、正常停止、重启、存储故障。
- `tests/traffic-browser.cjs`：生产前端、Chromium/WebKit、三语/两主题/三尺寸，
  设置草稿、校准、清零、恢复、首页入口、200% 文字。
- 信号服务的 `test-traffic-counter.c`、`test_controls.py`、`test_service.py`：
  积分边界、LTE/NSA/NR 数据、控制归属与现有接口回归。

模拟测试不代表真实 SIM 的短信送达、真实射频切换或运营商流量计费已验收。
