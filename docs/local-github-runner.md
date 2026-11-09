# 本地 GitHub Actions Runner（WSL2）

> 目标：在学校 Laptop 的 WSL2 Ubuntu 24.04 中重建 `jxu-laptop-wsl`，标签 `jxu-release`。
> **定位：fallback**。默认 `RELEASE_SELF_HOSTED=false` 走 GitHub 托管 runner；只有 Actions 分钟数耗尽时才置 `true` 切到本机。
> 2026-11-09 已在本机（`LAPTOP-9GGN3PJU`）按本文件重建并跑通 dry-run（run 42620964828）。
> 旧机器配置速记在 `docs/agents/build-and-run.md` §84；本文件是可复制的重建步骤。
> **不要把 token、`.runner`、`.credentials`、keystore 或密码写进仓库。**

## 0. 拓扑与开关

```text
Windows host（Clash/FlClash 代理 127.0.0.1:7890）
  └─ WSL2 NAT 网络（mirrored 在本机不可用，见 §1）
       └─ 网关 172.x.x.1，写入 /etc/hosts 作为 winhost
            └─ Ubuntu 24.04（发行版名 jxu-runner，root，systemd）
                 └─ /opt/actions-runner（systemd 服务 jxu-actions-runner）
                      └─ GitHub Actions self-hosted runner
                           name: jxu-laptop-wsl
                           labels: self-hosted, Linux, X64, jxu-release
```

`.github/workflows/release-to-public-github.yml` 的选择逻辑：

- 仓库变量 `RELEASE_SELF_HOSTED=true` → `runs-on: ["self-hosted","jxu-release"]`
- 变量不存在或为 `false` → `runs-on: ubuntu-latest`

**默认保持 `false`**。runner 在线且 dry-run 通过后才允许临时置 `true`，跑完立刻置回 `false`。

## 1. Windows 侧前置

需要 Windows 11 22H2+、WSL2、可用的本地代理（默认 `127.0.0.1:7890`）。

`%USERPROFILE%\.wslconfig`（本机实测配置）：

```ini
[wsl2]
networkingMode=NAT
autoProxy=true
memory=12GB
processors=8
swap=8GB

[experimental]
autoMemoryReclaim=gradual
```

**本机 mirrored 不可用**：非管理员 + Tailscale/FlClash TUN 环境下，`networkingMode=mirrored` 启动报
`CreateInstance/CreateVM/ConfigureNetworking/0x8007054f`，随后回退成 `networkingMode None`（完全没有网络）。
所以本机固定用 NAT，代理指向 WSL 的默认网关（Windows 宿主）。

改完执行：

```powershell
wsl --shutdown
wsl --version
```

### 1.1 NAT 模式下的代理脚本（本机方案）

NAT 下 `127.0.0.1` 是 WSL 自己，必须用宿主网关地址。`/usr/local/bin/jxu-net.sh` 每次开机把网关写成
`/etc/hosts` 里的 `winhost`，并同步 shell 代理与 runner `.env`：

```bash
#!/bin/bash
set -u
gw="$(ip route | awk '/^default/ {print $3; exit}')"
[ -n "${gw:-}" ] || exit 0
if grep -q ' winhost$' /etc/hosts; then
  sed -i "s/^.* winhost$/ ${gw} winhost/" /etc/hosts
else
  echo "${gw} winhost" >> /etc/hosts
fi
cat > /etc/profile.d/jxu-proxy.sh <<EOF
export HTTP_PROXY=http://winhost:7890
export HTTPS_PROXY=http://winhost:7890
export http_proxy=http://winhost:7890
export https_proxy=http://winhost:7890
export NO_PROXY=localhost,127.0.0.1,::1,*.aliyun.com
export no_proxy=localhost,127.0.0.1,::1,*.aliyun.com
EOF
if [ -f /opt/actions-runner/.env ]; then
  sed -i -E 's#^(HTTP_PROXY|HTTPS_PROXY|http_proxy|https_proxy)=.*#\1=http://winhost:7890#' /opt/actions-runner/.env
fi
```

`chmod +x /usr/local/bin/jxu-net.sh`，并让它在开机时执行（systemd 见 §7，同一份 `[boot]` 段）：

