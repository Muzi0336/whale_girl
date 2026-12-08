# 鲸鲸 Linux

## 支持范围

- Ubuntu 24.04 x86_64
- X11 首版验证；Wayland 只做基础运行测试
- 微信 `4.1.13.29`

Linux 控制台用 GTK4 + PyGObject 原生实现，不启动网页界面。内核仍使用
`server.js` 和 `/api/*`，配置文件在 `~/.config/whale-girl/config.json`，
数据在 `~/.local/share/whale-girl/`。

## 自检

```bash
PYTHONPATH=linux python3 -m whale_gtk --self-check
python3 -m unittest tests.test_bridge_linux -v
```

## 本地构建

```bash
bash linux/scripts/build-package.sh --mode deb
bash linux/scripts/build-package.sh --mode appimage
```

Linux Stable Release 只有在 `linux/bridge-certification.json` 记录当前桥代码
和微信 `4.1.13.29` 的真实客户端验收结果后才会创建。
