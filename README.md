# Orca Headless Server Docker

通用、极简、非 Root 运行的 [Orca](https://github.com/stablyai/orca) 纯服务端 Docker 打包仓库。

## 设计原则

- **纯官方服务端包**：基于 `stablyai/orca` 官方 Release 发布的 `orca-server-linux-{x64,arm64}.tar.gz`（内置 `orcad` 运行时与 `orca-ide` CLI）构建并做 SHA256 校验，不包含 Electron、GTK、X11、Xvfb 或平台专属模板脚本，也不修改 Orca 源码。
- **通用运行依赖与最小化镜像**：基于 `debian:12-slim`，预装 `git`、`gh`（GitHub CLI）、`Node.js 22 LTS`（`node`/`npm`/`npx`）、`python3`、`uv`/`uvx`、`curl`、`jq`、`openssh-client`、`tini`、`tzdata`，并提供 `bubblewrap`（`bwrap`）供 Codex 的 Linux 沙箱使用。**不预装** `Codex`、`agy` 等特定 Agent CLI。
- **按需自动初始化持久化 Agent CLI**：默认不安装额外 Agent；设置 `INSTALL_AGENTS=codex,agy` 后，容器首次启动会自动通过官方独立安装包将其装入持久化 `/home/orca/.local/bin`（幂等跳过已存在 CLI、默认不自动更新，失败会记录日志并反映到健康检查）。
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

如需注入敏感的 API Key 或 Token，请在服务器部署目录单独创建本地 `secret.env`（`chmod 600 secret.env`），并在 `compose.yml` 中通过 `env_file` 挂载，切勿提交到仓库或打进镜像：

```yaml
env_file:
  - path: ./secret.env
    required: false
```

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
| `INSTALL_AGENTS` | *(空)* | 首次启动自动安装的独立 Agent CLI 列表（逗号分隔，支持 `codex`、`agy`）；已存在则幂等跳过 |
| `INSTALL_AGENTS_STRICT` | `false` | 设为 `true` 时若 `INSTALL_AGENTS` 初始化失败则中止容器启动（默认启动 Orca 并将健康检查标为 `unhealthy`） |
| `ORCA_PAIRING_ADDRESS` | *(空)* | 写入配对链接的客户端连接地址（反代场景填写 `wss://你的域名`） |
| `ORCA_BIND` | `0.0.0.0` | 容器内 `orca-ide serve` 监听地址 |
| `ORCA_PORT` | `6768` | 容器内 `orca-ide serve` 监听端口 |
| `ORCA_MOBILE_PAIRING` | `false` | 设为 `true` 时启动附加 `--mobile-pairing` |
| `ORCA_ALLOW_PUBLIC` | `false` | 设为 `true` 时启动附加 `--allow-public` |
| `ORCA_REFUSE_PUBLIC` | `false` | 设为 `true` 时启动附加 `--refuse-public`（强制拒绝公网直连） |
| `ORCA_EXTRA_ARGS` | *(空)* | 额外传递给 `orca-ide serve` 的 CLI 参数 |
| `ORCA_EXTRA_PATHS` | *(空)* | 额外注入到 `PATH` 的自定义工具目录（冒号或空格分隔）；在 `orca-ide serve`、子终端与登录 shell（`sh -lc` / `bash -lc`）中自动生效，无需手写覆盖整条 `PATH` |
| `ORCA_USER_DATA_PATH` | `/home/orca/.config/orca` | Orca 持久化状态目录（密钥、配对设备、Bots 等） |
| `ORCA_INSTANCE_ID` | *(空)* | 可选实例 ID；**切勿每次重启随机变更**，否则会重置身份并使已配对设备失效 |

> [!IMPORTANT]
> 如需追加宿主机额外挂载的工具目录，优先使用 `ORCA_EXTRA_PATHS`（例如 `/opt/custom/bin`），容器会在启动入口与登录 shell 中自动合并到 `PATH`。如果仍选择直接覆写 `PATH`，请务必保留 `/home/orca/.local/bin`、`/home/orca/.npm-global/bin` 和 `/opt/orca-server/bin`。

---

## Agent CLI 自动初始化、授权与持久化

容器默认将 `/home/orca/.local/bin` 与 `/home/orca/.npm-global/bin` 纳入 `PATH`，并把 `NPM_CONFIG_PREFIX` 设为 `/home/orca/.npm-global`、`NPM_CONFIG_CACHE` 设为 `/home/orca/.cache/npm`。

在 `.env` 中配置 `INSTALL_AGENTS=codex,agy` 后启动容器即可自动完成初始化（无需手动进入容器安装）：

- **官方独立二进制**：`codex` 通过 `https://chatgpt.com/codex/install.sh` 安装，`agy` 通过 `https://antigravity.google/cli/install.sh` 安装，均落在持久化挂载的 `/home/orca/.local/bin`。
- **幂等且不自动更新**：启动时只要检测到对应命令已存在于 `PATH` 中即跳过下载；后续 CLI 升级与账号授权均在 Orca 内（或通过 `docker exec -it`）按需完成。
- **失败反馈**：若某个 CLI 安装失败，容器日志会输出明确错误并写入 `${ORCA_USER_DATA_PATH}/.agent-init-status`，`healthcheck.sh` 会将容器标为 `unhealthy`（如需安装失败直接阻止启动，可设置 `INSTALL_AGENTS_STRICT=true`）。

启动完成后按需进行一次交互式登录即可，所有凭证均保存在宿主机挂载的 `ORCA_HOME_DIR` 中（如 `~/.codex`、`~/.gemini`、`~/.config/gh`、`~/.npm-global`、`~/.local/share/uv`）：

```bash
docker exec -it orca gh auth login
docker exec -it orca codex login --device-auth
docker exec -it orca agy
```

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

## Orca 服务端自动更新

Linux amd64 镜像默认以 `orca-ide serve --supervise` 启动。已有部署拉取新镜像并重建一次容器即可，无需修改 Compose 或 `.env`。Orca 默认下载稳定版，等服务空闲后重启。更新保存在 `ORCA_USER_DATA_PATH` 下的 `.orca-remote/`，重建时请保留原有的 `/home/orca` 挂载。Linux arm64 仍通过更换镜像升级。详见 [Orca 官方说明](https://github.com/stablyai/orca/blob/v1.4.329/docs/site/content/docs/remote-servers.mdx#L231-L236)。

运行 `docker exec orca orca-ide status --environment local --json`，查看 `result.runtime.appVersion` 和 `result.runtime.remoteUpdateSupport`。支持自动更新时会显示 `installMode: supervised-headless-serve` 和 `automatic: true`。可在桌面端 Settings → General → Updates 中查看该服务器的更新设置。

## 镜像构建与更新（GitHub Actions + GHCR + WUD）

1. **自动构建**：[`.github/workflows/build.yml`](.github/workflows/build.yml) 定时检查（每 6 小时） `stablyai/orca` 最新 Release，仅当 GHCR 尚无对应版本 Tag 时才触发构建：
   - 拉取官方 `orca-server-sha256sums.txt` 校验 `x64` 与 `arm64` 安装包；
   - 构建 `linux/amd64` 镜像并执行 `scripts/smoke-test.sh`（版本校验、通用依赖检查、非 Root UID 与 `PATH` 保留检查、`INSTALL_AGENTS` 失败反馈与幂等跳过、真实 `codex,agy` 安装及容器重建持久化验证、`orca-ide pair` 实测与优雅退出）；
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
