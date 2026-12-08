# 鲸鲸 Linux 更新记录

## 0.2.0

### 改进

- Linux 桥接设置新增实际生效的“允许发送回复”开关，默认关闭，运行中的桥接轮询配置后生效；原有环境变量保留显式覆盖。诊断与常驻桥统一读取配置入口，诊断遵循用户配置的账号和数据库路径，不再硬编码自动选择。按用户要求，本批不新增、不运行 Linux 回归测试，使用编译和只读检查验证；完整自动回复仍待真机验收。
- 密钥诊断新增 `--verify-databases` 一次性验收：逐页 HMAC、匿名内存解密/WAL 快照、SQLite 完整性及文件传输助手消息结构计数，不显示密钥和正文、不保存明文数据库文件；该模式不向常驻桥交付密钥。找到全部密钥后报告明确提前停止原因。
- 新增独立只读密钥可用性诊断 `python3 -B -m bridge_linux.key_probe`，区分权限拒绝、扫描失败、没有已验证候选和已验证密钥可用；只输出数量与稳定原因码，不输出或保存密钥、不启动或重启微信。
- Linux 桥新增 `--atspi-visual-status --atspi-chat <当前会话>` 只读截图方向诊断，复用 Windows 控件方案的气泡边距思路；校验微信 PID、前台、缩放和截图前后会话，仅输出左右方向计数，像素不落盘。方向不等于发送设备或发送者，尚不启用自动入站回复。
- Linux 打包改为在 `artifacts/linux/build-*` 的唯一工作区准备，构建出的 deb 或 AppImage 会先解包烟测，再复制当前版本产物到发布目录；构建目录成功或失败都保留供诊断。
- 本地发布默认写入仓库根部 `download/`，也可用 `--out` 显式指定本次输出目录；同一模式的目标文件已存在时保守失败，不覆盖其他安装包。
- `SHA256SUMS-linux.txt` 只增量维护本次当前版本产物，保留其他安装包校验行，并在复制后核对源文件与目标文件 SHA-256。
- deb 与 AppImage 均保留 Node 内核、Python bridge、`bridge_linux`、assets、config、docs，并将 `linux/feature-parity.json` 安装到 `/opt/whale-girl/linux/feature-parity.json`。
- 打包静态接入 `linux/rust` 的 `whale-girl-launcher`，安装到 `/opt/whale-girl/whale-girl-launcher`，并由 `/usr/bin/whale-girl` 导出 `WHALE_APP_ROOT` 后执行。
- Rust GTK4 原生控制台完成基础批次：直接动态绑定 `libgtk-4.so.1`/`libgobject-2.0.so.0`，不依赖 GTK headers 或 `pkg-config`；提供 10 页导航、权威 76 字段/11 组 Windows settings schema、XDG 路径和 `launcherSnapshot.js` 离线读写，支持 secret 空值不改、浮点/步进与 TextView，并已实测自适应布局与 `G_DEBUG=fatal-criticals` GUI 冒烟。
- AppImage 只复制 Python bridge 实际需要的 `gi`、`cryptography` 和 `xprop`，并显式部署 GTK3/AT-SPI、Python 扩展、typelib 与 Node/Python ELF 依赖。
- 打包烟测只在 worktree 的 `artifacts/linux` 工作区内解包，不安装到系统，并实际导入 GI、cryptography、bridge_linux 后检查 Rust launcher、Node、xprop 和运行资源。
- AppImage 构建前会从 `installer/linux/tools/` 目录校验固定工具校验和，并检查 linuxdeploy、GTK 插件、appimagetool 和 runtime。
- AppImage 打包已显式部署 GTK4/GIO/GObject 运行库，并准备隔离 Xvfb GUI smoke；当前尚未以实际构建出的包执行该 smoke。
- 本地开发可使用仓库内 `.tools/gui-smoke` 的解包版 Xvfb/xauth 工具运行 GUI smoke，不安装系统包；这不代表最终包的 GUI 验收已完成。
- 本地插件管理后端已支持本地 ZIP `install`/`list`/`uninstall`、权限 grant 和 plugins settings；市场下载、可信签名安装和主题激活明确未实现，原生插件 UI 与最终包尚未验收。

### 修复

