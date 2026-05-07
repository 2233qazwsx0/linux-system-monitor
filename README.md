<p align="center">
  <img src="https://img.shields.io/badge/Rust-1.70+-orange.svg?style=for-the-badge&logo=rust" alt="Rust">
  <img src="https://img.shields.io/badge/WebSocket-Enabled-green.svg?style=for-the-badge" alt="WebSocket">
  <img src="https://img.shields.io/badge/License-MIT-blue.svg?style=for-the-badge" alt="License">
  <img src="https://img.shields.io/github/v/release/sysmon/linux-system-monitor?style=for-the-badge" alt="GitHub release (latest by date)">
</p>

<h1 align="center">🖥️ SysMon - Linux 系统监控工具</h1>

<p align="center">
  <strong>高性能、实时、优雅的 Linux 系统监控解决方案</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/CPU%20Monitor-Real--time-brightgreen?style=for-the-badge" alt="CPU">
  <img src="https://img.shields.io/badge/Memory%20Monitor-Real--time-brightgreen?style=for-the-badge" alt="Memory">
  <img src="https://img.shields.io/badge/Disk%20IO-Real--time-brightgreen?style=for-the-badge" alt="Disk">
  <img src="https://img.shields.io/badge/History-1%20Hour-yellow?style=for-the-badge" alt="History">
</p>

---

<div align="center">

