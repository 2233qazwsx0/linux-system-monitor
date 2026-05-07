#!/bin/bash

set -e

CYAN='\033[0;36m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

PROJECT_NAME="sysmon"
INSTALL_DIR="/opt/${PROJECT_NAME}"
SERVICE_NAME="sysmon"
LOG_FILE="/var/log/${PROJECT_NAME}.log"

log_info() {
    echo -e "${CYAN}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

check_root() {
    if [ "$EUID" -ne 0 ]; then
        log_warning "建议使用 root 权限运行以安装系统服务"
        return 1
    fi
    return 0
}

detect_os() {
    log_info "检测操作系统..."
    
    if [ -f /etc/os-release ]; then
        . /etc/os-release
        OS_NAME=$ID
        OS_VERSION=$VERSION_ID
        OS_PRETTY_NAME=$PRETTY_NAME
    elif [ -f /etc/redhat-release ]; then
        OS_NAME="rhel"
        OS_PRETTY_NAME=$(cat /etc/redhat-release)
    elif [ -f /etc/debian_version ]; then
        OS_NAME="debian"
        OS_PRETTY_NAME="Debian"
    else
        OS_NAME="unknown"
        OS_PRETTY_NAME="Unknown Linux"
    fi
    
    log_success "检测到: ${OS_PRETTY_NAME}"
    echo "$OS_NAME"
}

detect_package_manager() {
    log_info "检测包管理器..."
    
    if command -v apt-get &> /dev/null; then
        echo "apt"
    elif command -v dnf &> /dev/null; then
        echo "dnf"
    elif command -v yum &> /dev/null; then
        echo "yum"
    elif command -v pacman &> /dev/null; then
        echo "pacman"
    elif command -v zypper &> /dev/null; then
        echo "zypper"
    elif command -v apk &> /dev/null; then
        echo "apk"
    else
        echo "unknown"
    fi
}

install_rust() {
    log_info "检查 Rust 环境..."
    
    if command -v rustc &> /dev/null; then
        RUST_VERSION=$(rustc --version)
        log_success "Rust 已安装: $RUST_VERSION"
        return 0
    fi
    
    log_info "安装 Rust..."
    
    if command -v curl &> /dev/null; then
        curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
    elif command -v wget &> /dev/null; then
        wget -qO- https://sh.rustup.rs | sh -s -- -y
    else
        log_error "需要 curl 或 wget 来安装 Rust"
        return 1
    fi
    
    if [ -f "$HOME/.cargo/env" ]; then
        . "$HOME/.cargo/env"
    fi
    
    export PATH="$HOME/.cargo/bin:$PATH"
    
    if command -v rustc &> /dev/null; then
        log_success "Rust 安装成功"
        return 0
    else
        log_error "Rust 安装失败"
        return 1
    fi
}

install_dependencies() {
    local pkg_manager=$1
    local os_name=$2
    
    log_info "安装系统依赖..."
    
    case $pkg_manager in
        apt)
            export DEBIAN_FRONTEND=noninteractive
            apt-get update -qq
            apt-get install -y -qq build-essential pkg-config libssl-dev
            ;;
        dnf|yum)
            yum groupinstall -y -q "Development Tools"
            yum install -y -q pkgconfig openssl-devel
            ;;
        pacman)
            pacman -Sy --noconfirm base-devel
            ;;
        zypper)
            zypper -n install -t pattern devel_basis
            zypper -n install openssl-devel
            ;;
        apk)
            apk add --no-cache build-base openssl-dev
            ;;
        *)
            log_warning "无法自动安装依赖，请手动安装: build-essential, pkg-config, libssl-dev"
            ;;
    esac
    
    log_success "系统依赖安装完成"
}

build_project() {
    log_info "构建项目..."
    
    if [ -f "$HOME/.cargo/env" ]; then
        . "$HOME/.cargo/env"
    fi
    export PATH="$HOME/.cargo/bin:$PATH"
    
    if [ ! -f "Cargo.toml" ]; then
        log_error "Cargo.toml 未找到，请确保在项目目录中运行"
        return 1
    fi
    
    cargo build --release 2>&1
    
    if [ $? -eq 0 ]; then
        log_success "构建成功"
        return 0
    else
        log_error "构建失败"
        return 1
    fi
}

create_directory() {
    log_info "创建安装目录..."
    
    if [ ! -d "$INSTALL_DIR" ]; then
        mkdir -p "$INSTALL_DIR"
        log_success "创建目录: $INSTALL_DIR"
    else
        log_warning "目录已存在: $INSTALL_DIR"
    fi
}

install_binary() {
    log_info "安装二进制文件..."
    
    if [ -f "target/release/${PROJECT_NAME}" ]; then
        cp "target/release/${PROJECT_NAME}" "$INSTALL_DIR/"
        chmod +x "$INSTALL_DIR/${PROJECT_NAME}"
        log_success "安装完成: $INSTALL_DIR/${PROJECT_NAME}"
    else
        log_error "二进制文件未找到"
        return 1
    fi
    
    if [ -d "frontend" ]; then
        cp -r frontend "$INSTALL_DIR/"
        log_success "复制前端文件"
    fi
}

