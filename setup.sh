#!/bin/sh
# droidspaces-setup —— Linux 容器开发环境一键安装脚本（交互菜单 / 换源 / 幂等）
#
# 基于 jieapi/AiCode 的 provision.sh 与 lib/env-common.sh 移植（GPL-3.0）：
#   https://github.com/jieapi/AiCode
# 主要改动：合并为单文件、去除 App 专属逻辑（proot、凭据 helper、MARKER、
# Android SDK / Flutter 场景）、换源探测按当前 Alpine 分支与架构动态拼接、
# 新增 Docker 场景、适配 Droidspaces 等独立容器环境。
#
# 用法：
#   sh setup.sh                打开交互菜单
#   sh setup.sh --help         查看帮助

MIRRORS="mirrors.huaweicloud.com mirrors.tuna.tsinghua.edu.cn mirrors.ustc.edu.cn mirrors.cloud.tencent.com mirrors.aliyun.com"
MIRROR=""
BASE_PKGS="bash curl ripgrep git"
SCENARIO_IDS="common python node java go rust php docker base"

C_BOLD=$(printf '\033[1m')
C_CYAN=$(printf '\033[36m')
C_YELLOW=$(printf '\033[33m')
C_GREEN=$(printf '\033[32m')
C_RED=$(printf '\033[31m')
C_DIM=$(printf '\033[2m')
C_RESET=$(printf '\033[0m')

# ── 包管理器探测 ──
detect_pmgr() {
    if command -v apk >/dev/null 2>&1; then
        PMGR=apk
    elif command -v apt-get >/dev/null 2>&1; then
        PMGR=apt
    elif command -v dnf >/dev/null 2>&1; then
        PMGR=dnf
    elif command -v yum >/dev/null 2>&1; then
        PMGR=yum
    elif command -v pacman >/dev/null 2>&1; then
        PMGR=pacman
    else
        PMGR=""
    fi
}

# ── 按包管理器安装一批包 ──
pkg_add() {
    case "$PMGR" in
        apk)
            apk update
            apk add --no-cache "$@"
            ;;
        apt)
            export DEBIAN_FRONTEND=noninteractive
            apt-get update -y
            apt-get install -y "$@"
            ;;
        dnf) dnf install -y "$@" ;;
        yum) yum install -y "$@" ;;
        pacman) pacman -Sy --noconfirm "$@" ;;
        *)
            echo "未支持的包管理器（apk/apt-get/dnf/yum/pacman）" >&2
            return 1
            ;;
    esac
}

pkg_update() {
    case "$PMGR" in
        apk) apk update ;;
        apt) apt-get update -y ;;
        dnf) dnf makecache -y ;;
        yum) yum makecache -y ;;
        pacman) pacman -Sy --noconfirm ;;
    esac
}

# ── apt 下探测可用的 openjdk 包名 ──
apt_java_headless() {
    for p in openjdk-21-jdk-headless openjdk-17-jdk-headless; do
        if apt-cache policy "$p" 2>/dev/null | grep -q '^  Candidate: [0-9]'; then
            echo "$p"
            return 0
        fi
    done
    echo "openjdk-17-jdk-headless"
}