![SysMon Demo](https://img.shields.io/badge/View-Demo-ff6b6b?style=for-the-badge)

</div>

---

## ✨ 功能特性

| 功能 | 描述 |
|------|------|
| ⚡ **实时监控** | CPU、内存、磁盘 IO 数据每秒更新 |
| 📊 **可视化图表** | 使用 ECharts 渲染精美的实时图表 |
| 🔌 **WebSocket 推送** | 服务端主动推送，无需轮询 |
| 📜 **历史数据** | 支持查询最近 1 小时的数据 |
| 🎨 **现代化界面** | 响应式设计，支持深色模式 |
| 🚀 **高性能** | 使用 Rust 构建，内存占用 < 50MB |
| 🔧 **跨平台** | 支持所有主流 Linux 发行版 |

## 🚀 快速开始

### 一键安装 (推荐)

```bash
curl -sSL https://raw.githubusercontent.com/sysmon/linux-system-monitor/main/setup.sh | bash
```

### 手动安装

#### 1. 克隆项目

```bash
git clone https://github.com/sysmon/linux-system-monitor.git
cd linux-system-monitor
```

#### 2. 安装依赖

**Ubuntu / Debian:**
```bash
sudo apt update
sudo apt install build-essential pkg-config libssl-dev
```

**Fedora / RHEL / CentOS:**
```bash
sudo dnf groupinstall "Development Tools"
sudo dnf install pkgconfig openssl-devel
```

**Arch Linux:**
```bash
sudo pacman -S base-devel
```

**Alpine Linux:**
```bash
apk add --no-cache build-base openssl-dev
```

#### 3. 安装 Rust

```bash
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
source $HOME/.cargo/env
```

#### 4. 构建项目

```bash
cargo build --release
```

#### 5. 运行

```bash
./target/release/sysmon
```

### Docker 部署

```dockerfile
FROM rust:1.70 as builder
WORKDIR /build
COPY . .
RUN apt-get update && apt-get install -y libsdl2-dev && \
    cargo build --release

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y libsdl2-2.0-0 && \
    mkdir /app
COPY --from=builder /build/target/release/sysmon /app/
COPY --from=builder /build/frontend /app/frontend
WORKDIR /app
EXPOSE 8080
CMD ["./sysmon"]
```

## 📡 API 接口

### WebSocket 端点

```
ws://localhost:8080/ws
```

**推送数据格式:**
```json
{
  "type": "realtime",
  "timestamp": 1700000000,
  "cpu": {
    "usage": 45.5,
    "per_core": [40.0, 50.0, 45.0, 47.0]
  },
  "memory": {
    "total": 16384,
    "used": 8192,
    "usage_percent": 50.0
  },
  "disk_io": {
    "read_bytes": 1024000,
    "write_bytes": 512000,
    "read_speed": 102400,
    "write_speed": 51200
  }
}
```

### REST API

#### 获取历史数据

```
GET /api/history?metric=cpu&duration=3600
```

| 参数 | 类型 | 描述 |
|------|------|------|
| metric | string | 指标类型: `cpu`, `memory`, `disk_read`, `disk_write` |
| duration | int | 时间范围(秒)，默认 3600 (1小时) |

**响应:**
```json
{
  "metric": "cpu",
  "duration": 3600,
  "data": [
    {"timestamp": 1700000000, "value": 45.5},
    {"timestamp": 1700000001, "value": 46.0}
  ]
}
```

#### 获取服务状态

```
GET /api/status
```

**响应:**
```json
{
  "uptime": 3600,
  "data_points": 1800,
  "server_time": 1700000000
}
```

## 🖥️ 界面预览

<p align="center">
  <img src="https://raw.githubusercontent.com/sysmon/linux-system-monitor/main/docs/screenshot.png" alt="SysMon Screenshot" width="100%">
</p>

## 🏗️ 技术架构

```
┌─────────────────────────────────────────────────────────────┐
│                      前端 (Browser)                          │
│  ┌─────────────┐  ┌─────────────┐  ┌─────────────┐        │
│  │ CPU 图表    │  │ 内存图表    │  │ 磁盘IO图表  │        │
│  └─────────────┘  └─────────────┘  └─────────────┘        │
│                          │                                  │
│                    WebSocket 连接                           │
└─────────────────────────────────────────────────────────────┘
                           │
                           ▼
┌─────────────────────────────────────────────────────────────┐
│                    后端 (Rust Server)                        │
│  ┌─────────────────────────────────────────────────────┐   │
│  │              Actix-web + Tokio                      │   │
│  └─────────────────────────────────────────────────────┘   │
│                          │                                  │
│  ┌─────────────────────────────────────────────────────┐   │
│  │           sysinfo crate 收集系统指标                 │   │
│  └─────────────────────────────────────────────────────┘   │
└─────────────────────────────────────────────────────────────┘
```

## 📁 项目结构

```
sysmon/
├── Cargo.toml           # Rust 项目配置
├── src/
│   └── main.rs          # 主程序 (后端服务)
├── frontend/
│   └── index.html       # 前端界面 (单文件)
├── setup.sh             # 一键安装脚本
├── SPEC.md              # 技术规格文档
└── README.md            # 本文件
```

## 🔧 配置

环境变量:

| 变量 | 默认值 | 描述 |
|------|--------|------|
| `RUST_LOG` | `info` | 日志级别: `error`, `warn`, `info`, `debug`, `trace` |
| `SYSMON_PORT` | `8080` | 服务端口 |

启动示例:
```bash
RUST_LOG=debug ./target/release/sysmon
```

## 📊 性能基准

| 指标 | 数值 |
|------|------|
| 内存占用 | < 50 MB |
| CPU 占用 | < 1% |
| WebSocket 延迟 | < 10 ms |
| 数据更新频率 | 1 Hz |
| 最大历史数据 | 3600 条 |

## 🐛 故障排除

### 编译失败

确保已安装正确版本的 Rust:
```bash
rustc --version  # 需要 >= 1.70
cargo --version
```

### 服务无法启动

检查端口占用:
```bash
lsof -i :8080
netstat -tlnp | grep 8080
```

### 无法获取磁盘 IO

确保有足够的权限读取 `/proc/diskstats`:
```bash
cat /proc/diskstats
```

## 🤝 贡献

欢迎提交 Issue 和 Pull Request！

1. Fork 本项目
2. 创建特性分支 (`git checkout -b feature/amazing-feature`)
3. 提交更改 (`git commit -m 'Add amazing feature'`)
4. 推送到分支 (`git push origin feature/amazing-feature`)
5. 创建 Pull Request

## 📄 许可证

本项目采用 MIT 许可证 - 详见 [LICENSE](LICENSE) 文件

## 🙏 致谢

- [Rust](https://www.rust-lang.org/) - 系统编程语言
- [Actix-web](https://actix.rs/) - 高性能 Web 框架
- [sysinfo](https://docs.rs/sysinfo/) - 系统信息库
- [ECharts](https://echarts.apache.org/) - 数据可视化库

---

<p align="center">
  <strong>如果这个项目对你有帮助，请给一个 ⭐️</strong>
</p>