```ini
# /etc/wsl.conf
[boot]
systemd=true
command=/usr/local/bin/jxu-net.sh

[user]
default=root
```

> `systemd=true` **必须写在 `[boot]` 段内**；写到文件首行会报 `Unknown key 'systemd'` 且不生效。

apt 也走代理（`/etc/apt/apt.conf.d/99jxu-proxy`），并把源换成阿里云 HTTPS 镜像（备份 `ubuntu.sources.bak`）：

```text
Acquire::http::Proxy "http://winhost:7890";
Acquire::https::Proxy "http://winhost:7890";
```

验证：`curl -s -o /dev/null -w '%{http_code}\n' https://api.github.com` 应返回 `200`。

## 2. 创建独立 WSL 发行版

推荐全新 Ubuntu 24.04，不沿用旧机器的 `jxu-runner` 根文件系统。

```powershell
wsl --install -d Ubuntu-24.04
wsl --export Ubuntu-24.04 C:\WSL\ubuntu-24.04.tar
wsl --import jxu-runner C:\WSL\jxu-runner C:\WSL\ubuntu-24.04.tar --version 2
```

如果已经有一个干净的 `Ubuntu-24.04`，只执行 `export` + `import` 即可。导入后默认用户是 root：

```powershell
wsl -d jxu-runner -u root
```

确认网络和代理：

```bash
curl -I https://github.com
curl -I https://dl.google.com
```

## 3. 基础工具

在 `jxu-runner` 内以 root 执行：

```bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install -y \
  git jq zip unzip curl wget ca-certificates \
  openjdk-17-jdk-headless python3 python3-pip build-essential

# GitHub CLI（官方源；Ubuntu 自带的 gh 也能用，但版本较旧）
mkdir -p -m 755 /etc/apt/keyrings
curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
  -o /etc/apt/keyrings/githubcli-archive-keyring.gpg
chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
  > /etc/apt/sources.list.d/github-cli.list
apt-get update
apt-get install -y gh

# PowerShell 7（release workflow 的 sync_shuati_pwa.ps1 需要 pwsh）
curl -fsSL https://packages.microsoft.com/config/ubuntu/24.04/packages-microsoft-prod.deb \
  -o /tmp/packages-microsoft-prod.deb
dpkg -i /tmp/packages-microsoft-prod.deb
apt-get update
apt-get install -y powershell

# AWS CLI v2（R2 上传步骤需要）
curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o /tmp/awscliv2.zip
unzip -q /tmp/awscliv2.zip -d /tmp
/tmp/aws/install --update

git config --global safe.directory '*'
```

ARM64 Laptop 把 AWS CLI 的 URL 换成 `awscli-exe-linux-aarch64.zip`，runner 包也相应换成 `linux-arm64`。

检查：

```bash
java -version
gh --version
pwsh -v
aws --version
```

## 4. Android SDK

```bash
set -euo pipefail
export ANDROID_SDK_ROOT=/opt/android-sdk
export ANDROID_HOME=/opt/android-sdk
mkdir -p "${ANDROID_SDK_ROOT}/cmdline-tools"

curl -fsSL https://dl.google.com/android/repository/commandlinetools-linux-14742923_latest.zip \
  -o /tmp/cmdline-tools.zip
rm -rf /tmp/cmdline-tools
unzip -q /tmp/cmdline-tools.zip -d /tmp
mv /tmp/cmdline-tools "${ANDROID_SDK_ROOT}/cmdline-tools/latest"

yes | "${ANDROID_SDK_ROOT}/cmdline-tools/latest/bin/sdkmanager" --licenses >/dev/null 2>&1 || true
"${ANDROID_SDK_ROOT}/cmdline-tools/latest/bin/sdkmanager" \
  "platform-tools" \
  "platforms;android-36" \
  "build-tools;36.0.0" \
  "ndk;28.2.13676358" \
  "cmake;3.22.1"
```

版本依据：

- Flutter 3.47.2 的 `compileSdkVersion` / `targetSdkVersion` 为 36。
- Flutter 3.47.2 的 `ndkVersion` 为 `28.2.13676358`。
- release workflow 用 `build-tools` 里的 `apksigner` 验签。

