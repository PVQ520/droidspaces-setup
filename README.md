# droidspaces-setup

Linux 容器开发环境一键安装脚本（交互菜单 / 国内镜像换源 / 幂等可重复执行）。

面向 **Droidspaces** 等独立 Linux 容器（Alpine / Debian / Ubuntu / Fedora / Arch），也可用于普通 Linux 服务器。

移植自 [jieapi/AiCode](https://github.com/jieapi/AiCode) 的 `provision.sh` + `lib/env-common.sh`（GPL-3.0），去掉了 App 专属逻辑，合并为单文件，并补充 Alpine 动态分支探测与 Docker 场景。

## 一键安装（复制即用）

```sh
sh -c "$(curl -fsSL https://cdn.jsdelivr.net/gh/PVQ520/droidspaces-setup@main/setup.sh)"
```

jsDelivr 是国内可直连的 GitHub CDN，自动代理 `raw.githubusercontent.com`，不用再手工套 `gh-proxy`。

备用（jsDelivr 不可用时）：

```sh
sh -c "$(curl -fsSL https://gh-proxy.com/https://raw.githubusercontent.com/PVQ520/droidspaces-setup/main/setup.sh)"
```

装成常驻命令 `dsetup`，以后直接敲 `dsetup`：

```sh
curl -fsSL -o /usr/local/bin/dsetup https://cdn.jsdelivr.net/gh/PVQ520/droidspaces-setup@main/setup.sh && chmod +x /usr/local/bin/dsetup && dsetup
```

> 为什么用 `sh -c "$(...)"` 而不是 `curl ... | sh`：本脚本有交互菜单，管道会让 `sh` 的 stdin 变成脚本内容而不是终端，菜单读不到输入。`sh -c` 形式 stdin 仍是终端，菜单正常。想看脚本内容可以先 `curl -fsSL ... -o setup.sh` 再 `sh setup.sh`。

## 特性

- 单文件，POSIX sh（busybox ash 可直接运行），无 bash 依赖
- 自动识别包管理器：`apk` / `apt` / `dnf` / `yum` / `pacman`
- 自动识别 Alpine 分支与架构（如 `v3.23` / `aarch64`），换源探测按实际值拼接
- 多镜像自动探测：华为云 / 清华 / 中科大 / 腾讯云 / 阿里云（探测失败自动跳过）
- 场景安装：通用 / Python / Node.js / Java / Go / Rust / PHP / Docker / 仅基础工具
- 自定义安装：逐项勾选运行时，Java、PHP 可选主版本（如 openjdk 21/17、php84/83）
- 安装清单确认、已安装运行时查看、幂等可重复执行
- 自动设置北京时间（Asia/Shanghai）：每次安装完成后自动执行，菜单里也提供单独选项
- 兼容 Alpine（musl）：全部使用发行版原生包，不下载 glibc 预编译二进制

## 交互菜单

```
环境安装 — 选择要安装的开发环境
──────────────────────────────
  1. 通用开发（基础工具 + Node.js + Python 3）
  2. Python 开发（Python 3 + pip）
  3. Node.js / 前端开发（Node.js + npm）
  4. Java 开发（JDK）
  5. Go 开发
  6. Rust 开发（rustc + cargo）
  7. PHP 开发（PHP + Composer）
  8. Docker（docker + compose）
  9. 仅基础工具（bash curl ripgrep git）
  10. 自定义安装（逐项勾选）
  11. 仅换软件源
  12. 设为北京时间（Asia/Shanghai）
  13. 查看已安装运行时
  14. 退出
```

基础工具（`bash curl ripgrep git`）在任何场景下都会一并安装。

## Droidspaces 环境说明

- 在容器内以 root 执行，OpenRC 下 Docker 会自动执行 `rc-update add docker default` 与 `rc-service docker start`；systemd 下使用 `systemctl enable --now docker`。
- Alpine 使用 musl libc，脚本只安装发行版仓库的 musl 原生包，不要手动混用 glibc 二进制（如官方 nodejs tar 包、Adoptium JDK）。
- 换源前的 `/etc/apk/repositories` 会备份为 `/etc/apk/repositories.bak`。

## 许可证

本项目采用 [GPL-3.0](LICENSE)，基于 [jieapi/AiCode](https://github.com/jieapi/AiCode)（GPL-3.0）移植修改。
