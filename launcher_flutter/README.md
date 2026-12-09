# 鲸鲸 Flutter 启动器

这是与保留中的 WPF 启动器并行开发的 Windows / Linux / macOS 共享界面。
视觉基准仍为 `../launcher/`，当前阶段先完成可运行主框架，不替换旧启动器。

## 已搭好的框架

- `1240x800` 初始窗口，最小 `880x508`
- 顶栏 `58`、底栏 `30`、完整侧栏 `186`、紧凑侧栏 `68`
- 10 个页面入口与响应式侧栏
- WPF 对应的颜色、字号、圆角、间距 token
- 共享按钮、卡片、字段、Chip、CheckBox、ComboBox、Expander、弹窗
- 设置页、插件市场页、诊断页的基础结构
- 现有 `data/launcher-ui.json` 和 `/api/*` 配置读取
- Windows / Linux 内核与桥接进程入口，macOS 明确显示桥接不可用
- 设置字段直接读取 WPF 导出的 `windows-settings.json`，覆盖 11 个分组、76 个字段
- 插件市场读取真实 `index-v5.json`，支持镜像下载、大小和 SHA-256 校验
- 插件 ZIP 只允许 `plugin.json` 与该等级入口，拒绝路径穿越、重复条目和符号链接
- 插件安装、设置、启用、停用和卸载会在本地保留可回滚快照

## 验证

```powershell
& 'D:\yg\knowcamp\tools\FVM\default\bin\flutter.bat' analyze
& 'D:\yg\knowcamp\tools\FVM\default\bin\flutter.bat' test
& 'D:\yg\knowcamp\tools\FVM\default\bin\flutter.bat' build bundle
```

Windows 构建还要求安装 Visual Studio 2022 Build Tools，并勾选
`Desktop development with C++` 工作负载。

在线市场冒烟测试：

```powershell
$env:WHALE_LIVE_MARKET = '1'
& 'D:\yg\knowcamp\tools\FVM\default\bin\flutter.bat' test test\plugin_market_live_test.dart
```

WPF 参考截图保存在 `.preview/wpf/`，后续用于 golden 和人工对照。