检查：

```bash
ls /opt/android-sdk/build-tools
ls /opt/android-sdk/platforms
ls /opt/android-sdk/ndk
```

## 5. 安装并注册 runner

先让 WSL 里的 `gh` 有权限（需要 repo admin 才能取 registration token）：

```bash
gh auth status || gh auth login --web --git-protocol https
```

如果 WSL 打不开浏览器，可以复用 Windows 已登录的 gh token，但不要把 token 打印到屏幕或写进仓库：

```bash
gh auth login --with-token < <(powershell.exe -NoProfile -Command "gh auth token" | tr -d '\r')
```

安装固定版本的 runner（GitHub 会自动更新；升级时改版本号即可）：

```bash
set -euo pipefail
RUNNER_VERSION=2.338.2
mkdir -p /opt/actions-runner
cd /opt/actions-runner

curl -fsSL -o runner.tar.gz \
  "https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz"
tar xzf runner.tar.gz
rm runner.tar.gz

TOKEN="$(gh api -X POST repos/FHfanshu/JXU-CampusHub/actions/runners/registration-token --jq .token)"
./config.sh \
  --url https://github.com/FHfanshu/JXU-CampusHub \
  --token "${TOKEN}" \
  --name jxu-laptop-wsl \
  --labels jxu-release \
  --work _work \
  --unattended \
  --replace
unset TOKEN
```

说明：

- `--labels jxu-release` 会保留 GitHub 自动加的 `self-hosted` / `Linux` / `X64`，workflow 匹配的是 `self-hosted` + `jxu-release`。
- registration token 约 1 小时过期；失败就重新取。
- 旧机器同名 runner 用 `--replace`；不同名会并存，确认旧 runner 已离线后再删。

## 6. Runner 环境与 Gradle

runner 会读取 `/opt/actions-runner/.env`。写入：

```bash
cat > /opt/actions-runner/.env <<'EOF'
LANG=C.UTF-8
ANDROID_SDK_ROOT=/opt/android-sdk
ANDROID_HOME=/opt/android-sdk
JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
HTTP_PROXY=http://winhost:7890
HTTPS_PROXY=http://winhost:7890
http_proxy=http://winhost:7890
https_proxy=http://winhost:7890
NO_PROXY=localhost,127.0.0.1,::1,*.aliyun.com
no_proxy=localhost,127.0.0.1,::1,*.aliyun.com
EOF
chmod 600 /opt/actions-runner/.env
```

Gradle 代理与重试：

```bash
mkdir -p /root/.gradle/init.d
cat > /root/.gradle/gradle.properties <<'EOF'
systemProp.http.proxyHost=winhost
systemProp.http.proxyPort=7890
systemProp.https.proxyHost=winhost
systemProp.https.proxyPort=7890
systemProp.http.nonProxyHosts=localhost|127.0.0.1|*.aliyun.com
systemProp.https.nonProxyHosts=localhost|127.0.0.1|*.aliyun.com
org.gradle.internal.repository.max.retries=10
org.gradle.internal.repository.initial.backoff=1000
org.gradle.internal.http.connectionTimeout=60000
org.gradle.internal.http.socketTimeout=120000
org.gradle.jvmargs=-Xmx4g -Dfile.encoding=UTF-8
EOF
```

阿里云 Maven 镜像（避免代理并发下载时 TLS 握手被中断；只放 runner 本机，不进仓库）：