create_systemd_service() {
    log_info "创建 systemd 服务..."
    
    cat > "/etc/systemd/system/${SERVICE_NAME}.service" << EOF
[Unit]
Description=Linux System Monitor
After=network.target

[Service]
Type=simple
User=root
WorkingDirectory=${INSTALL_DIR}
ExecStart=${INSTALL_DIR}/${PROJECT_NAME}
Restart=always
RestartSec=5
StandardOutput=append:${INSTALL_DIR}/sysmon.log
StandardError=append:${INSTALL_DIR}/sysmon.log

[Install]
WantedBy=multi-user.target
EOF
    
    systemctl daemon-reload
    log_success "systemd 服务已创建"
}

create_init_script() {
    log_info "创建 SysV init 脚本..."
    
    cat > "/etc/init.d/${SERVICE_NAME}" << 'EOF'
#!/bin/bash
### BEGIN INIT INFO
# Provides:          sysmon
# Required-Start:    $local_fs $remote_fs $network
# Required-Stop:    $local_fs $remote_fs $network
# Default-Start:     2 3 4 5
# Default-Stop:      0 1 6
# Short-Description: Linux System Monitor
# Description:       Real-time system monitoring service
### END INIT INFO

NAME=sysmon
DAEMON=/opt/sysmon/sysmon
PIDFILE=/var/run/sysmon.pid

case "$1" in
    start)
        echo "Starting $NAME..."
        cd /opt/sysmon
        $DAEMON &
        echo $! > $PIDFILE
        echo "$NAME started"
        ;;
    stop)
        echo "Stopping $NAME..."
        if [ -f $PIDFILE ]; then
            kill $(cat $PIDFILE)
            rm $PIDFILE
        fi
        echo "$NAME stopped"
        ;;
    restart)
        $0 stop
        sleep 2
        $0 start
        ;;
    status)
        if [ -f $PIDFILE ]; then
            echo "$NAME is running (PID: $(cat $PIDFILE))"
        else
            echo "$NAME is not running"
        fi
        ;;
    *)
        echo "Usage: $0 {start|stop|restart|status}"
        exit 1
        ;;
esac

exit 0
EOF
    
    chmod +x "/etc/init.d/${SERVICE_NAME}"
    log_success "SysV init 脚本已创建"
}

start_service() {
    log_info "启动服务..."
    
    if command -v systemctl &> /dev/null; then
        systemctl enable ${SERVICE_NAME}.service
        systemctl start ${SERVICE_NAME}.service
        
        if systemctl is-active --quiet ${SERVICE_NAME}.service; then
            log_success "服务已启动并设置为开机启动"
        else
            log_warning "服务启动失败，请检查日志"
        fi
    elif [ -f "/etc/init.d/${SERVICE_NAME}" ]; then
        if command -v update-rc.d &> /dev/null; then
            update-rc.d ${SERVICE_NAME} defaults
        elif command -v chkconfig &> /dev/null; then
            chkconfig --add ${SERVICE_NAME}
        fi
        /etc/init.d/${SERVICE_NAME} start
        log_success "服务已启动"
    else
        log_warning "无法自动启动服务，请手动运行: $INSTALL_DIR/${PROJECT_NAME}"
    fi
}

main() {
    echo ""
    echo -e "${CYAN}╔════════════════════════════════════════════════╗${NC}"
    echo -e "${CYAN}║     SysMon - Linux 系统监控工具安装程序        ║${NC}"
    echo -e "${CYAN}╚════════════════════════════════════════════════╝${NC}"
    echo ""
    
    cd "$(dirname "$0")"
    
    os_name=$(detect_os)
    pkg_manager=$(detect_package_manager)
    
    log_info "包管理器: $pkg_manager"
    
    install_dependencies "$pkg_manager" "$os_name"
    
    if ! install_rust; then
        log_error "Rust 安装失败"
        exit 1
    fi
    
    if ! build_project; then
        log_error "项目构建失败"
        exit 1
    fi
    
    if check_root; then
        create_directory
        install_binary
        
        if command -v systemctl &> /dev/null; then
            create_systemd_service
        elif [ -f "/etc/init.d/init" ]; then
            create_init_script
        fi
        
        start_service
    else
        log_info "非 root 模式：仅构建项目"
        mkdir -p "$HOME/${PROJECT_NAME}"
        cp target/release/${PROJECT_NAME} "$HOME/${PROJECT_NAME}/" 2>/dev/null || true
        cp -r frontend "$HOME/${PROJECT_NAME}/" 2>/dev/null || true
        log_success "构建完成，可手动运行: $HOME/${PROJECT_NAME}/${PROJECT_NAME}"
    fi
    
    echo ""
    echo -e "${GREEN}╔════════════════════════════════════════════════╗${NC}"
    echo -e "${GREEN}║              安装完成！                          ║${NC}"
    echo -e "${GREEN}╚════════════════════════════════════════════════╝${NC}"
    echo ""
    echo -e "  访问地址: ${CYAN}http://localhost:8080${NC}"
    echo -e "  WebSocket: ${CYAN}ws://localhost:8080/ws${NC}"
    echo ""
    echo -e "  服务管理命令:"
    echo -e "    systemctl start ${SERVICE_NAME}    # 启动"
    echo -e "    systemctl stop ${SERVICE_NAME}     # 停止"
    echo -e "    systemctl status ${SERVICE_NAME}    # 状态"
    echo ""
    echo -e "  或直接运行: ${CYAN}$INSTALL_DIR/${PROJECT_NAME}${NC}"
    echo ""
}

main "$@"
