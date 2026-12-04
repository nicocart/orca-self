# Orca Headless Server Docker

通用、极简、非 Root 运行的 [Orca](https://github.com/stablyai/orca) 纯服务端 Docker 打包仓库。

## 设计原则

- **纯官方服务端包**：基于 `stablyai/orca` 官方 Release 发布的 `orca-server-linux-{x64,arm64}.tar.gz`（内置 `orcad` 运行时与 `orca-ide` CLI）构建并做 SHA256 校验，不包含 Electron、GTK、X11、Xvfb 或平台专属模板脚本，也不修改 Orca 源码。
- **通用运行依赖与最小化镜像**：基于 `debian:12-slim`，预装 `git`、`gh`（GitHub CLI）、`python3`、`uv`/`uvx`、`curl`、`jq`、`openssh-client`、`tini`、`tzdata` 作为 Agent 通用基础依赖；**不预装** `Node.js`、`npm`、`Codex`、`agy` 或其他特定 Agent CLI。
- **持久化 Home 管理 Agent CLI**：默认将 `/home/orca/.local/bin` 纳入 `PATH` 并在启动时自动创建，Codex、agy 等官方独立二进制安装到宿主机挂载的持久化 Home，容器重建或更新不丢失。
- **最小权限与配置解耦**：默认以 `UID 1000 / GID 1000`（`orca`）非 Root 运行，兼容 `cap_drop: [ALL]` 与 `no-new-privileges: true`；镜像内不写入任何个人域名、服务器路径、API Key 或 OAuth 凭证。
- **平滑迁移**：所有运行时状态、设备配对密钥、工具授权配置与工作区均持久化在宿主机目录，未来官方发布 Docker 镜像时可直接保留数据切换。

> [!NOTE]
> 官方纯服务端包（`orca-server-linux-*.tar.gz`）不包含桌面版内置浏览器面板、语音听写和 Paired Web Client，适合通过 Windows / macOS 桌面端及手机端远程连接使用。

---

## 快速开始（服务器部署）

### 1. 准备部署目录与权限

在服务器上创建独立部署目录（与代码仓库分离），并预先调整挂载目录属主为容器运行用户（默认 `1000:1000`）：

```bash
mkdir -p /path/to/orca/home /path/to/orca/workspaces /path/to/orca/backups
chown -R 1000:1000 /path/to/orca/home /path/to/orca/workspaces
```

### 2. 配置 `compose.yml` 与 `.env`

将仓库中的 `compose.example.yml` 和 `.env.example` 复制到服务器部署目录并重命名：

```bash
cp compose.example.yml /path/to/orca/compose.yml
cp .env.example /path/to/orca/.env
```

按需编辑 `.env`（将 `ORCA_IMAGE` 改为你的 GHCR 镜像地址，将 `ORCA_PAIRING_ADDRESS` 改为你的实际访问地址，例如 `wss://orca.example.com`）。

> [!TIP]
> 建议将宿主机工作区以**相同绝对路径**挂载进容器（例如在 `compose.yml` 中配置 `/srv/workspaces:/srv/workspaces`），这样宿主机、容器和 Git worktree 中的路径可以保持一致。

### 3. 启动服务

```bash
cd /path/to/orca
docker compose up -d
docker compose logs -f orca
```

---

## 环境变量说明

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `ORCA_PAIRING_ADDRESS` | *(空)* | 写入配对链接的客户端连接地址（反代场景填写 `wss://你的域名`） |
| `ORCA_BIND` | `0.0.0.0` | 容器内 `orca-ide serve` 监听地址 |
| `ORCA_PORT` | `6768` | 容器内 `orca-ide serve` 监听端口 |
| `ORCA_MOBILE_PAIRING` | `false` | 设为 `true` 时启动附加 `--mobile-pairing` |
| `ORCA_ALLOW_PUBLIC` | `false` | 设为 `true` 时启动附加 `--allow-public` |
| `ORCA_REFUSE_PUBLIC` | `false` | 设为 `true` 时启动附加 `--refuse-public`（强制拒绝公网直连） |
| `ORCA_EXTRA_ARGS` | *(空)* | 额外传递给 `orca-ide serve` 的 CLI 参数 |
| `ORCA_USER_DATA_PATH` | `/home/orca/.config/orca` | Orca 持久化状态目录（密钥、配对设备、Bots 等） |
| `ORCA_INSTANCE_ID` | *(空)* | 可选实例 ID；**切勿每次重启随机变更**，否则会重置身份并使已配对设备失效 |

> [!IMPORTANT]
> 如果你在服务器 `compose.yml` 的 `environment` 中显式覆写了 `PATH`（例如追加自定义工具路径），请务必把 `/home/orca/.local/bin` 和 `/opt/orca-server/bin` 一并保留在 `PATH` 中；否则虽然容器启动入口 `entrypoint.sh` 会自动补全，但之后通过 `docker exec` 进入的交互终端或子命令可能读不到这两个目录。

---

## 持久化 Home 内安装 Agent CLI（Codex / agy）与认证

容器启动时会自动确保 `/home/orca/.local/bin` 存在并处于默认 `PATH` 最前方。建议将独立二进制 Agent CLI 安装到宿主机挂载的 `ORCA_HOME_DIR`（即容器内 `~/.local/bin`），并将所有登录凭证持久化在该目录下：

```bash
# 1. 安装 agy 官方独立 CLI（默认安装到 ~/.local/bin/agy）
docker exec -it orca bash -c 'curl -fsSL https://antigravity.google/cli/install.sh | bash'

# 2. 安装 Codex 官方独立二进制到 ~/.local/bin/codex（不依赖 Node.js/npm）
# 将官方发布的对应架构 Linux standalone 二进制放入 ~/.local/bin/codex 并 chmod +x

# 3. 认证与授权（均保存在挂载的持久化 Home 下，如 ~/.codex、~/.gemini、~/.config/gh）
docker exec -it orca gh auth login
docker exec -it orca agy --version
docker exec -it orca codex --version
```

`uv`/`uvx` 的缓存与工具目录（`~/.cache/uv`、`~/.local/share/uv`、`~/.local/bin`）同样位于持久化 Home 内，容器重建后无需重复配置。

---

## 反向代理配置（Nginx WSS 直连）

1. **DNS**：如果使用 Cloudflare，建议将对应子域名设为 **DNS Only（灰云）**，让客户端直连服务器线路，并仅开放防火墙 `443` 端口（`6768` 仅绑定在宿主机 `127.0.0.1`）。
2. **Nginx 反代片段**（启用 HTTPS 后添加到对应站点的 `server` 块中）：

```nginx
location / {
    proxy_pass http://127.0.0.1:6768;

    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";

    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;

    proxy_read_timeout 3600s;
    proxy_send_timeout 3600s;
    proxy_buffering off;
}
```

> [!WARNING]
> **安全提醒**：Orca 配对链接等同于容器内终端与工作区控制凭证，切勿泄露或在日志/群聊中公开分享；反代层如额外叠加 HTTP Basic/网页登录鉴权，需实测移动端 App 握手是否兼容。

---

## 配对、设备管理与常用运维命令

所有命令均无需重启运行中的 `orca` 容器，直接在宿主机通过 `docker exec` 执行：

```bash
# 生成桌面端配对链接（Settings -> Remote Orca Servers -> Add Server）
docker exec -it orca orca-ide pair --address wss://orca.example.com

# 生成手机端配对二维码与链接（Orca Mobile 扫码）
docker exec -it orca orca-ide pair --mobile --address wss://orca.example.com

# 查看当前已配对设备列表
docker exec -it orca orca-ide pair devices --environment local

# 吊销指定设备（立即断开会话）
docker exec -it orca orca-ide pair revoke <device-id> --environment local

# 登录 Orca Cloud（用于 Bots 访问 Slack/GitHub/Linear 等）
docker exec -it orca orca-ide auth login
docker exec -it orca orca-ide auth status

# 注册服务端托管 Agent 账号
docker exec -it orca orca-ide account add --agent claude
docker exec -it orca orca-ide account add --agent codex
docker exec -it orca orca-ide account list
```

---

## 自动构建与更新（GitHub Actions + GHCR + WUD）

1. **自动构建**：[`.github/workflows/build.yml`](.github/workflows/build.yml) 定时检查（每 6 小时） `stablyai/orca` 最新 Release，仅当 GHCR 尚无对应版本 Tag 时才触发构建：
   - 拉取官方 `orca-server-sha256sums.txt` 校验 `x64` 与 `arm64` 安装包；
   - 构建 `linux/amd64` 镜像并执行 `scripts/smoke-test.sh`（版本校验、通用依赖检查、非 Root UID 与 `PATH` 保留检查、`healthcheck`、`~/.local/bin` 持久化 CLI 重建验证、`orca-ide pair` 实测、优雅退出与重启持久化验证）；
   - 测试通过后构建并推送多架构镜像（`linux/amd64`, `linux/arm64`）到 `ghcr.io/<owner>/<repo>:<version>` 与 `:latest`。
2. **私有仓库拉取镜像**：若你的 GitHub 仓库或 GHCR 包设为私有，需先在服务器上执行 `docker login ghcr.io` 并为 WUD 配置对应拉取凭证。
3. **WUD 更新前建议**：`compose.example.yml` 默认带有 `wud.watch=true` 与 `wud.tag.include=^latest$` 标签。建议在正式重启容器更新前先检查是否存在运行中的 Agent/发送任务，并备份 `ORCA_HOME_DIR`（尤其是 `.config/orca`）。

---

## 未来迁移到官方 Docker 镜像

当 `stablyai/orca` 发布官方 Docker 镜像后：

1. 停止当前容器并完整备份宿主机 `ORCA_HOME_DIR`；
2. 保持宿主机域名、Nginx 反代配置与工作区目录不变；
3. 将 `compose.yml` 中的 `image` 替换为官方镜像，并按官方要求适配挂载路径、环境变量与运行用户 UID/GID；
4. 用备份副本验证 Bots、定时任务、配对设备及工作区恢复正常后正式切换（切勿让两个 Orca 实例同时挂载同一份状态目录）。

---

## 许可证

本仓库的 Docker 封装脚本与配置基于 [MIT License](LICENSE) 开源；镜像内运行的 Orca 服务端程序遵循上游 [stablyai/orca](https://github.com/stablyai/orca) 的许可协议。
