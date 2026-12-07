# 鲸鲸 Linux 使用说明

## 当前形态

- Ubuntu 24.04 x86_64
- X11 桌面（Wayland 首版仅做基础运行验证）
- 微信 Linux 官方客户端 `4.1.13.29`

Linux 目标形态是 Rust 原生启动器 + Node 内核 + Python `bridge_linux`。内核仍复用
`server.js` 与回环 `/api/*`，不启动 WebUI。当前 Rust UI 尚未完成，也尚未最终打包；
现有 Python GTK4 入口继续随包保留，供迁移和自检使用。

功能清单按真实代码状态区分 `implemented`、`backend-only`、`not-implemented` 和
`certification-required`。配置或后端准备不等于端到端完成：plugins 仍缺市场下载、
安装 UI、运行和主题；stickers/moments/voice/reminders/account-switch 仍缺 Linux
原生执行链；mention/image/sticker/voice 发送与 contacts-sync 未实现。

当前真实客户端未暴露 AT-SPI 无障碍树，且只读进程内存访问被拒；真实收发尚未验证，
认证和真机验收均未完成。

## 安装

两种产物：

- `whale-girl_<版本>_amd64.deb`：安装到 `/opt/whale-girl`，包含桌面入口和
  systemd user service。依赖 python3、PyGObject、cryptography、AT-SPI、GTK3/GTK4
  和 `x11-utils`。
- `WhaleGirl-<版本>-x86_64.AppImage`：可移植运行，由控制台管理内嵌 Node 子进程。
  AppImage 内置 Node、Python stdlib、GI/cryptography、xprop 和 GTK3/AT-SPI 运行依赖。
  AppImage 打包已显式部署 GTK4/GIO/GObject，并准备实际 GUI smoke；尚未用构建出的包完成验证。

配置和数据遵循 XDG：

- 配置：`~/.config/whale-girl/config.json`
- 数据：`~/.local/share/whale-girl/`

可用 `WHALE_CONFIG_HOME`、`WHALE_DATA_HOME` 覆盖。

deb 的 systemd unit 不再固定写入这两个变量；默认仍按 `HOME`/XDG 解析路径。
unit 已配置 `ExecStart=/opt/whale-girl/whale-girl-launcher --service` 和停止策略，
但 `linux/rust/src/main.rs` 尚未解析 `--service`，当前仍走 GTK/UI 路径，
不会 headless 启动 supervisor。因此当前不能作为自启功能交付。
自定义 `WHALE_*` 覆盖会写入用户 systemd managed drop-in：
`$XDG_CONFIG_HOME/systemd/user/whale-girl.service.d/90-whale-girl-paths.conf`，
文件权限为 `0600`，默认路径不生成 drop-in。因此 `systemctl --user set-environment`
不再是唯一持久手段；`enable` 会执行 daemon-reload、enable 和 restart，`disable`
会对称清理带 managed marker 的 drop-in。`--service` 入口接线完成前无法端到端验收；
注销或重登后的真实恢复仍待验证，不能仅凭 `systemctl enable` 成功宣称自启完成。

## 启停

deb：

```bash
systemctl --user status whale-girl.service
systemctl --user start whale-girl.service
systemctl --user stop whale-girl.service
```

当前桌面入口调用 Rust launcher；Rust UI 完成后由其提供启动、停止和重启入口。
deb 默认通过 user service 启动 supervisor，AppImage 使用包内私有子进程。

## 微信桥认证

`bridge_linux/` 严格识别微信 `4.1.13.29`，通过 AT-SPI 发送文本，通过只读
SQLCipher 工具准备消息接收。`text-send` 与 `message-receive` 仍为
`certification-required`，不代表真机通过。真实客户端验收完成前不会生成
`linux/bridge-certification.json`，因此：

- `/api/status` 的 `wechatBridge.supported` 为 `false`
- Linux Stable Release 被认证门禁阻断
- 测试包仍可构建和下载，但不能冒充可直接接管微信的正式版

## 自检

```bash
PYTHONPATH=linux python3 -B -m whale_gtk --self-check
python3 -B -m unittest tests.test_linux_gtk tests.test_bridge_linux -v
node --test tests/linux-packaging.test.js tests/platform-*.test.js
```

本地 GUI smoke 优先使用仓库内 `.tools/gui-smoke/bin/xvfb-run`，其运行工具来自
项目内解包的 `xvfb/xauth` 包，不安装到系统。该工具可用不代表最终 deb/AppImage
GUI 验收已完成。

Linux 包已纳入本地插件管理 helper，并准备隔离的 install/list/uninstall smoke；
插件管理 UI、插件市场和最终包验收仍未完成。