# ── 运行时 → 当前包管理器下的包名映射 ──
runtime_pkgs() {
    case "$PMGR:$1" in
        apk:node)    echo "nodejs npm" ;;
        apk:python)  echo "python3 py3-pip" ;;
        apk:java)    echo "openjdk21-jdk" ;;
        apk:go)      echo "go" ;;
        apk:rust)    echo "rust cargo" ;;
        apk:php)     echo "php84 composer" ;;
        apk:docker)  echo "docker docker-cli-compose" ;;
        apt:node)    echo "nodejs npm" ;;
        apt:python)  echo "python3 python3-pip python3-venv" ;;
        apt:java)    echo "$(apt_java_headless)" ;;
        apt:go)      echo "golang-go" ;;
        apt:rust)    echo "rustc cargo" ;;
        apt:php)     echo "php-cli composer" ;;
        apt:docker)  echo "docker.io docker-compose-v2" ;;
        dnf:node|yum:node)     echo "nodejs npm" ;;
        dnf:python|yum:python) echo "python3 python3-pip" ;;
        dnf:java|yum:java)     echo "java-21-openjdk-headless" ;;
        dnf:go|yum:go)         echo "golang" ;;
        dnf:rust|yum:rust)     echo "rust cargo" ;;
        dnf:php|yum:php)       echo "php-cli composer" ;;
        dnf:docker|yum:docker) echo "docker" ;;
        pacman:node)   echo "nodejs npm" ;;
        pacman:python) echo "python python-pip" ;;
        pacman:java)   echo "jdk21-openjdk" ;;
        pacman:go)     echo "go" ;;
        pacman:rust)   echo "rust" ;;
        pacman:php)    echo "php composer" ;;
        pacman:docker) echo "docker docker-compose" ;;
    esac
}

# ── 列出某包可用版本（最新在前）──
pkg_versions() {
    pkg="$1"
    case "$PMGR" in
        apk) apk search -e -v "$pkg" 2>/dev/null | grep -E "^$pkg-[0-9]" | sed -n "s/^$pkg-//p" | awk '{print $1}' | sort -Vu -r ;;
        apt) apt-cache madison "$pkg" 2>/dev/null | awk -F'|' '{gsub(/^ +| +$/, "", $2); print $2}' | sort -Vu -r ;;
        dnf) dnf list available --showduplicates "$pkg" 2>/dev/null | awk 'NR>2 {print $2}' | sort -Vu -r ;;
        yum) yum list available "$pkg" 2>/dev/null | awk 'NR>2 {print $2}' | sort -Vu -r ;;
        pacman) pacman -Si "$pkg" 2>/dev/null | sed -n 's/^Version *: //p' ;;
    esac
}

# ── 候选主版本包探测（java/php 等可多版本共存）──
runtime_candidates() {
    case "$PMGR:$1" in
        apk:java)
            for p in openjdk21-jdk openjdk17-jdk openjdk25-jdk openjdk11-jdk openjdk8-jdk; do
                [ -n "$(pkg_versions "$p" | head -1)" ] && echo "$p"
            done
            ;;
        apt:java)  apt-cache search '^openjdk-[0-9]*-jdk-headless$' 2>/dev/null | awk '{print $1}' | sort -V -r ;;
        dnf:java|yum:java)
            for p in java-21-openjdk-headless java-17-openjdk-headless; do
                [ -n "$(pkg_versions "$p" | head -1)" ] && echo "$p"
            done
            ;;
        pacman:java)
            for p in jdk21-openjdk jdk17-openjdk jdk-openjdk; do
                [ -n "$(pkg_versions "$p" | head -1)" ] && echo "$p"
            done
            ;;
        apk:php)
            for p in php84 php83 php85 php82; do
                [ -n "$(pkg_versions "$p" | head -1)" ] && echo "$p"
            done
            ;;
        apt:php)
            for p in php8.4-cli php8.3-cli php8.2-cli; do
                [ -n "$(pkg_versions "$p" | head -1)" ] && echo "$p"
            done
            ;;
        *)
            echo "$(runtime_pkgs "$1" | awk '{print $1}')"
            ;;
    esac
}

pick_candidate() {
    PICKED_PKG=""
    cands=$(runtime_candidates "$1")
    [ -z "$cands" ] && return 1
    n=1
    for c in $cands; do
        echo "    $n) $c"
        n=$((n + 1))
    done
    printf "选择主版本（序号）: "
    read ans
    case "$ans" in
        ""|*[!0-9]*) PICKED_PKG=$(echo "$cands" | head -1) ;;
        *) PICKED_PKG=$(echo "$cands" | sed -n "${ans}p" | head -1) ;;
    esac
    [ -z "$PICKED_PKG" ] && PICKED_PKG=$(echo "$cands" | head -1)
}

