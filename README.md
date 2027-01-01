# openconnectctl

`openconnectctl` 是一个 Linux OpenConnect 控制脚本和可发布的 GitHub 仓库模板：

- GitHub Actions 在 Alpine/musl 环境中构建静态 OpenConnect 客户端和 ocserv 服务端；
- GitHub Release 长期保存 `x86_64`、`aarch64` 和 `armv7` 构建成果；
- 控制脚本从 Release API 拉取对应架构的客户端，校验 `SHA256SUMS` 后原子安装；
- 支持检测更新、升级、保留历史版本和回滚；
- 自动安装 systemd 服务、vpnc-script、IPv4 转发、防火墙规则和 NAT；
- 支持网关模式和旁路模式。

> 这是通用部署脚本，不是某个企业 VPN 的认证配置。MFA、SAML、浏览器认证、证书固定和厂商特定参数需要按 VPN 服务端要求配置。

## 仓库结构

```text
.
├── openconnectctl                 # Linux 控制脚本
├── packaging/build-static.sh      # Alpine/musl 静态构建 OpenConnect
├── packaging/build-ocserv-static.sh # Alpine/musl 静态构建 ocserv
├── packaging/                    # 打包相关文件
├── .github/workflows/build.yml   # main/PR 构建检查
├── .github/workflows/release.yml # 自动跟随上游版本构建并发布 Release
├── tests/syntax.sh              # CI shell 语法检查
├── VERSION
└── LICENSE
```

## 初始化并推送 GitHub 仓库

当前目录已经是可直接推送的仓库内容。环境若没有可用的 Git 元数据，请在你的正常开发机执行：

```bash
cd /root/openconnect
git init
git add .
git commit -m "Initial openconnectctl repository"
git branch -M main
git remote add origin git@github.com:OWNER/REPO.git
git push -u origin main
```

然后把部署命令中的 `OWNER/REPO` 换成真实仓库。不要提交 VPN 密码、GitHub Token 或企业内部地址。

## 通过 GitHub Actions 发布客户端和服务端

1. 创建 GitHub 仓库并推送本目录。
2. 控制脚本默认使用 `ixmu/openconnect`；如果你 fork 了仓库，部署后在配置文件中设置自己的 `GITHUB_REPO`。
3. 在 Actions 中手动运行 `release-static`。不填写版本时，工作流通过 GitLab 官方 Release API 获取 OpenConnect 和 ocserv 的最新版本；工作流每周自动检查一次。
4. 每个 Release 同时包含两个上游项目的静态包。Release 标签明确记录两个版本，例如：

   ```text
   openconnect-9.21-ocserv-1.6.1
   ```

   对应资产：

   ```text
   openconnect-9.21-linux-x86_64-musl.tar.xz
   openconnect-9.21-linux-aarch64-musl.tar.xz
   openconnect-9.21-linux-armv7-musl.tar.xz
   ocserv-1.6.1-linux-x86_64-musl.tar.xz
   ocserv-1.6.1-linux-aarch64-musl.tar.xz
   ocserv-1.6.1-linux-armv7-musl.tar.xz
   SHA256SUMS
   ```

   这样当 OpenConnect 或 ocserv 任一项目更新时，都能生成唯一的组合 Release，不会因为另一个项目版本没有变化而跳过发布。控制脚本会从组合 Release 中自动选择正确架构的 OpenConnect 资产，并继续支持旧的单项目 Release。

5. `force` 选项可以重新构建并替换同名 Release。压缩包版本仍分别跟随各自上游版本；控制脚本自身的版本由脚本顶部的 `VERSION` 管理（当前为 `0.2.3`；仓库根目录的 `VERSION` 与其保持一致）。

### ocserv 服务端包

`ocserv` 是 OpenConnect 协议的 Linux 服务端，与客户端包分开打包但在同一 Release 发布。服务端包包含：

- `/opt/ocserv/sbin/ocserv` 和 `ocserv-worker`；
- `/opt/ocserv/bin/occtl`、`ocpasswd`；
- `/opt/ocserv/libexec/ocserv-fw`；
- `/etc/ocserv/ocserv.conf.example` 和构建信息。

