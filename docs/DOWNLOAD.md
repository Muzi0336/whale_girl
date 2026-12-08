# 下载鲸鲸（Download）

## 官方下载

**官方安装包渠道 [GitHub Releases](https://github.com/whalegirl12/whale_girl/releases)**

迁移前安装的启动器仍会从旧仓库检查更新。4.3.1 发布后，请从上面的新仓库手动下载 Windows 安装包并覆盖安装一次。覆盖前请备份配置和数据。若安装的是临时预览版 4.99.99，改用正式版也需要手动下载。

| 文件 | 说明 |
| --- | --- |
| `whale-girl-<版本>-setup.exe` | Windows 安装包（内置 Node + CPython 3.12，用户端零网络依赖） |
| `SHA256SUMS.txt` | 安装包的 SHA-256 校验值 |

## 代码签名

当前发行包**尚未签名**，Windows 会提示「未知发布者」。签名申请与策略见 [docs/CODE_SIGNING_POLICY.md](CODE_SIGNING_POLICY.md)。

### 校验下载

```powershell
Get-FileHash .\whale-girl-4.0.7-setup.exe -Algorithm SHA256   # 对照 SHA256SUMS.txt
```

## 其它安装方式

想自己跑源码（macOS / Linux / 想改代码）见 [CONTRIBUTING.md](../CONTRIBUTING.md)，
需要 Node.js 18+；接微信还需要 Python 3.12。
