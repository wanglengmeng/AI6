# FWA 工具箱插件接口 v1

FWA 工具箱根据已安装 IPK 提供的 manifest 注册菜单。第三方插件不需要修改 FWA 的路由、菜单或主 JavaScript 包。插件安装后刷新菜单即可出现；卸载后同样由下一次刷新移除，已经打开的插件页面会失效。

本接口是 SDK 共享能力。示例位于 `examples/toolbox-uptime`，不在固件默认安装列表中。

## 安装布局

每个插件使用唯一 ID，并安装三个固定路径：

| 内容 | 安装路径 | 建议权限 |
| --- | --- | --- |
| 菜单 manifest | `/usr/share/39wrt-fwa-webui/toolbox.d/<id>.json` | root:root，0644 |
| 单文件页面 | `/usr/share/39wrt-fwa-plugins/<id>/index.html` | root:root，0644 |
| RPC 程序 | `/usr/libexec/39wrt-fwa-plugins/<id>/rpc` | root:root，0755 |

目录使用 root:root 和 0755。路径及其父目录不得是符号链接，不允许组或其他用户写入。没有 RPC 方法的纯展示插件可以省略 RPC 程序。不要把 manifest 目录、HTML 目录或可执行文件交给上传接口写入；插件安装属于管理员安装系统代码。

manifest 最大 16 KiB，HTML 最大 1 MiB，RPC 程序文件最大 1 MiB。扫描最多处理 128 个符合命名规则的 manifest；超出上限时目录不予注册。失效 manifest 被计入 `rejected`，不会注册成可调用菜单。

## Manifest

文件名必须与内部 `id` 一致，例如 `uptime-example.json`：

```json
{
  "schema_version": 1,
  "id": "uptime-example",
  "title": {
    "en": "System uptime",
    "zh-CN": "系统运行时间",
    "ja": "システム稼働時間"
  },
  "icon": "info",
  "order": 100,
  "methods": ["uptime.get"]
}
```

[JSON Schema](schema/toolbox-v1.schema.json) 可用于开发阶段校验。运行时还会检查文件、权限和字节限制，不能只依赖 JSON Schema。

- `id`：1–48 个 ASCII 字符，以小写字母开头，其余为小写字母、数字或 `-`。内置 ID `at`、`ttyd`、`speedtest`、`plugins`、`luci`、`signaling` 保留。
- `title.en` 必填，`zh-CN` 和 `ja` 可选；当前语言缺失时显示英文。每个标题为非空文本，最多 160 UTF-8 字节，不允许控制字符。标题作为文本显示。
- `icon`：`tools`、`chart`、`network`、`terminal`、`info`、`settings`、`speedometer`、`shield`、`layers`、`wifi` 之一。
- `order`：0–10000 的整数，值较小的插件在前；相同值按 ID 排序。
- `methods`：最多 32 个不重复的方法名；允许空数组。方法名最多 48 个字符，以小写字母开头，其余为小写字母、数字、`_`、`.`、`-`。
- 本 SDK 的 JSON 解码器会把空对象与空数组都解码为空表，运行时将其视为空方法集合；规范文件仍应写 `"methods": []`。
- 不允许额外的 manifest 字段。一个 ID 对应多个可识别 manifest 时，该 ID 不予注册。

无需声明 URL 或后端路径；框架只使用上面的固定安装路径，浏览器不能指定任意命令。

## 页面与视觉接口

`index.html` 是一个单文件 HTML 内容片段。可以包含内联 `<style>` 和 `<script>`，无需复制 FWA SDK。框架注入公共 CSS 和 `window.FWA`，再将页面放入独立 iframe。

iframe 使用 `sandbox="allow-scripts"`，不包含 `allow-same-origin`。CSP 默认拒绝外部资源，只允许内联脚本、内联样式、`data:` 图片及字体。页面不能直接请求设备 API、访问父页面 DOM、读取父页面会话或打开新窗口。需要与设备交互时调用 `FWA.call()`。第三方构建工具应输出单文件 bundle；不要产生外部 JS/CSS、远程字体、CDN 请求或动态网络加载。

框架提供这些公共视觉变量：

```css
--fwa-text
--fwa-muted
--fwa-surface
--fwa-border
--fwa-accent
--fwa-error
```

可使用 `.fwa-row`、`.fwa-actions`、`.fwa-button`、`.fwa-muted`、`.fwa-error`。按钮和表单控件有统一尺寸、焦点样式和窄屏布局。不要依赖 FWA 主页面的 Vue 组件、私有 CSS 或 DOM 结构；用语义化标签、明确的控件说明、`aria-live` 结果提示，错误信息不要只靠颜色表达。

## JavaScript SDK

```html
<label for="format">Display format</label>
<select id="format">
  <option value="seconds">Seconds</option>
  <option value="human">Days and time</option>
</select>
<button id="refresh" type="button">Refresh</button>
<output id="result" aria-live="polite"></output>
<script>
FWA.ready.then(() => {
  document.getElementById('refresh').addEventListener('click', async () => {
    const button = document.getElementById('refresh');
    button.disabled = true;
    try {
      const result = await FWA.call('uptime.get', {
        format: document.getElementById('format').value
      });
      document.getElementById('result').textContent = result.display;
    } catch (error) {
      document.getElementById('result').textContent = error.message;
    } finally {
      button.disabled = false;
    }
  });
});
</script>
```