pkg_for() {
    case "$1" in
        node)   [ -n "$node_pkg" ] && echo "$node_pkg" || runtime_candidates node | head -1 ;;
        python) [ -n "$python_pkg" ] && echo "$python_pkg" || runtime_candidates python | head -1 ;;
        java)   [ -n "$java_pkg" ] && echo "$java_pkg" || runtime_candidates java | head -1 ;;
        go)     [ -n "$go_pkg" ] && echo "$go_pkg" || runtime_candidates go | head -1 ;;
        rust)   [ -n "$rust_pkg" ] && echo "$rust_pkg" || runtime_candidates rust | head -1 ;;
        php)    [ -n "$php_pkg" ] && echo "$php_pkg" || runtime_candidates php | head -1 ;;
        docker) [ -n "$docker_pkg" ] && echo "$docker_pkg" || runtime_candidates docker | head -1 ;;
    esac
}

ver_for() {
    pkg_versions "$(pkg_for "$1")" | head -1 | sed 's/-r[0-9]*$//'
}

runtime_install() {
    rest=$(runtime_pkgs "$1" | awk '{$1=""; sub(/^ /, ""); print}')
    if [ -n "$rest" ]; then
        echo "$(pkg_for "$1") $rest"
    else
        pkg_for "$1"
    fi
}

plan_line() {
    line="    · $1 → $2"
    if [ -n "$3" ]; then
        disp=$(echo "$3" | sed 's/-r[0-9]*$//')
        line="$line（v$disp）"
    fi
    echo "$line"
}

ask_yn() {
    def="$2"
    while :; do
        if [ "$def" = "y" ]; then
            printf "%s（默认安装）[Y/n]: " "$1"
        else
            printf "%s（默认跳过）[y/N]: " "$1"
        fi
        read ans
        [ -z "$ans" ] && ans="$def"
        case "$ans" in
            y|Y) return 0 ;;
            n|N) return 1 ;;
            *) echo "  请输入 y 或 n" ;;
        esac
    done
}

show_plan() {
    echo ""
    echo "══════════════ 安装清单 ══════════════"
    echo "  基础工具: $BASE_PKGS"
    runtimes="$1"
    if [ -n "$runtimes" ]; then
        echo "  运行时:"
        for r in $runtimes; do
            case "$r" in
                node)   plan_line "Node.js" "$(runtime_install node)" "$(ver_for node)" ;;
                python) plan_line "Python 3" "$(runtime_install python)" "$(ver_for python)" ;;
                java)   plan_line "Java" "$(runtime_install java)" "$(ver_for java)" ;;
                go)     plan_line "Go" "$(runtime_install go)" "$(ver_for go)" ;;
                rust)   plan_line "Rust" "$(runtime_install rust)" "$(ver_for rust)" ;;
                php)    plan_line "PHP" "$(runtime_install php)" "$(ver_for php)" ;;
                docker) plan_line "Docker" "$(runtime_install docker)" "$(ver_for docker)" ;;
            esac
        done
    else
        echo "  运行时: （未选择，仅装基础工具）"
    fi
    echo "══════════════════════════════════════"
    printf "  输入 y 开始安装，其它键返回菜单: "
    read ans
    [ "$ans" = "y" ] || [ "$ans" = "Y" ]
}

# ── 镜像换源 ──
http_code() {
    if command -v curl >/dev/null 2>&1; then
        curl -s -o /dev/null --max-time 8 -w '%{http_code}' "$1" 2>/dev/null || echo "000"
    elif command -v wget >/dev/null 2>&1; then
        wget -q -T 8 -O /dev/null "$1" 2>/dev/null && echo "200" || echo "000"
    else
        echo "000"
    fi
}