- 常驻桥的快照准备排除明确未使用的 contact/favorite/message FTS 搜索索引，避免微信专用 tokenizer 缺失阻断消息主表监听；缺少会话库或消息主库密钥仍拒绝。验收独立报告消息库就绪和文件传输助手读取证据，保留全部数据库检查失败，不把搜索索引标为已通过。
- 修复真实 WCDB 主库预分配零尾页被当作加密页拒绝的问题：仅对已认证页 1 指明的逻辑范围外完整零页特殊处理，逻辑范围内零页和损坏非零页仍拒绝。WAL 合并采用最后已认证提交的数据库页数并截断快照，避免把物理预分配空间计入有效页。诊断增加零尾页计数、失败页号及 FTS/SQLite 稳定分类；真实数据库复验待完成。
- 增加精确 SHA-256 绑定的 Linux 4.1.13.29 CipherConfig 只读对象读取：按当前 ELF 静态反汇编确认的 vtable、Data 指针/长度与 XOR 编码解析候选，HMAC 通过才接受；未知二进制不套用布局，记录对象/缓冲区数量与限额，不输出密钥。合成对象测试通过，用户回传管理员诊断已取得 20/20 个页 1 HMAC 验证密钥；全量数据库和自动回复仍待验收。
- 密钥扫描增加已知数据库盐值附近的未对齐二进制候选验证，不再仅依赖明文十六进制和 Config.Cipher 邻域；累计候选上限 32768，输出命中数与限额状态。排除 `[vvar]` / `[vvar_vclock]` 特殊映射并汇总其余读错误的 errno；真机密钥仍待管理员诊断验证。
- 修复受限内存预算按地址优先消耗于程序映像的问题：改为优先堆和匿名可写区；独立密钥诊断默认 2048 MiB、支持 `--max-mib`，输出可读映射总大小、预算、排序和候选策略。覆盖全部映射不等于已兼容所有密钥格式，真实密钥仍需 HMAC 验证。
- 修复只读内存扫描在映射末尾反复读取短尾块、提前耗尽预算并漏掉后续映射的问题；单段不可读时继续其他映射。密钥诊断新增读取字节数、区域数、标记/十六进制候选计数、读取失败和预算状态，不完整扫描不再报告为已完整搜索但未发现密钥。
- 修复 Linux 内存扫描只识别对齐二进制密钥、漏掉 WCDB 十六进制 32/48 字节候选的问题；十六进制候选不依赖 Config.Cipher 标记，逐库通过 SQLCipher 页 1 HMAC 校验后才接受，标准加密头归一化为 32 字节密钥。当前真实进程读取权限仍被系统拒绝，不能宣称已获得真机密钥。
- 鼠标发送在写入正文之前先校验微信窗口、当前会话、原有草稿、前台和坐标，写入后再次校验；窗口预检失败时保持空输入框，避免定位失败后残留新草稿。
- 修复仅能读取 AT-SPI 诊断快照时误报消息监听已启动的问题；真实入站监听依赖已就绪的只读数据库通路，缺少密钥或权限时明确报告原因，不把界面可读当作自动收发已完成。
- 文件传输助手支持官方中英文标题的精确别名匹配，修复英文客户端被中文固定目标拒绝的问题；相似联系人名不参与别名匹配。后台诊断与待发目标复用相同规则，消息方向和自动回复仍需独立验收。
- 修复官方 Linux 微信英文主窗口标题 `Weixin` 被拒绝，导致聊天输入框已写入但无法定位发送窗口；继续校验 PID、唯一窗口、前台与缩放坐标。真实客户端已用单次受控点击发送并读回测试标记，完整自动收发尚未验收。
- 修复 200% 缩放下的横向裁切：滚动区横向策略使用 `NEVER` 且不传播自然宽度，顶栏、状态和页脚限制宽度；验收改用 root 画面按 `xwininfo` 几何裁剪，原先 `ximagesrc` xid 黑边是截图工具原点偏移伪影，不是 GTK 应用裁切。
- Linux 功能一致性清单缺失、JSON 畸形、`features` 非数组、空数组、条目畸形或重复 id 时全部 fail-closed，不再把空清单当作 complete。
- Linux 微信桥状态拆分为真实认证 `supported` 与测试桥 `runnable`；移除 `WHALE_LINUX_BRIDGE_READY` 绕过认证的行为。
- 认证状态新增 required/verified/status/reason 信息；缺少真实认证或功能清单不完整时保持 `supported=false`。
- 功能清单按真实代码状态区分 `implemented`、`backend-only`、`not-implemented`、`certification-required`；配置/后端准备不等同于 Linux 端到端完成。plugins 仍缺市场下载、安装 UI、运行和主题，stickers/moments/voice/reminders/account-switch 仍缺原生执行链；mention/image/sticker/voice 发送与 contacts-sync 未实现；text-send/message-receive 仍待真实认证。
- deb 用户服务已配置 supervisor 启动命令和停止策略（mixed kill、20 秒 stop timeout）；Rust `--service` 已接入 supervisor，但 deb 包内及重新登录后的端到端自启仍未验收，当前不能作为已验收的 headless 自启功能交付。
- Rust core/bridge 现统一由持久的 process supervisor 线程创建，修复 GUI 启动工作线程结束时误触发 `PR_SET_PDEATHSIG`、导致已就绪内核随后退出的问题；controller 退出仍按 bridge、core 顺序回收子进程组，supervisor 回包断连时也会回收已创建的 child。
- 自定义 `WHALE_CONFIG_HOME`/`WHALE_DATA_HOME` 会持久化到用户 systemd 的 managed drop-in：`$XDG_CONFIG_HOME/systemd/user/whale-girl.service.d/90-whale-girl-paths.conf`，权限 `0600`；默认路径不生成 drop-in。
- `--service` 已接 supervisor；deb 包内、注销或重新登录后的端到端自启恢复仍需验证，不能仅凭 `systemctl enable` 成功宣称自启完成。

