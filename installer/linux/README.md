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

校验：`sha256sum -c installer/linux/tools/CHECKSUMS.sha256`

AppImage 工具是 continuous 构建；替换时必须同步更新 `CHECKSUMS.sha256`，并在 PR
说明里记录来源 URL、下载日期和 sha256。

## 输出

默认输出到仓库根部 `download/`：

- `download/whale-girl_<版本>_amd64.deb`
- `download/WhaleGirl-<版本>-x86_64.AppImage`
- `download/SHA256SUMS-linux.txt`

构建：

```bash
bash linux/scripts/build-package.sh --mode both
```

Linux 构建机仍需安装 `dpkg-deb`、GTK 4 开发头文件、`pkg-config`、
Python 3.12/GI 和常规编译工具；这些是系统构建依赖，不随 AppImage 工具重复打包。