```bash
cat > /root/.gradle/init.d/mirror.gradle <<'EOF'
// jxu-runner 专用：Google / Maven Central / Gradle 插件门户走阿里云镜像。
// 只放在 runner 的 /root/.gradle/init.d/，不进仓库。
def mirrors = [
    'https://dl.google.com/dl/android/maven2': 'https://maven.aliyun.com/repository/google',
    'https://maven.google.com'               : 'https://maven.aliyun.com/repository/google',
    'https://repo.maven.apache.org/maven2'   : 'https://maven.aliyun.com/repository/central',
    'https://repo1.maven.org/maven2'         : 'https://maven.aliyun.com/repository/central',
    'https://plugins.gradle.org/m2'          : 'https://maven.aliyun.com/repository/gradle-plugin',
]

def remap = { RepositoryHandler repos ->
    repos.withType(MavenArtifactRepository).configureEach { repo ->
        def key = repo.url.toString().replaceAll('/+$', '')
        def target = mirrors[key]
        if (target != null) {
            repo.url = target
        }
    }
}

beforeSettings { settings ->
    remap(settings.pluginManagement.repositories)
    remap(settings.dependencyResolutionManagement.repositories)
}

allprojects {
    buildscript { remap(repositories) }
    remap(repositories)
}
EOF
```

### 6.1 npm（PWA 构建）

release workflow 的 `tools/sync_shuati_pwa.ps1` 会跑 `npm ci`；经代理直连官方 registry 会 `ECONNRESET`（本机第一次 dry-run 就挂在这一步）。runner 上固定用 npmmirror + 重试（只在本机，不进仓库）：

```bash
cat > /root/.npmrc <<'EOF'
registry=https://registry.npmmirror.com/
fetch-retries=6
fetch-retry-factor=2
fetch-retry-mintimeout=10000
fetch-retry-maxtimeout=120000
fetch-timeout=600000
maxsockets=4
strict-ssl=true
EOF
npm config get registry   # https://registry.npmmirror.com/
```

## 7. 启动 runner

前台运行（推荐先这样验证；WSL 空闲会停，终端要留着）：

```bash
cd /opt/actions-runner
RUNNER_ALLOW_RUNASROOT=1 ./run.sh
```

看到 `Listening for Jobs` 即在线。另开一个终端检查：

```bash
gh api repos/FHfanshu/JXU-CampusHub/actions/runners \
  --jq '.runners[] | {name,status,busy,labels:[.labels[].name]}'
```

期望：`status=online`、`busy=false`，labels 含 `self-hosted`、`Linux`、`X64`、`jxu-release`。

### 7.1 常驻（本机方案：systemd + Windows 计划任务）

WSL 在最后一个客户端断开后会回收发行版，前台 `./run.sh` 会被一起杀掉。用两层保活：

1）systemd 服务 `/etc/systemd/system/jxu-actions-runner.service`：

```ini
[Unit]
Description=GitHub Actions Runner (JXU laptop, WSL distro jxu-runner)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=root
WorkingDirectory=/opt/actions-runner
Environment=HOME=/root
Environment=RUNNER_ALLOW_RUNASROOT=1
ExecStartPre=/usr/local/bin/jxu-net.sh
ExecStart=/opt/actions-runner/run.sh
Restart=always
RestartSec=10
KillMode=process
TimeoutStopSec=60

[Install]
WantedBy=multi-user.target
```

```bash
systemctl daemon-reload
systemctl enable --now jxu-actions-runner.service
systemctl status jxu-actions-runner.service --no-pager
```

2）Windows 计划任务 `JXU Actions Runner`（登录时启动，保持一个 WSL 客户端常驻，防止发行版被回收）：

```powershell
$action = New-ScheduledTaskAction -Execute "C:\Windows\System32\wsl.exe" -Argument '-d jxu-runner -u root -- bash -c "systemctl start jxu-actions-runner; exec sleep infinity"'
$trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERNAME"
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName "JXU Actions Runner" -Action $action -Trigger $trigger -Settings $settings -Force
Start-ScheduledTask -TaskName "JXU Actions Runner"
```

代价是常驻内存（runner 空闲约 100 MB，在 WSL 12 GB 上限内）；不用时 `Stop-ScheduledTask -TaskName "JXU Actions Runner"` 再 `wsl --terminate jxu-runner`。

## 8. 验证与切换

先不要改仓库变量，直接跑 release dry-run（会真实构建，但不发布）。注意这一步要临时把变量置 `true` 才会选中本机 runner，**验证完必须置回 `false`**（fallback 策略）：

```bash
gh variable set RELEASE_SELF_HOSTED --body true
gh workflow run release-to-public-github.yml \
  -f tag=v0.11.9 \
  -f dry_run=true
gh run list --workflow=release-to-public-github.yml --limit 3
gh run watch <run-id>
```

