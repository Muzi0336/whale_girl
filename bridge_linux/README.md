# Linux 微信桥

首版只面向 Ubuntu 24.04 x86_64 官方微信 `4.1.13.29`。

## 组成

- `version_gate.py`：从 dpkg 读取微信版本，非目标版本直接拒绝。
- `atspi.py`：通过 AT-SPI 定位微信输入框和发送按钮，文本发送不依赖屏幕坐标。
- `app_control.py`：拉起微信时强制开启 Qt accessibility，否则主窗口不会进入 AT-SPI 树。
- `db.py`：只读 SQLCipher 解密工具，供认证后的消息接收路径使用。
- `__main__.py`：自检和文本发送命令。

## 安全边界

- 不修改 `/opt/wechat`。
- 不写入微信数据库。
- 不注入微信进程。
- 未生成 `linux/bridge-certification.json` 时，内核状态接口和 Linux 控制台都显示“未认证”，Stable 发布会被阻断。

## 本地自检

```bash
python3 -B -m unittest tests.test_bridge_linux -v
PYTHONPATH=linux python3 -B -m bridge_linux --self-check
PYTHONPATH=linux python3 -B -m bridge_linux --launch
```
