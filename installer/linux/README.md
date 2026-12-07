# Linux 安装包工具

与 `installer/innosetup/` 一样，Linux 打包工具固定放在仓库里，CI 和本地构建
不再临时下载。

## 工具

| 文件 | 用途 | 来源 |
| --- | --- | --- |
| `tools/linuxdeploy-x86_64.AppImage` | 收集 GTK/Python 依赖并生成 AppDir | linuxdeploy continuous |
| `tools/linuxdeploy-plugin-gtk` | GTK 4 部署插件 | linuxdeploy-plugin-gtk master |
| `tools/appimagetool-x86_64.AppImage` | 封装 AppImage | AppImage appimagetool continuous |
| `tools/runtime-x86_64` | AppImage type 2 runtime | AppImage type2-runtime continuous |

校验：`(cd installer/linux/tools && sha256sum -c CHECKSUMS.sha256)`

AppImage 工具是 continuous 构建；替换时必须同步更新 `CHECKSUMS.sha256`，并在 PR
说明里记录来源 URL、下载日期和 sha256。

## 输出

本地构建默认输出到仓库根部 `download/`：

- `download/whale-girl_<版本>_amd64.deb`
- `download/WhaleGirl-<版本>-x86_64.AppImage`
- `download/SHA256SUMS-linux.txt`

CI 中仍输出到 `artifacts/linux`。包先构建到 `artifacts/linux/build-*` 唯一工作区，
通过包内解包烟测后才复制当前版本产物；同一模式的目标文件已存在时保守失败，不覆盖
下载目录中的其他安装包。`SHA256SUMS-linux.txt` 只更新本次产物并保留其他校验行。
构建目录成功或失败都会保留并打印路径，清理单独处理。需要指定本次输出目录时使用
`--out`。

构建：

```bash
bash linux/scripts/build-package.sh --mode both
bash linux/scripts/build-package.sh --mode deb --out /path/to/release
```

Linux 构建机仍需安装 `dpkg-deb`、GTK 4 开发头文件、`pkg-config`、
Python 3.12/GI 和常规编译工具；这些是系统构建依赖，不随 AppImage 工具重复打包。
Rust launcher 默认使用 `.tools/rust/cargo/bin/cargo`，并可用 `CARGO`、`RUSTUP_HOME`、
`CARGO_HOME` 覆写；构建目标固定在本次 `artifacts/linux/build-*` 的 `rust-target`。
AppImage 会显式部署 Node/Python ELF、GTK3/AT-SPI 库、Gtk/Gdk/GdkX11/Atspi typelib，
并只复制 Python bridge 使用的 `gi`、`cryptography` 和 `xprop`。构建机必须提供
`pkg-config` 或 `pkgconf`，以及 `gobject-introspection-1.0`；缺失会直接失败。
脚本在 AppImage 构建前会进入 `installer/linux/tools/` 执行 `sha256sum -c CHECKSUMS.sha256`，
并验证 linuxdeploy、GTK 插件、appimagetool 和 runtime。
烟测不会安装 deb，也不依赖系统安装路径，而是从 deb/AppImage 解包到同一工作区后
实际导入 GI、cryptography、bridge_linux，并检查 Rust launcher、入口、Node、xprop
和 `feature-parity.json`。