构建启用 LZ4、LZS compression、seccomp worker isolation、liboath OTP 和 systemd socket activation；PAM、RADIUS、GSSAPI、OIDC、libnl 等需要额外运行时服务的集成仍关闭。由于 Alpine 没有静态 `libsystemd`，构建脚本会提供只实现 ocserv 所需 `sd-daemon` 接口的静态兼容库，因此包内程序仍然是 fully static；使用 systemd socket activation 时仍由 systemd 负责传递监听 FD。安装 ocserv 仍需要你自行准备：

- `/dev/net/tun` 和 `CAP_NET_ADMIN`；
- TLS 服务器证书、私钥、CA，以及编辑后的 `ocserv.conf`；
- 防火墙、转发和 NAT 规则；
- systemd 服务或其他进程监管方式；
- 如果使用 LDAP/PAM/RADIUS/MFA 等认证，需要自行安装并配置相应运行时依赖。

示例安装和启动流程（请先审阅配置和证书路径）：

```bash
sudo mkdir -p /opt/ocserv /etc/ocserv
sudo tar -xJf ocserv-1.6.1-linux-x86_64-musl.tar.xz -C /
sudo cp /etc/ocserv/ocserv.conf.example /etc/ocserv/ocserv.conf
sudoedit /etc/ocserv/ocserv.conf
sudo /opt/ocserv/bin/ocpasswd -c /etc/ocserv/ocpasswd vpn-user
sudo /opt/ocserv/sbin/ocserv -c /etc/ocserv/ocserv.conf -f
```

上面的 `1.6.1` 和架构只是示例，实际应替换为 Release 中的版本和目标架构。静态编译只消除 ocserv 编译程序对共享库的依赖，不会替代内核 TUN、证书、网络和认证环境。


## 在 Linux 网关安装

默认仓库为 `ixmu/openconnect`；如果使用自己的 fork，请把下面命令中的仓库地址改成对应的 `OWNER/REPO`：

```bash
sudo install -D -m 0755 openconnectctl /usr/local/sbin/openconnectctl
sudo openconnectctl install
sudo openconnectctl init \
  --repo OWNER/REPO \
  --mode gateway \
  --server vpn.example.com \
  --user alice \
  --lan-if br0 \
  --lan-cidr 192.168.50.0/24 \
  --wan-if eth0
sudo openconnectctl install-client
sudo openconnectctl set-password
sudo openconnectctl check
sudo openconnectctl start
```

`install` 只安装系统依赖、控制脚本、systemd 服务和 sysctl 配置；`install-client` 才从 GitHub Release 下载静态客户端。客户端放在 `/opt/openconnectctl/clients/`，当前版本通过 `/usr/local/libexec/openconnectctl-client` 符号链接启用。

也可以直接从 GitHub 下载控制脚本：

```bash
sudo curl -fsSL https://raw.githubusercontent.com/OWNER/REPO/main/openconnectctl \
  -o /usr/local/sbin/openconnectctl
sudo chmod 0755 /usr/local/sbin/openconnectctl
```

### 从旧版本升级控制脚本（重要）

GitHub 上的文件更新不会自动替换已经安装在机器上的
`/usr/local/sbin/openconnectctl`。如果机器曾经运行过旧版
`set-password`，请先更新实际执行文件，再重新设置密码：

```bash
sudo curl -fsSL \
  https://raw.githubusercontent.com/ixmu/openconnect/main/openconnectctl \
  -o /usr/local/sbin/openconnectctl
sudo chmod 0755 /usr/local/sbin/openconnectctl
openconnectctl --version
grep -n -A8 'ensure_password_parent' /usr/local/sbin/openconnectctl
```

旧版 `set-password` 对已存在的密码父目录执行了
`install -d -m 0700`。当默认密码路径为
`/etc/openconnectctl.password` 时，这可能把 `/etc` 错误改成 `0700`，
从而阻止 `_apt`、cloud-init 等非 root 用户访问 `/etc/apt`。当前版本只在
父目录不存在时创建目录，不会修改已有目录的权限；密码文件仍会保存为
`root:root`、`0600`。