# Alpine 分支与架构（供探测与换源使用）
apk_branch() {
    branch=""
    if [ -f /etc/apk/repositories ]; then
        branch=$(sed -n 's#.*alpine/\([^/]*\)/.*#\1#p' /etc/apk/repositories 2>/dev/null | head -1)
    fi
    if [ -z "$branch" ] && [ -f /etc/os-release ]; then
        . /etc/os-release 2>/dev/null
        if [ "$ID" = "alpine" ] && [ -n "$VERSION_ID" ]; then
            branch="v$(echo "$VERSION_ID" | cut -d. -f1-2)"
        fi
    fi
    echo "${branch:-latest-stable}"
}

apk_arch() {
    a=$(apk --print-arch 2>/dev/null)
    [ -n "$a" ] && echo "$a" || uname -m
}

apk_scheme() {
    if [ -f /etc/ssl/certs/ca-certificates.crt ]; then echo "https"; else echo "http"; fi
}

probe_mirror() {
    m="$1"
    case "$PMGR" in
        apk)
            branch=$(apk_branch); arch=$(apk_arch); scheme=$(apk_scheme)
            code=$(http_code "$scheme://$m/alpine/$branch/main/$arch/APKINDEX.tar.gz")
            case "$code" in 2[0-9][0-9]) return 0 ;; *) return 1 ;; esac
            ;;
        apt)
            . /etc/os-release 2>/dev/null
            if [ "$ID" = "ubuntu" ]; then
                url="http://$m/ubuntu/dists/jammy/Release"
            else
                url="http://$m/debian/dists/stable/Release"
            fi
            code=$(http_code "$url")
            case "$code" in 2[0-9][0-9]|3[0-9][0-9]) return 0 ;; *) return 1 ;; esac
            ;;
        dnf|yum|pacman)
            code=$(http_code "https://$m/archlinux/core/os/x86_64/core.db")
            case "$code" in 2[0-9][0-9]|3[0-9][0-9]|4[0-9][0-9]) return 0 ;; *) return 1 ;; esac
            ;;
    esac
}

pick_mirror() {
    for m in $MIRRORS; do
        if probe_mirror "$m"; then
            MIRROR="$m"
            return 0
        fi
    done
    MIRROR=$(echo "$MIRRORS" | awk '{print $1}')
}

setup_mirror() {
    [ -z "$MIRROR" ] && pick_mirror
    case "$PMGR" in
        apk) setup_apk_mirror ;;
        apt) setup_apt_mirror ;;
        dnf) setup_dnf_mirror ;;
        yum) echo "yum（RHEL/CentOS）暂不支持自动换源，使用默认源" >&2 ;;
        pacman) setup_pacman_mirror ;;
    esac
}

setup_apk_mirror() {
    mkdir -p /etc/apk
    branch=$(apk_branch)
    scheme=$(apk_scheme)
    [ -f /etc/apk/repositories ] && cp /etc/apk/repositories /etc/apk/repositories.bak 2>/dev/null
    cat > /etc/apk/repositories <<EOF
$scheme://$MIRROR/alpine/$branch/main
$scheme://$MIRROR/alpine/$branch/community
EOF
}

