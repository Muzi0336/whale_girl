# 鲸鲸 Linux 更新记录

## 0.1.0

### 新增

- 新增 GTK4 + PyGObject 原生 Linux 控制台。
- 新增 Ubuntu 24.04 x86_64 的 `.deb` 与 AppImage 构建流程。
- 新增面向微信 `4.1.13.29` 的 Linux AT-SPI 发送、只读 SQLCipher 工具和严格版本门禁。
- Linux 微信桥未生成真实客户端认证记录时保持禁用，不允许 Stable 发布。
- 新增 `linux-installer` workflow：构建 deb/AppImage、解包自检、内核 doctor、Artifact 和 Stable 认证门禁。
- 新增 `release-all` 手动入口，可一次触发 Windows 与 Linux 两套构建；正式版本仍按平台独立 tag 发布。
- deb 默认通过 systemd user service 启停，AppImage 使用内嵌子进程；状态版本从 `linux/package.json` 动态读取。
- 新增 Linux 使用说明，明确 Ubuntu 24.04、微信 `4.1.13.29`、XDG 目录和认证门禁边界。
- Windows 构建、签名和发行文档统一迁移到 `windows-v*` 平台 tag，历史 `v*` tag 保持不变。
- Linux 微信启动器强制启用 Qt AT-SPI 无障碍树；真实探测确认默认启动不会暴露自动化节点。
- AppImage 内置 Python 3.12、GI/PyGObject 与系统 dist-packages，不再要求宿主预装 GTK Python 绑定。
- 新增 Linux 桥安全扫描：允许只读进程内存扫描候选数据库密钥，禁止写入内存、ptrace、代码注入和 Windows UIA 依赖。
- 新增 Windows/Linux 功能一致性清单；未完成的微信能力会阻断 Linux Stable 认证。
- Linux 打包工具固定到 `installer/linux/tools/`，deb/AppImage 默认输出到根目录 `download/`。