如果 `/etc` 已经被旧版本改成了 `0700`，先恢复目录权限：

```bash
sudo chmod 0755 /etc
sudo chmod 0755 /etc/apt /etc/apt/mirrors 2>/dev/null || true
```

然后检查实际状态：

```bash
sudo stat -c '%A %a %U:%G %n' \
  /etc /etc/apt /etc/apt/mirrors /etc/openconnectctl.password
```

预期 `/etc`、`/etc/apt` 和 `/etc/apt/mirrors` 至少可被其他用户遍历（通常为
`0755`），密码文件为 `0600`。若目录权限或 APT 配置仍异常，请先修复系统权限，
再运行 `openconnectctl install`；该命令会调用 `apt-get update`。

脚本需要 root 权限。系统仍需提供 `/dev/net/tun`、`iproute2`、CA 证书、systemd 和 nftables 或 iptables；“OpenConnect 静态编译”不等于整个 Linux 网络环境都静态化。

## 更新、检测和回滚

```bash
sudo openconnectctl check-update
sudo openconnectctl update
sudo openconnectctl update --version v9.21
sudo openconnectctl client-version
sudo openconnectctl rollback v0.1.0
```

更新流程：

1. 从 GitHub Releases API 获取 `latest` 或指定标签；
2. 按 `uname -m` 选择 `x86_64-musl`、`aarch64-musl` 或 `armv7-musl`；
3. 下载压缩包和 `SHA256SUMS`，拒绝校验不匹配的文件；
4. 解压到临时目录并检查 `bin/openconnect`、`bin/vpnc-script`；
5. 原子切换符号链接；
6. 如果服务正在运行则重启，失败时尝试切回原版本；
7. 最多保留当前版本和最近两个历史版本。

公开仓库匿名读取即可。私有仓库可以把只读 GitHub Token 放在 root-only 文件中，并在 `/etc/openconnectctl.conf` 设置：

```bash
GITHUB_TOKEN_FILE="/etc/openconnectctl.github-token"
```

不要把 Token、VPN 密码或企业地址凭据提交到仓库。第一版更新校验使用 HTTPS + SHA256；如果部署环境需要抗 Release 资产替换，建议再给 Release 增加 minisign/cosign 签名校验。

## 网关模式和旁路模式

### 网关模式：默认模式

```text
LAN 客户端 -> Linux OpenConnect 主机 -> tun0 -> 企业 VPN
```

Linux 主机是 LAN 客户端的默认网关，适合专用软路由、整网访问企业网和需要集中控制 DNS/防火墙的场景。对于 RouterOS 将选定目标网段的下一跳指向本机（例如 `10.0.0.4`）的部署，Linux 主机负责把这些转发流量送入 VPN 并执行 NAT，因此应使用网关模式。优点是客户端不需要逐台安装 OpenConnect；缺点是 Linux 主机成为单点，必须正确配置 LAN 的默认网关和 DNS。

如果启用：

```bash
sudoedit /etc/openconnectctl.conf
# KILL_SWITCH="yes"
```

VPN 断开时脚本会阻止 `LAN_CIDR -> WAN_IF` 的 IPv4 转发，避免 LAN 设备绕过 VPN 直连互联网。它也意味着 VPN 断开时整组 LAN 可能无法上网。

### 旁路模式：只让选定网段走 VPN

```bash
sudo openconnectctl init \
  --repo OWNER/REPO \
  --mode bypass \
  --server vpn.example.com \
  --lan-if br0 \
  --lan-cidr 192.168.50.0/24 \
  --targets '10.20.0.0/16 172.16.30.0/24'
```

旁路模式不会自动接管未经过 Linux 主机的流量。必须在主路由或客户端增加静态路由，让上述目标网段的下一跳指向 Linux 旁路主机；否则 NAT 和 VPN 路由不会生效。它适合只访问少数企业网段、不希望改变整网默认路由的场景，但排错和路由维护更复杂。