### 修复 · Linux 微信桥账号、游标与私有状态

- Linux 账号 API 在 `wechat.dbDir` 未配置时会自动发现 `~/文档/xwechat_files` 等明确候选；配置值始终优先。Node 与 Python daemon 统一支持标准账号目录、嵌套 `xwechat_files`、直填账号目录和直填 `db_storage` 四种布局。
- Linux「刷新账号」改为纯目录只读扫描，不再启动 Windows Python 桥、不启动或重启微信、不读取内存昵称；`accounts.json` 以初始 `0600` 的独占临时文件原子替换，失败返回明确错误码。Windows 仍保留原扫描流程。
- Linux daemon 的 webhook token 语义与 Windows 对齐：配置缺少 `gateway.wechat.inboundToken` 时使用本地默认值，显式 `""`/`null` 仍拒绝启动，不会把显式空值静默改成默认 token。
- Linux daemon 按微信 PID 实际打开的数据目录选择账号，多账号无法唯一证明时拒绝猜测；数据库轮询先判断消息是否新于游标，再过滤本人、非文本和系统消息，避免旧消息让游标倒退后重复触发 webhook。
- 桥接 state/outbox 使用同目录随机临时文件、`O_EXCL|O_NOFOLLOW`、`0600` 创建后原子替换；heartbeat 和数据库轮询失败只记录稳定的 HTTP status、API path 或错误 code，不输出 token、账号、会话 ID 或正文。
- Linux 桥账号布局、刷新和 DB 多分片回归统一使用 `wxid_test_*` 合成账号；`tests/` 与 `bridge_linux/` 定向 privacy 扫描通过，避免发行隐私门禁把测试 fixture 误判为真实微信账号。
- 真实 AT-SPI 收发、通用会话发送目标和方向识别仍未通过真机验收；默认自动发送保持关闭，不能把当前 filehelper 测试路径当作 Win 功能等价。

### 其他

- 用户回传数据库验收已读取 7 条会话、6 条文件传输助手文字记录，6 条发送者全部解析；存在微信专用 FTS tokenizer 缺失。该证据不等同于常驻桥权限接入或内核自动回复已验收。
- 本版本只完成 Linux 原生启动器和打包准备，核心功能尚未完成，未最终打包，不宣称客户端、真机或安装包已验证通过。
- 当前真实客户端已暴露 AT-SPI 无障碍树，4.1.13.29 下中英文目标 CLI 文本发送、测试标记读回和草稿清空已实测；只读进程内存访问仍被拒，入站监听与内核自动回复尚未验证，认证仍未生成。
- 插件市场/插件运行时、语音发送以及完整 Windows 功能 parity 尚未完成，当前不能宣称与 Windows 版本等价。

## 0.1.0

> 未单独发布，随 0.2.0 发布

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
