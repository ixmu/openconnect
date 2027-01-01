# openconnectctl

Linux OpenConnect 控制脚本，以及用于构建静态 OpenConnect/ocserv 的 GitHub Actions。

## 功能

- 构建 `x86_64`、`aarch64`、`armv7` 的 musl 静态包；
- 从 GitHub Release 下载、校验和原子切换 OpenConnect 客户端；
- 支持检测更新、升级、保留历史版本和回滚；
- 配置 systemd、TUN、IPv4 转发、防火墙和 NAT；
- 支持 `gateway` 网关模式和 `bypass` 旁路模式；
- ocserv 构建启用 LZ4、compression、seccomp、liboath 和 systemd socket activation。

> 不包含 VPN 账号、密码、证书或服务商专用认证配置。

## 快速安装

目标系统需要 systemd、root、`curl`、`tar`、`xz`、`iproute2`、`sha256sum` 和 nftables 或 iptables。`install` 会安装缺少的系统依赖。

```bash
curl -fsSL https://raw.githubusercontent.com/ixmu/openconnect/main/openconnectctl \
  -o /tmp/openconnectctl
sudo install -m 0755 /tmp/openconnectctl /usr/local/sbin/openconnectctl

sudo openconnectctl install
sudo openconnectctl init \
  --repo ixmu/openconnect \
  --mode gateway \
  --server vpn.example.com \
  --user vpn-user \
  --lan-if eth0 \
  --lan-cidr 10.0.0.0/24 \
  --wan-if eth0

sudo openconnectctl install-client
sudo openconnectctl set-password
sudo openconnectctl check
sudo openconnectctl start
```

客户端 Release 通过公开 GitHub API 获取，不需要额外 Token。

## 模式选择

### 网关模式（默认）

```text
LAN/RouterOS -> Linux 主机 -> tun0 -> VPN
```

适合整组客户端或指定源网段经由 Linux 主机访问 VPN。RouterOS 可以把目标流量的下一跳指向 Linux 主机，例如 `10.0.0.4`。

```bash
MODE="gateway"
LAN_IF="eth0"
LAN_CIDR="实际的客户端源网段"
WAN_IF="eth0"
```

### 旁路模式

只让指定企业网段走 VPN。主路由或客户端必须增加静态路由，把这些目标网段的下一跳指向 Linux 主机。

```bash
sudo openconnectctl init \
  --repo ixmu/openconnect \
  --mode bypass \
  --server vpn.example.com \
  --user vpn-user \
  --lan-if eth0 \
  --lan-cidr 10.0.0.0/24 \
  --targets '10.20.0.0/16 172.16.30.0/24'
```

| 场景 | 建议 |
| --- | --- |
| Linux 主机作为 VPN 网关 | `gateway` |
| RouterOS 将流量下一跳指向 Linux 主机 | `gateway` |
| 只有少数目标网段走 VPN | `bypass` |
| VPN 断开时阻止 LAN 直连 WAN | `gateway` + `KILL_SWITCH="yes"` |

`LAN_CIDR` 必须填写实际经过 Linux 转发的客户端源网段，不能仅根据 Linux 自身的 IP 地址猜测。

## 常用命令

```bash
sudo openconnectctl check
sudo openconnectctl start
sudo openconnectctl stop
sudo openconnectctl restart
sudo openconnectctl status
sudo openconnectctl logs 200
sudo openconnectctl check-update
sudo openconnectctl update
sudo openconnectctl client-version
sudo openconnectctl rollback RELEASE_TAG
```

## 安装路径

`openconnectctl install` 使用系统管理员本地安装目录，不覆盖 `/usr/bin` 等由发行版包管理器维护的文件：

| 内容 | 系统路径 | 安装方式 |
| --- | --- | --- |
| 控制脚本 | `/usr/local/sbin/openconnectctl` | `install` 安装或更新 |
| OpenConnect 当前版本入口 | `/usr/local/libexec/openconnectctl-client` | 指向 `/opt/openconnectctl/clients/<release>/` 中的客户端 |
| `vpnc-script` 稳定包装器 | `/usr/local/libexec/openconnectctl-vpnc-script` | `install` 创建的独立可执行文件；客户端升级时不替换 |
| 下载的客户端版本 | `/opt/openconnectctl/clients/<release>/` | `install-client` 下载并解包，保留用于回滚 |
| 配置 | `/etc/openconnectctl.conf` | `init` 创建；权限 `0600` |
| VPN 密码 | `/etc/openconnectctl.password` | `set-password` 创建；权限 `0600` |
| systemd 服务 | `/etc/systemd/system/openconnectctl.service` | `install` 写入并重载；`start` 启用 |
| IPv4 转发设置 | `/etc/sysctl.d/99-openconnectctl.conf` | `install` 写入 |
| 客户端版本状态 | `/var/lib/openconnectctl/current-version` | 更新/回滚时写入 |

下载的 OpenConnect 包保存在 `/opt`，控制器只通过 `/usr/local/libexec` 下的稳定入口使用它。该布局避免覆盖发行版管理的程序，也确保客户端切换不会覆盖 `vpnc-script` 包装器。

## GitHub Actions 和 Release

`build-static` 每周在三种架构上执行 Shell 检查和静态构建，也可以在 Actions 页面手动运行；不再由 push 或 pull request 自动触发。`release-static` 每周检查上游版本，也可以在 Actions 页面手动运行；支持指定 OpenConnect 版本、ocserv 版本和 `force` 覆盖同名 Release。

Release 标签格式：

```text
openconnect-<openconnect-version>-ocserv-<ocserv-version>
```

资产包括：

```text
openconnect-<version>-linux-<target>.tar.xz
ocserv-<version>-linux-<target>.tar.xz
SHA256SUMS
```

其中 `<target>` 为 `x86_64-musl`、`aarch64-musl` 或 `armv7-musl`。控制脚本会根据 `uname -m` 自动选择客户端资产：

```bash
sudo openconnectctl install-client latest
```

## ocserv 服务端包

ocserv Release 包含 `ocserv`、`ocserv-worker`、`occtl`、`ocpasswd`、`ocserv-fw` 和示例配置。静态构建不替代目标系统的 TUN、证书、防火墙、NAT 和认证服务配置。

```bash
sudo tar -xJf ocserv-<version>-linux-x86_64-musl.tar.xz -C /
sudo mkdir -p /etc/ocserv
sudo cp /etc/ocserv/ocserv.conf.example /etc/ocserv/ocserv.conf
sudoedit /etc/ocserv/ocserv.conf
sudo /opt/ocserv/bin/ocpasswd -c /etc/ocserv/ocpasswd vpn-user
sudo /opt/ocserv/sbin/ocserv -c /etc/ocserv/ocserv.conf -f
```

PAM、RADIUS、LDAP、GSSAPI、OIDC 等外部认证集成需要另行配置。

## 仓库结构

```text
openconnectctl                    控制脚本
packaging/build-static.sh          OpenConnect 构建脚本
packaging/build-ocserv-static.sh   ocserv 构建脚本
packaging/openconnectctl.service   systemd 服务单元
.github/workflows/build.yml        构建检查
.github/workflows/release.yml      Release 发布
tests/                             Shell 检查
VERSION                            控制脚本版本
```

## 限制

- 当前防火墙、NAT 和 kill switch 主要针对 IPv4；
- IPv6 不自动提供 NAT66 或完整的断线防泄漏；
- MFA、SAML、浏览器认证、证书固定和厂商专用参数需自行配置；
- 静态包不替代目标系统的内核、TUN 设备、证书和网络配置。

## License

见 [LICENSE](LICENSE)。