setup_apt_mirror() {
    . /etc/os-release 2>/dev/null
    codename="${VERSION_CODENAME:-}"
    [ -z "$codename" ] && { echo "无法识别 apt 版本代号，跳过换源" >&2; return 1; }
    arch=$(dpkg --print-architecture 2>/dev/null || uname -m)
    case "$ID" in
        ubuntu)
            case "$arch" in
                amd64|i386) repo="ubuntu" ;;
                *) repo="ubuntu-ports" ;;
            esac
            uri="http://$MIRROR/$repo/"
            suites="$codename $codename-updates $codename-backports $codename-security"
            components="main restricted universe multiverse"
            ;;
        debian)
            uri="http://$MIRROR/debian/"
            suites="$codename $codename-updates $codename-backports"
            components="main contrib non-free non-free-firmware"
            security_uri="http://$MIRROR/debian-security/"
            ;;
        *) echo "不支持的 apt 发行版：$ID，跳过换源" >&2; return 1 ;;
    esac
    signed_by=""
    [ -f /usr/share/keyrings/ubuntu-archive-keyring.gpg ] && signed_by="Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg"
    [ -f /usr/share/keyrings/debian-archive-keyring.gpg ] && signed_by="Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg"
    backup_dir=/etc/apt/mirror-backup
    rm -rf "$backup_dir" && mkdir -p "$backup_dir"
    [ -f /etc/apt/sources.list ] && cp /etc/apt/sources.list "$backup_dir/" 2>/dev/null
    [ -d /etc/apt/sources.list.d ] && cp -a /etc/apt/sources.list.d "$backup_dir/" 2>/dev/null
    rm -f /etc/apt/sources.list
    rm -rf /etc/apt/sources.list.d
    mkdir -p /etc/apt/sources.list.d
    {
        echo "Types: deb"
        echo "URIs: $uri"
        echo "Suites: $suites"
        echo "Components: $components"
        [ -n "$signed_by" ] && echo "$signed_by"
    } > /etc/apt/sources.list.d/dsetup-mirror.sources
    if [ -n "$security_uri" ]; then
        {
            echo "Types: deb"
            echo "URIs: $security_uri"
            echo "Suites: $codename-security"
            echo "Components: $components"
            [ -n "$signed_by" ] && echo "$signed_by"
        } > /etc/apt/sources.list.d/dsetup-mirror-security.sources
    fi
    if ! apt-get update -y; then
        echo "换源后 apt update 失败，已恢复原源配置" >&2
        rm -rf /etc/apt/sources.list.d
        [ -f "$backup_dir/sources.list" ] && cp "$backup_dir/sources.list" /etc/apt/sources.list
        [ -d "$backup_dir/sources.list.d" ] && mv "$backup_dir/sources.list.d" /etc/apt/sources.list.d
        rm -rf "$backup_dir"
        return 1
    fi
    rm -rf "$backup_dir"
    return 0
}

