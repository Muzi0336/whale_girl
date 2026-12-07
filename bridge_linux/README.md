# Linux 微信桥

首版只面向 Ubuntu 24.04 x86_64 官方微信 `4.1.13.29`。

## 组成

- `version_gate.py`：从 dpkg 读取微信版本，非目标版本直接拒绝。
- `atspi.py`：通过 AT-SPI 定位微信输入框和发送按钮，文本发送不依赖屏幕坐标。
- `app_control.py`：拉起微信时强制开启 Qt accessibility，否则主窗口不会进入 AT-SPI 树。
- `daemon.py`：常驻桥，轮询只读解密库中的文本消息，调用宿主 webhook，再把回复交给 AT-SPI。
- `db.py`：只读 SQLCipher 解密工具，供认证后的消息接收路径使用。
- `__main__.py`：自检和文本发送命令。

## 安全边界

- 不修改 `/opt/wechat`。
- 不写入微信数据库。
- 不注入微信进程、不 ptrace、不远程线程，也不写 `/proc/<pid>/mem`。
- 允许只读 `/proc/<pid>/mem`，仅用于扫描候选 SQLCipher 密钥并通过页 1 HMAC 验证；原始内存不落盘。
- 默认只扫描 `com.Tencent.WCDB.Config.Cipher` 附近窗口；诊断时可显式设置 `WHALE_MEMORY_SCAN_FULL=1` 做全量扫描。
- 未生成 `linux/bridge-certification.json` 时，内核状态接口和 Linux 控制台都显示“未认证”，Stable 发布会被阻断。

## 本地自检

```bash
python3 -B -m unittest tests.test_bridge_linux -v
PYTHONPATH=linux python3 -B -m bridge_linux --self-check
PYTHONPATH=linux python3 -B -m bridge_linux --launch
PYTHONPATH=linux python3 -B -m bridge_linux --launch --memory-scan
PYTHONPATH=linux python3 -B -m bridge_linux --daemon
```