| 场景 | 建议 |
| --- | --- |
| 专用 VPN 网关、整网访问企业网 | **gateway** |
| 只有少数网段需要 VPN | **bypass** |
| 能修改客户端静态路由、不能改默认网关 | **bypass** |
| 需要断线防泄漏 | **gateway + `KILL_SWITCH=yes`** |
| VPN 服务端会下发大量 split routes | **gateway，先验证服务端路由和 DNS** |

当前防火墙和 NAT 主要针对 IPv4，`LAN_CIDR` 也必须填写 IPv4 CIDR。旁路目标可以填写 IPv6 CIDR，脚本会使用 `ip -6 route` 添加静态路由，但不会为 IPv6 自动配置转发、防火墙或 NAT66；不要把 IPv4 规则当成 IPv6 防泄漏方案。

## 配置和运维

配置文件是 root-owned、0600 的 shell 格式；脚本会拒绝组或其他用户可写的配置文件：

```bash
MODE="gateway"
VPN_SERVER="vpn.example.com"
VPN_USER="alice"
VPN_PASSWORD_FILE="/etc/openconnectctl.password"
VPN_PROTOCOL=""                 # anyconnect、gp、pulse、nc 等
VPN_INTERFACE="tun0"
LAN_IF="br0"
LAN_CIDR="192.168.50.0/24"
WAN_IF="eth0"
VPN_TARGETS="10.20.0.0/16"      # bypass 使用
FIREWALL_BACKEND="auto"          # auto、nft、iptables
KILL_SWITCH="no"
OPENCONNECT_EXTRA_ARGS=""        # 例如 --servercert pin-sha256:...
GITHUB_REPO="OWNER/REPO"
GITHUB_TOKEN_FILE=""
RELEASE_CHANNEL="latest"
```

常用命令：

```bash
sudo openconnectctl check
sudo openconnectctl start
sudo openconnectctl stop
sudo openconnectctl restart
sudo openconnectctl status
sudo openconnectctl logs 200
sudo openconnectctl firewall apply
sudo openconnectctl firewall disconnect
sudo openconnectctl routes apply
sudo openconnectctl routes clear
```

脚本只创建 `openconnectctl` 专用 nftables 表；iptables 规则使用 `openconnectctl` comment。`vpnc-script` 负责 OpenConnect 下发的地址、DNS 和路由，控制脚本再补充转发、NAT 和旁路目标路由。

## 故障排查和限制

- `GITHUB_REPO` 推荐写成 `owner/repository`；也兼容 `https://github.com/owner/repository`、SSH URL 和 `.git` 后缀。Release 必须包含当前架构资产和 `SHA256SUMS`。
- 如果旧版本脚本出现 `jq: Cannot index array with string "assets"`，请先重新安装最新控制脚本，再执行 `sudo openconnectctl install-client`。新版本会校验 GitHub API 响应，并兼容误请求 `/releases` 时返回的 Release 数组，同时给出明确的 API 错误。
- 客户端包会自动兼容 `bin/`、`sbin/`、`opt/openconnect/bin/`、`opt/openconnect/sbin/` 以及常见 `/usr`、`/usr/local` 前缀布局，最终统一从 `/usr/local/libexec/openconnectctl-client` 启用。这样可以兼容使用 `--prefix=/opt/openconnect` 产生的旧包。
- 认证成功但业务不可达时，检查企业 VPN 是否下发目标路由、DNS、MTU，以及企业侧是否有返回 LAN 的路由。NAT 只解决返回路径，不会自动解决 VPN ACL 或路由冲突。
- 检查 `journalctl -u openconnectctl.service`、`ip -brief link show type tun`、`ip route`、`nft list ruleset`。
- 不要把 WAN 接口误填成 LAN 接口；`LAN_CIDR` 必须覆盖实际客户端。
- VPN 使用 MFA/SAML/浏览器认证时，先留空 `VPN_PASSWORD_FILE`，前台执行 `sudo openconnectctl connect` 验证外部认证流程。
- 该仓库没有在真实 VPN、真实 systemd、nftables 或 GitHub Release 环境中完成端到端测试；推送后应先用测试网段验证断线、重连、升级和回滚。
