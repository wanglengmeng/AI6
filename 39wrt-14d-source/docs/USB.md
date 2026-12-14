# USB 接口配置

硬件策略与持久配置由现有 `usb_init` 包管理，WebUI 仅通过固定的
`/usr/libexec/usb-control get|set` 入口调用。没有新增 USB 控制包或 LuCI 页面。

- X300 MAX、LG6151M：提供 ADB、USB 网络共享和 RNDIS / ECM / NCM 配置。
  LG6151M 精确匹配 `fiberhome,lg6151m`，只支持向电脑提供 USB 设备功能，不显示角色切换。
- Air6：精确匹配 `softbank,air6-a775` 模板，首行提供 RC / EP 角色选择。
  RC 即 Host，显示下挂设备；EP 即 Device，显示 ADB 与 USB 网络共享。
- 角色说明仅在信息按钮的点击/悬停气泡中显示。角色内容与共享模式展开/收起
  使用现有过渡，遵守减少动态效果偏好；失败不提前改变控件状态。

Air6 角色写入只使用 `/sys/class/usb_role/air6-usb-role-switch/role`，
由内核统一切换控制器角色和外口供电。不通过旧 mode 接口或直接 GPIO 写入绕过保护。
Air6 默认启动为 EP，ADB 和网络共享开启、共享模式为 RNDIS；手动选择写入 `usb.port.role`。
进入 RC 会停止 gadget/ADB 并移除 LAN 的 USB 共享端口，保留所有其他桥成员及
EP 的 ADB/共享偏好。返回 EP 时恢复这些偏好。切换读回成功后才提交配置，
失败恢复旧角色和本次操作修改的配置；不覆盖并发的外部网络配置。

RC 设备列表每秒读取一次，仅显示 USB 物理设备，不显示根集线器或同一设备的各个接口。
VID、PID、产品名与速率来自 sysfs；速率是实际协商速率，不是控制器最高速率。
产品名通过 JSON 转义并以 Vue 文本输出；每次读取重新枚举，拔出设备及时移除。
页面隐藏时停止轮询，恢复可见时立即读取；读取失败清除展示中的旧设备列表。

角色切换可能断开通过 USB 建立的管理连接。操作入口不依赖浏览器持续连接，
响应丢失时页面重新读取实际结果，不反向提交或假装成功。旧内核没有角色接口时
保留只读设备发现，并禁用角色选择，写入请求返回 `role_unavailable`。

验证：`tests/usb.cjs OUTPUT [BOARD_ID]` 覆盖 X300 MAX 和 LG6151M 浏览器回归；`tests/air6-usb.cjs`
覆盖手机/桌面、深浅色、点击/悬停气泡、热插拔列表、失败恢复、过渡与减少动态效果。
`feeds/mtk/system/usb_init/tests/test_controls.py` 在隔离根目录调用真实 shell/UCI/CGI。
模拟结果不替代实际 USB 枚举、传输或供电验证。