setup_dnf_mirror() {
    backup_dir=/etc/yum.repos.d/mirror-backup
    rm -rf "$backup_dir" && mkdir -p "$backup_dir"
    cp -a /etc/yum.repos.d/ "$backup_dir/" 2>/dev/null
    rm -f /etc/yum.repos.d/*.repo
    cat > /etc/yum.repos.d/fedora.repo <<EOF
[fedora]
name=Fedora \$releasever - \$basearch
baseurl=https://$MIRROR/fedora/releases/\$releasever/Everything/\$basearch/os/
enabled=1
gpgcheck=1
EOF
    cat > /etc/yum.repos.d/fedora-updates.repo <<EOF
[updates]
name=Fedora \$releasever - \$basearch - Updates
baseurl=https://$MIRROR/fedora/updates/\$releasever/\$basearch/
enabled=1
gpgcheck=1
EOF
    if ! dnf makecache -y >/dev/null 2>&1; then
        echo "换源后 dnf makecache 失败，已恢复原 repo 配置" >&2
        rm -f /etc/yum.repos.d/fedora.repo /etc/yum.repos.d/fedora-updates.repo
        cp -a "$backup_dir/." /etc/yum.repos.d/ 2>/dev/null
        rm -rf "$backup_dir"
        return 1
    fi
    rm -rf "$backup_dir"
    return 0
}

setup_pacman_mirror() {
    backup=/etc/pacman.d/mirrorlist
    [ -f "$backup" ] && cp "$backup" "$backup.backup"
    cat > "$backup" <<EOF
Server = https://$MIRROR/archlinux/\$repo/os/\$arch
EOF
    if ! pacman -Sy --noconfirm >/dev/null 2>&1; then
        echo "换源后 pacman -Sy 失败，已恢复原 mirrorlist" >&2
        [ -f "$backup.backup" ] && mv "$backup.backup" "$backup"
        return 1
    fi
    rm -f "$backup.backup"
    return 0
}

ask_mirror() {
    echo ""
    echo "选择镜像源："
    echo "    1) 自动探测（推荐）"
    n=2
    for m in $MIRRORS; do
        echo "    $n) $m"
        n=$((n + 1))
    done
    echo "    0) 不换源（保持默认）"
    printf "输入序号（回车默认 1）: "
    read ans
    case "$ans" in
        ""|*[!0-9]*|1)
            pick_mirror
            ;;
        0)
            echo "保持默认源，不换源。"
            return 0
            ;;
        *)
            MIRROR=$(echo "$MIRRORS" | awk -v i="$((ans - 1))" '{print $i}')
            [ -z "$MIRROR" ] && { echo "序号无效，使用自动探测。"; pick_mirror; }
            ;;
    esac
    setup_mirror
}

# ── 自定义安装 ──
install_custom() {
    echo ""
    echo "自定义安装将同时安装基础工具（$BASE_PKGS）与所选运行时。"
    echo ""
    ask_mirror
    echo "正在更新软件包列表..."
    pkg_update || { echo "${C_RED}更新软件包列表失败，请检查网络后重试。${C_RESET}"; return 1; }
    echo ""
    echo "请选择需要安装的依赖"
    runtimes=""
    node_pkg=""; python_pkg=""; java_pkg=""; go_pkg=""; rust_pkg=""; php_pkg=""; docker_pkg=""
    if ask_yn "是否安装 Node.js？" y; then
        echo "  Node.js 可用主版本："
        pick_candidate node
        node_pkg=$PICKED_PKG
        runtimes="$runtimes node"
    fi
    if ask_yn "是否安装 Python 3？" y; then
        echo "  Python 3 可用主版本："
        pick_candidate python
        python_pkg=$PICKED_PKG
        runtimes="$runtimes python"
    fi
    if ask_yn "是否安装 Java？" n; then
        echo "  Java 可用主版本："
        pick_candidate java
        java_pkg=$PICKED_PKG
        runtimes="$runtimes java"
    fi
    if ask_yn "是否安装 Go？" n; then
        echo "  Go 可用主版本："
        pick_candidate go
        go_pkg=$PICKED_PKG
        runtimes="$runtimes go"
    fi
    if ask_yn "是否安装 Rust？" n; then
        echo "  Rust 可用主版本："
        pick_candidate rust
        rust_pkg=$PICKED_PKG
        runtimes="$runtimes rust"
    fi
    if ask_yn "是否安装 PHP？" n; then
        echo "  PHP 可用主版本："
        pick_candidate php
        php_pkg=$PICKED_PKG
        runtimes="$runtimes php"
    fi
    if ask_yn "是否安装 Docker？" n; then
        echo "  Docker 可用主版本："
        pick_candidate docker
        docker_pkg=$PICKED_PKG
        runtimes="$runtimes docker"
    fi
    if [ -z "$runtimes" ]; then
        echo "未选择任何运行时，将仅安装基础工具（$BASE_PKGS）。"
    fi
    show_plan "$runtimes" || return 2
    echo ""
    echo "开始安装所选依赖（可能需要几分钟，请耐心等待）..."
    pkgs="$BASE_PKGS"
    for r in $runtimes; do
        pkgs="$pkgs $(runtime_install "$r")"
    done
    pkg_add $pkgs || return 1
    for r in $runtimes; do
        [ "$r" = "docker" ] && enable_docker
    done
    setup_timezone
    return 0
}

# ── Docker 服务启用（OpenRC / systemd）──
enable_docker() {
    if command -v rc-update >/dev/null 2>&1; then
        rc-update add docker default 2>/dev/null
        rc-service docker start 2>/dev/null || echo "${C_YELLOW}Docker 已安装，启动失败时可手动执行 rc-service docker start 查看原因。${C_RESET}"
    elif command -v systemctl >/dev/null 2>&1; then
        systemctl enable --now docker 2>/dev/null || echo "${C_YELLOW}Docker 已安装，启动失败时可手动执行 systemctl start docker 查看原因。${C_RESET}"
    fi
}

# ── 时区设置为北京时间（Asia/Shanghai）──
setup_timezone() {
    tz="Asia/Shanghai"
    if [ ! -e "/usr/share/zoneinfo/$tz" ]; then
        pkg_add tzdata >/dev/null 2>&1 || true
    fi
    if [ ! -e "/usr/share/zoneinfo/$tz" ]; then
        echo "${C_YELLOW}未找到时区数据 $tz，跳过时区设置。${C_RESET}"
        return 0
    fi
    if command -v timedatectl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
        timedatectl set-timezone "$tz" >/dev/null 2>&1 || true
    fi
    ln -sf "/usr/share/zoneinfo/$tz" /etc/localtime 2>/dev/null
    echo "$tz" > /etc/timezone 2>/dev/null
    export TZ="$tz"
    echo "${C_GREEN}时区已设置为北京时间（$tz）${C_RESET}"
}

# ── 已安装运行时一览 ──
list_installed() {
    echo ""
    echo "已安装运行时："
    for c in "node:Node.js" "python3:Python 3" "java:Java" "go:Go" "rustc:Rust" "php:PHP" "git:Git" "rg:ripgrep" "docker:Docker"; do
        cmd=${c%%:*}
        name=${c#*:}
        if command -v "$cmd" >/dev/null 2>&1; then
            ver=$("$cmd" --version 2>&1 | head -1)
            echo "  · $name：$ver"
        else
            echo "  · $name：（未安装）"
        fi
    done
}

# ── 场景定义 ──
scenario_name_common() { echo "通用开发（基础工具 + Node.js + Python 3）"; }
scenario_name_python() { echo "Python 开发（Python 3 + pip）"; }
scenario_name_node()   { echo "Node.js / 前端开发（Node.js + npm）"; }
scenario_name_java()   { echo "Java 开发（JDK）"; }
scenario_name_go()     { echo "Go 开发"; }
scenario_name_rust()   { echo "Rust 开发（rustc + cargo）"; }
scenario_name_php()    { echo "PHP 开发（PHP + Composer）"; }
scenario_name_docker() { echo "Docker（docker + compose）"; }
scenario_name_base()   { echo "仅基础工具（bash curl ripgrep git）"; }

scenario_name() {
    fn="scenario_name_$1"
    if command -v "$fn" >/dev/null 2>&1; then "$fn"; else echo "$1"; fi
}

install_scenario() {
    fn="install_scenario_$1"
    if command -v "$fn" >/dev/null 2>&1; then "$fn"; else echo "${C_RED}未知场景：$1${C_RESET}"; return 1; fi
}

# ── 轻场景安装器 ──
install_light_runtimes() {
    runtimes="$1"
    ask_mirror
    echo ""
    echo "正在更新软件包列表..."
    pkg_update || { echo "${C_RED}更新软件包列表失败，请检查网络后重试。${C_RESET}"; return 1; }
    echo ""
    show_plan "$runtimes" || return 2
    echo ""
    echo "开始安装（可能需要几分钟，请耐心等待）..."
    pkgs="$BASE_PKGS"
    for r in $runtimes; do
        pkgs="$pkgs $(runtime_install "$r")"
    done
    pkg_add $pkgs || return 1
    case "$runtimes" in *docker*) enable_docker ;; esac
    setup_timezone
    return 0
}

install_scenario_common() { install_light_runtimes "node python"; }
install_scenario_python() { install_light_runtimes "python"; }
install_scenario_node()   { install_light_runtimes "node"; }
install_scenario_java()   { install_light_runtimes "java"; }
install_scenario_go()     { install_light_runtimes "go"; }
install_scenario_rust()   { install_light_runtimes "rust"; }
install_scenario_php()    { install_light_runtimes "php"; }
install_scenario_docker() { install_light_runtimes "docker"; }
install_scenario_base()   { install_light_runtimes ""; }

env_install_menu() {
    TOTAL=$(echo $SCENARIO_IDS | wc -w)
    CUSTOM_IDX=$((TOTAL + 1))
    MIRROR_IDX=$((TOTAL + 2))
    TZ_IDX=$((TOTAL + 3))
    LIST_IDX=$((TOTAL + 4))
    EXIT_IDX=$((TOTAL + 5))
    while :; do
        echo ""
        echo "${C_CYAN}环境安装${C_RESET} — 选择要安装的开发环境"
        echo "${C_YELLOW}──────────────────────────────${C_RESET}"
        i=1
        for id in $SCENARIO_IDS; do
            printf "  ${C_GREEN}%d.${C_RESET} %s\n" "$i" "$(scenario_name "$id")"
            i=$((i + 1))
        done
        printf "  ${C_GREEN}%d.${C_RESET} 自定义安装（逐项勾选）\n" "$CUSTOM_IDX"
        printf "  ${C_GREEN}%d.${C_RESET} 仅换软件源\n" "$MIRROR_IDX"
        printf "  ${C_GREEN}%d.${C_RESET} 设为北京时间（Asia/Shanghai）\n" "$TZ_IDX"
        printf "  ${C_GREEN}%d.${C_RESET} 查看已安装运行时\n" "$LIST_IDX"
        printf "  ${C_DIM}%d. 退出${C_RESET}\n" "$EXIT_IDX"
        echo "${C_YELLOW}──────────────────────────────${C_RESET}"
        printf "请选择: "
        if ! read choice; then
            echo ""
            break
        fi
        case "$choice" in
            ""|*[!0-9]*)
                echo "${C_RED}无效输入，请重新选择。${C_RESET}"
                continue
                ;;
        esac
        if [ "$choice" -ge 1 ] && [ "$choice" -le "$TOTAL" ]; then
            id=$(echo $SCENARIO_IDS | awk -v i="$choice" '{print $i}')
            install_scenario "$id"
            rc=$?
            case "$rc" in
                0) echo ""; echo "${C_GREEN}安装完成。${C_RESET}" ;;
                2) echo ""; echo "已取消，返回菜单。" ;;
                *) echo ""; echo "${C_RED}安装失败，可重试或换一个镜像源。${C_RESET}" ;;
            esac
        elif [ "$choice" -eq "$CUSTOM_IDX" ]; then
            install_custom
            rc=$?
            case "$rc" in
                0) echo ""; echo "${C_GREEN}安装完成。${C_RESET}" ;;
                2) echo ""; echo "已取消，返回菜单。" ;;
                *) echo ""; echo "${C_RED}安装失败，可重试或换一个镜像源。${C_RESET}" ;;
            esac
        elif [ "$choice" -eq "$MIRROR_IDX" ]; then
            ask_mirror
            echo "软件源已更新。"
        elif [ "$choice" -eq "$TZ_IDX" ]; then
            setup_timezone
        elif [ "$choice" -eq "$LIST_IDX" ]; then
            list_installed
        elif [ "$choice" -eq "$EXIT_IDX" ]; then
            break
        else
            echo "${C_RED}无效输入，请重新选择。${C_RESET}"
        fi
    done
}

usage() {
    cat <<EOF
用法: sh setup.sh [选项]

  （无参数）    打开交互式环境安装菜单
  --env         同上（兼容 provision.sh --env）
  --help        显示本帮助

支持的发行版：Alpine (apk)、Debian/Ubuntu (apt)、Fedora/RHEL (dnf/yum)、Arch (pacman)
支持的架构：x86_64 / aarch64 等（取决于发行版仓库）
EOF
}

case "$1" in
    -h|--help)
        usage
        exit 0
        ;;
    ""|--env)
        detect_pmgr
        if [ -z "$PMGR" ]; then
            echo "${C_RED}未识别的包管理器（apk/apt-get/dnf/yum/pacman），无法安装依赖。${C_RESET}"
            exit 1
        fi
        env_install_menu
        ;;
    *)
        usage
        exit 2
        ;;
esac
