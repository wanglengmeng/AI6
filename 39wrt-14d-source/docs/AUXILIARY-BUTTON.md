# 辅助按钮

能力、持久化和执行服务归 `39wrt-fwa-webui` 所有。匹配成功后显示导航；系统板型精确匹配 `profiles/<board-id>.json`，不支持的板型不会套用 X300 MAX 动作。

X300 MAX 的 GPIO1 / KEY_PROG1 / AssistiveTouch 由内核报告 `assistivetouch`。本包的 `/etc/rc.button/assistivetouch` 仅转发 pressed/released；常驻的 `39wrt-fwa-auxiliary` 负责手势和执行。关闭浏览器仍然生效。Reset 保持原处理，WPS 不参与。

长按 1000 ms 触发一次；短按连续间隔上限 400 ms，35 ms 防抖。双击等待第三击窗口结束，三击只执行三击绑定；长按松开不再触发点击。单击不执行。正在执行动作时不堆积重复操作；系统升级或复位倒计时期间不执行，不积压手势。

配置在 `/etc/39wrt-fwa-webui/auxiliary.json`，包含 schema_version、board_id、revision、bindings。默认全部 none。使用原子替换和文件、目录同步；损坏的现有配置不重置为默认。文件权限 0600，目录 0700。配置目录列入软件包 conffiles 和 sysupgrade keep.d，保留配置升级时保留，复位或不保留配置升级时清除。

同源 JSON-RPC `/api/auxiliary`：`auxiliary.get` 读取共享索引；`auxiliary.set` 参数为 gesture、action、expected_revision。只保存当前手势，修订冲突返回 -32011，写入失败 -32012。返回成功表示落盘完成。网页无 localStorage 依赖，每 2 秒同步其他窗口的修改。HTTP 接口不允许注入按钮事件或直接执行动作。

动作适配器只接受固定动作 ID，不接受用户命令：

- `airplane.toggle`：通过 quectel-rg620-singal controls.get/set 取实际状态、修订并写入；等待 applied 和 verified 读回。
- `led.toggle`：持久化 LED 总开关，由现有 LED 订阅服务应用；升级指示优先。
- `wifi.2g.toggle` / `wifi.5g.toggle` / `wifi.6g.toggle`：从实际接口状态决定开关，写入对应 MT7990 设备的 disabled，重载并读回；失败恢复原设置。
- `wifi.unified.toggle`：通过通用 Wi-Fi 适配器开/关多频合一，仅操作实际存在的 0 号 AP；与网页配置共用校验、锁和回读。多频合一仅支持 OWE 或 WPA3-PSK。
- `fan.cycle`：读取 pwmfan 的实际模式；自动 → 115/255（45%）→ 191/255（75%）→ 255/255（100%）→ 自动。自动写 pwm1_enable=2，手动写 pwm1，由驱动进入手动模式；每次读回确认，持久化成功档位并在服务启动恢复。

LED 和风扇状态保存于同目录的 actions.json。没有风扇偏好时，启动不改动当前风扇。普通动作不会触及复位或固件升级。未来板型需同时增加经过验证的模板和对应硬件适配器。

`tests/test-auxiliary.py` 在隔离目录启动实际服务，使用模拟动作执行器验证手势时间、互斥、错误和持久化，不操作真实硬件。物理按钮需实按验收；本地事件注入只能证明热插拔入口之后的执行链。

- `wifi.all.off`：关闭全部实际存在的 Wi-Fi 射频，保留网络配置；长按、双击、三击均可绑定。此选项已加入 `tozed,zlt-x300-max.json` 模板与服务白名单。
- 全部 Wi-Fi 动作成功后由系统 LED 服务确认闪烁三次（亮/灭各 300 ms），再恢复实际状态；全部关闭后熄灭。失败回退不发送成功反馈。
- X300 MAX 模板的 `wifi_mode_blacklist` 在多频合一/MLO 下停用三个单频段开关。新增绑定会检查实时模式，禁止时返回 -32013；已有绑定保留，但执行时同样拒绝。关闭全部射频不在黑名单中。

## SoftBank Air6 (A775)

板型 `softbank,air6-a775` 使用独立模板，手势、默认空绑定、飞行模式、LED 与 Wi-Fi 操作和 X300 MAX 一致；唯一删去风扇操作及其档位定义。GPIO28 的按钮标签为 `AssistiveTouch`，只接收 `assistivetouch` 事件，不安装旧 `level` 事件适配。LED 开关由系统 LED 服务执行，覆盖 Air6 的十五路面板颜色通道；重新开启时根据当前遥测和无线接口状态恢复。升级期间禁止执行辅助操作，Status 升级灯效优先。

## FiberHome LG6151M

板型 `fiberhome,lg6151m` 使用独立模板。GPIO1 / KEY_PROG1 / AssistiveTouch
直接上报 `assistivetouch`，仅接收新事件；不通过旧 WPS、LEVEL 或可选插件转发。
长按 1 秒、双击、三击默认不执行操作。支持飞行模式、九路面板 LED 总开关、
2.4 GHz / 5 GHz 射频、关闭全部射频、多频合一和风扇循环；不提供 6 GHz。

风扇仅选择具有 `pwm1_enable` 的主风扇（PWM0），不操作备用 PWM5。
自动 / 45% / 75% / 100% 使用驱动逻辑值，保留 LG 的实际 PWM 映射和温控保护。
LED 偏好由系统订阅服务应用，关闭时连无信号红灯也熄灭，开启时恢复实际状态。
Reset 由 base-files 原生服务管理：第 5 秒仅 Power 快闪，第 10 秒全部熄灭后
开始复位；提前松开恢复。复位和升级提示始终优先于普通 LED 偏好。