成功判据：

- job 的 runner 显示 `jxu-laptop-wsl` / `jxu-release`，不是 `ubuntu-latest`。
- Flutter、PWA、split APK、`apksigner` 验签、R8/ORT 检查全部通过。
- dry-run 不创建公开 release；日志里能看到 APK 产物。

2026-11-09 本机实测（可作基线）：run
`https://github.com/FHfanshu/JXU-CampusHub/actions/runs/42620964828`，tag `v0.11.9`、`dry_run=true`，
全部构建与校验步骤通过，发布类步骤按预期 skipped。首次尝试（run 42616494527）挂在 PWA 的 `npm ci`
（`ECONNRESET`），按 §6.1 换 npmmirror 后通过。

失败时：

```bash
gh run view <run-id> --log-failed
```

回退：

```bash
gh variable set RELEASE_SELF_HOSTED --body false
```

变量为 `false` 时 release 立即回到 `ubuntu-latest`，不需要改代码。

## 9. 安全与清理

- **私有仓库专用**：runner 会接触 release secrets（签名密钥、R2、公开仓库 token）。不要把 runner 接到公开仓库，也不要让不可信 PR 在 self-hosted runner 上跑。
- **不要提交** `.runner`、`.credentials`、`_work/`、`/opt/actions-runner/.env`、keystore、token。
- release workflow 已有 `Remove decoded keystore` 步骤；不要删除。
- 迁移/弃用旧 runner：

```bash
# 在旧 runner 目录执行
./config.sh remove --token "$(gh api -X POST repos/FHfanshu/JXU-CampusHub/actions/runners/remove-token --jq .token)"
```

也可以在 GitHub → Settings → Actions → Runners 里删除离线 runner。

## 10. 常见故障

| 现象 | 处理 |
|---|---|
| `networkingMode=mirrored` 启动报 `0x8007054f` | 本机已知问题（非管理员 + Tailscale/TUN）；改回 `NAT`，用 §1.1 的 `winhost` 网关代理 |
| `curl https://github.com` 超时 | NAT 下不能用 `127.0.0.1:7890`；确认 `/etc/hosts` 有 `winhost` 且指向默认网关，Windows 代理在监听 7890 |
| `detected dubious ownership` | `git config --global safe.directory '*'` |
| Gradle 下载 TLS 握手失败 | 确认 `mirror.gradle` 生效；`nonProxyHosts` 含 `*.aliyun.com`；重试 |
| `apksigner` not found | 安装 `build-tools;36.0.0`；确认 `ANDROID_SDK_ROOT` |
| `npm ci` 报 `ECONNRESET` | 按 §6.1 配 `/root/.npmrc`（npmmirror + 重试） |
| runner 显示 offline | WSL 发行版被回收：确认计划任务 `JXU Actions Runner` 在跑、`systemctl is-active jxu-actions-runner`；`systemctl restart` 后重连 |
| 日志 `A session for this runner already exists` / `Conflict` | 上次进程被强杀留下会话：等几分钟；仍冲突就 `gh api -X DELETE .../actions/runners/<id>`，`rm -f .runner .credentials .credentials_rsaparams` 后重新 `config.sh --token` |
| `config.sh` 报 `Must not run with sudo` | `export RUNNER_ALLOW_RUNASROOT=1` |
| `config.sh` 报 `Invalid configuration provided for token` | 漏了 `--token "$TOKEN"`，或 token 已过期（1 小时） |
| `config.sh` 报 `already configured` | 先 `rm -f .runner .credentials .credentials_rsaparams` |
| `/etc/wsl.conf` 报 `Unknown key 'systemd'` | `systemd=true` 必须写在 `[boot]` 段内 |
| registration token 失效 | 重新 `gh api .../registration-token`，再 `config.sh` |
| 磁盘不足 | Android SDK + Gradle + Flutter 约需 25–30 GB；`df -h` 检查 |
| `flutter pub get` 报 SDK 权限 | `git config --global safe.directory '*'`；不要把 Flutter 装在 `/mnt/c` 的受限目录 |