| API | 含义 |
| --- | --- |
| `await FWA.ready` | 等待父页面确认通信上下文；初次调用前使用 |
| `FWA.language` | 当前界面语言，通常为 `zh-CN`、`en`、`ja` |
| `FWA.theme` | 当前主题，`light` 或 `dark` |
| `FWA.onContext(callback)` | 监听语言/主题变化；返回取消监听函数 |
| `await FWA.call(method, params)` | 调用 manifest 中列出的固定方法；成功返回结果，失败抛出 `Error` |

`params` 使用 JSON 对象；编码后的 UTF-8 JSON 最多 3000 字节。浏览器和设备后端都会执行此限制，直接调用接口也不能绕过。后端只去掉字符串之外的 JSON 空白再计算字节数；空对象 `{}` 有效，省略参数等同于 `{}`，顶层数组（包括 `[]`）、`null`、字符串和其他标量无效。后端向插件保留参数内嵌套空对象、数组、`null`、转义与数值的原始 JSON 表示，避免 jsonc 的 Lua 表转换改变数据形状。同一 iframe 最多 4 个进行中的调用；设备后端对每个插件串行加锁，因此重叠请求仍可能返回“正在处理”。页面应在提交期间禁用相关按钮。不要把任意后端文本直接放进 `innerHTML`，使用 `textContent`。

每次加载页面都会生成新通信随机值，消息同时校验 iframe 来源、opaque origin 和随机值。导航、卸载或页面销毁后，旧请求的响应不会交给新页面。SDK 调用超时为 22 秒；HTTP 请求约 20 秒；后端程序上限为 15 秒。

## 后端协议

框架在已登录、同源且完成初始化的管理会话中运行固定 `rpc` 文件。方法和参数通过标准输入传入一行 JSON，**不会拼接为 shell 命令或命令行参数**：

```json
{"method":"uptime.get","params":{"format":"seconds"}}
```

标准输出只能返回一份 JSON。成功：

```json
{"result":{"seconds":93784,"format":"seconds","display":"93784 s"}}
```

可预期的错误：

```json
{"error":{"message":"Invalid format"}}
```

错误信息使用简短文本，最多 160 UTF-8 字节，不包含控制字符。进程应退出 0；非零退出、超时、输出超量或非法 JSON 都被当作调用失败。标准输出总量最多 256 KiB，不要向其中混入调试信息。`result` 不要使用 JSON `null`；需要“无值”时使用有语义的对象，例如 `{"available":false}`。

成功结果内部的空对象、空数组和 `null` 会保留原有 JSON 类型。框架只提取完整、语法有效的单个 JSON 对象中的 `result`，再生成固定的 JSON-RPC 外层；插件不能通过标准输出替换响应头、会话或请求 ID。`result` 与 `error` 必须且只能出现一个，即使其中一个为 `null`，也不能同时提供两个字段。重复键遵循当前 jsonc 的最后一项生效规则；建议插件始终输出唯一键。首尾 JSON 空白允许，尾随调试文本、第二份 JSON、注释及非标准数字不允许。

插件程序必须自行校验每个方法的字段、类型、长度、数值范围及调用前提。外部程序使用固定 argv，参数走独立参数或 stdin。避免 shell 拼接、任意文件路径、任意命令执行接口。框架的方法白名单不能替代插件内部业务校验。

系统升级或恢复期间拒绝新的插件调用。框架限制浏览器可调用的入口；它不隔离 root 安装的插件程序，也不为插件的持久配置写入提供自动回滚。修改设备配置的插件应实现自己的事务、互斥和失败恢复，并在页面清楚表达结果。

## 构建与安装示例

`examples/toolbox-uptime` 展示一个只读、可选择显示格式、支持三种语言和主题的插件。

SDK 构建：将这个示例目录复制到 SDK `package/39Wrt/39wrt-toolbox-uptime`，在 `make menuconfig` 中按需选择，或者单独编译：

```sh
make package/39Wrt/39wrt-toolbox-uptime/compile V=s
```

也可以直接打包纯脚本示例，不需要交叉编译器：

```sh
python3 examples/toolbox-uptime/build-ipk.py --output /tmp/39wrt-toolbox-uptime_1.0.0-1_all.ipk
```

在包含本框架的设备上，通过“工具箱 → 安装本地插件”安装该 IPK，或使用标准 `opkg install`。菜单会在安装后的刷新、页面重新加载、重新聚焦或者最长约 30 秒的定时刷新中更新。卸载使用标准 `opkg remove 39wrt-toolbox-uptime`；示例没有 postinst/prerm 脚本，也不会修改主 UI 的 JS。

## 验收

后端隔离测试使用 SDK 的真实 ARM64 Lua、nixio、认证模块及工具箱模块，需要在编译机通过 qemu binfmt 运行，不连接路由器：

```sh
sudo python3 tests/toolbox-backend.py /path/to/rootfs /tmp/fwa-toolbox-audit \
  --ipk /tmp/39wrt-toolbox-uptime_1.0.0-1_all.ipk \
  --opkg /path/to/sdk/staging_dir/host/bin/opkg
```

前端测试执行实际页面消息处理函数和实际 SDK。设置 `PLAYWRIGHT_MODULE` 后，还会在 Chromium、WebKit 中验证 iframe/CSP 与示例交互：

```sh
TYPESCRIPT_MODULE=/path/to/typescript \
PLAYWRIGHT_MODULE=/path/to/playwright \
TEST_OUTPUT=/tmp/toolbox-evidence \
node tests/toolbox-bridge.cjs
```

测试应覆盖不可信权限、符号链接、重复 ID、失效 manifest、未登录和异源请求、命令注入文本、超时、输出超量、旧页面响应、安装/卸载及窄屏交互。路由器实机安装仍需验证该设备的包依赖、会话和实际插件业务；隔离测试不应描述成实机测试。
