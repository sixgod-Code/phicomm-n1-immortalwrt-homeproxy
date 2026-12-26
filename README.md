# Phicomm N1 ImmortalWrt + HomeProxy 双引擎旁路由实战手册

> 基于 `ophub/amlogic-s9xxx-openwrt` 最新主线内核（`k6.12` / `ImmortalWrt SNAPSHOT`），在斐讯 N1（Amlogic S905D · 2GB RAM · 8GB eMMC）上打造 **极致轻量化、零广告、低内存、1:1 冷备可克隆** 的单臂旁路由系统：**HomeProxy（sing-box）主力运行 + OpenClash（Mihomo）零占用休眠备用**。

[![OpenWrt](https://img.shields.io/badge/Firmware-ImmortalWrt%20k6.12-blue)](https://github.com/ophub/amlogic-s9xxx-openwrt)
[![Proxy](https://img.shields.io/badge/Engine-HomeProxy%20%2B%20OpenClash-green)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

---

## 目录

1. [为什么选 ImmortalWrt + HomeProxy](#1-为什么选-immortalwrt--homeproxy)
2. [实测资源对比：HomeProxy vs OpenClash（N1 真机数据）](#2-实测资源对比homeproxy-vs-openclashn1-真机数据)
3. [刷机前准备与 U 盘引导写入](#3-刷机前准备与-u-盘引导写入)
4. [系统加固与源修复（必做 5 步）](#4-系统加固与源修复必做-5-步)
5. [2026 新版 ImmortalWrt 必避 4 大天坑（实测修复）](#5-2026-新版-immortalwrt-必避-4-大天坑实测修复)
6. [写入内置 eMMC 与健康度巡检](#6-写入内置-emmc-与健康度巡检)
7. [双 N1 1:1 冷备母版克隆方案](#7-双-n1-11-冷备母版克隆方案)

---

## 1. 为什么选 ImmortalWrt + HomeProxy

斐讯 N1 只有 2GB 内存和 4 核 Cortex-A53，老旧大杂烩固件常年后台常驻十几个无用服务。采用 **精简 ImmortalWrt + HomeProxy（sing-box）** 后：
- **内核级分流**：国内直连流量在内核 `nftables` 层直接放行，**完全不进用户态代理进程**，降低 CPU 软中断与内存拷贝开销；
- **Real-IP DNS 解析**：摆脱 Fake-IP（`198.18.0.0/16`）在部分智能电视、IoT、NAS 场景下的缓存异常；
- **双引擎冷热切换**：同时安装 **休眠态 OpenClash（禁用，0 MB 内存 / 0% CPU）**，遇到需要复杂策略组/规则分流的场景可 30 秒切回 OpenClash。

```mermaid
flowchart LR
    Client["局域网终端<br/>(Gateway / DNS -> N1)"] --> N1["斐讯 N1 (ImmortalWrt)"]
    N1 --> DNS["dnsmasq -> sing-box :5333<br/>(Real-IP 防污染分流)"]
    N1 --> FW["fw4 nftables"]
    FW -- "国内 IP 集合<br/>(内核直连不进代理)" --> Router["主路由 -> 运营商宽带"]
    FW -- "海外流量<br/>(TCP Redirect :5331 / UDP TProxy :5332)" --> SB["sing-box (HomeProxy)"]
    SB --> VPS["海外节点 (Reality / AnyTLS / CF-WS)"]
```

---

## 2. 实测资源对比：HomeProxy vs OpenClash（N1 真机数据）

同一台斐讯 N1（`S905D / 2GB RAM`），在空闲及跑满 600MB Speedtest 后的真实进程指标对比：

| 指标 | OpenClash (Mihomo) | HomeProxy (sing-box) | 差距 |
| :--- | :---: | :---: | :---: |
| **代理核心空闲内存** | ~129.6 MB | **~57.1 MB** | **↓ 56.0%** |
| **高负载峰值内存 (`VmHWM`)** | ~129.6 MB | **~83.4 MB** | **↓ 35.7%** |
| **打开文件描述符 (FDs)** | 244 | **88** | **↓ 63.9%** |
| **整机已用内存** | 230–236 MB | **182–196 MB** | **↓ ~20%** |
| **分流机制** | Fake-IP，TCP 全进用户态 `:7892` | Real-IP，国内内核 `nftables` 直通 | 国内延迟更低、更省 CPU |

---

## 3. 刷机前准备与 U 盘引导写入

1. **前置条件**：N1 需已开启 U 盘启动（原厂已降级/刷过第三方系统均已支持）。
2. **获取固件**：前往 [ophub/amlogic-s9xxx-openwrt](https://github.com/ophub/amlogic-s9xxx-openwrt/releases) 下载 `immortalwrt_s905d_n1_R*.img.gz`（优先选 `k6.12` LTS 内核）。
3. **烧录 U 盘**：使用 Rufus / BalenaEtcher / `dd` 将解压后的 `.img` 写入任意闲置 U 盘。
4. **首次引导**：
   - 将 U 盘插在 N1 **靠近 HDMI 的 USB 口**，接网线通电；
   - 默认 LAN IP 通常为 `192.168.1.1`（如与主路由冲突，先将电脑直连 N1 网口改好静态 IP 再接入主网）。

---

## 4. 系统加固与源修复（必做 5 步）

本仓库提供了一键加固脚本 [`scripts/n1-harden.sh`](scripts/n1-harden.sh)，核心包含以下改动：

1. **修复 `apk` 软件源**：新版 `ophub` ImmortalWrt 已迁移到 `apk` 包管理，若默认镜像报错，切换为国内高校镜像（如 `mirrors.pku.edu.cn/immortalwrt`）并移除 404 的 `/video/` 源。
2. **关闭默认无密码 Wi-Fi AP & 屏蔽 `brcmfmac` 报错刷屏**：N1 作纯有线旁路由时，默认开放式 Wi-Fi 存在安全隐患且 `brcmfmac` 常在 dmesg 狂报 `dump_obss error (-52)`，直接停用无线并移走 `/etc/modules.d/brcmfmac`。
3. **清理无用常驻与定时跑分**：移除每天凌晨 04:00 跑满 CPU 的 `coremark` 定时任务；卸载用不到的 `frp`、`upnp`、`vlmcsd` 等包；停用 `ksmbd` / `avahi` / `odhcpd`。
4. **单臂旁路由标准网络设置**：
   - LAN 口关闭 DHCP / RA / DHCPv6；
   - 禁用 IPv6（`/etc/sysctl.d/99-disable-ipv6.conf`）；
   - 防火墙 **关闭** 软件/硬件 Flow Offloading（避免绕过 `nftables` 透明代理钩子）；
   - **单臂 500M+ 满速转发关键（关闭 `lan.masq='0'` + 非对称回程放行）**：详见 [坑 6](#坑-6单臂旁路由国内直连被锁死在-140-mbps-且网卡狂报-fifo-溢出)。若主路由（如爱快 iKuai / OpenWrt / 华硕等）允许同网段回包直达客户端，强烈建议设 `lan.masq='0'`、`fullcone='0'`、`syn_flood='0'`、`lan.mtu_fix='0'`、`drop_invalid='0'`，并配合全接口 `send_redirects=0` 与 `nf_conntrack_tcp_be_liberal=1`；
   - **单网口多核网络 + 高延迟代理内核调优（Ring Buffer + RFS + BBR/fq + 16MB 缓冲区 + 防手机上传卡死）**：
     - N1 的 `meson8b-dwmac` 只有 1 条硬件队列且硬件无 TSO（`tx-tcp-segmentation: off [fixed]`），将硬件队列扩到上限 `RX=1024 / TX=1024`，并配合 `balethirq.pl`（硬中断绑 `CPU3` + `rps_cpus=7` 分发给 `CPU0-2`）开启 RFS 流亲和（`rps_flow_cnt=4096`，注意需在 `ethtool -G` 之后再写入，否则会被重置清零）；
     - 写入 `/etc/sysctl.d/99-n1-network-tune.conf` 并加载 `sch_fq`：`default_qdisc=fq` + `bbr` + `16MB` socket 缓冲区 + `tcp_mtu_probing=1` + `tcp_ecn=0` + `tcp_slow_start_after_idle=0`。实测跨太平洋单节点下载最高提速 **+75%**（可达 **260+ Mbps**），并彻底消除 iOS/Android 手机在 PPPoE 后端上传跌至 `< 1 Mbps` 的黑洞故障。
5. **安装 HomeProxy + 主题**：
   ```sh
   apk update
   apk add luci-app-homeproxy luci-i18n-homeproxy-zh-cn luci-theme-argon
   ```

---

## 5. 2026 新版 ImmortalWrt 必避 9 大天坑（实测修复）

### 坑 1：LuCI `客户端设置` 报 `TypeError: hosts.getIPHints is not a function`
- **原因**：新版 LuCI SNAPSHOT（`26.349+`）的 `tools/firewall.js` 变更了签名，期望接收 `Hosts` 类实例而非纯对象，导致 `luci-app-homeproxy` 的 `client.js` 白屏报错。
- **修复**：运行 [`scripts/fix-homeproxy-luci.sh`](scripts/fix-homeproxy-luci.sh)，将 `/www/luci-static/resources/view/homeproxy/client.js` 中的 `hosts=data[2]?.hosts` 修正为 `hosts=data[2]`，并递增 `/www/luci-static/argon/js-version` 强制刷新浏览器缓存。

### 坑 2：配置全端口代理时 `fw4` 报 nftables 语法错误 (`elements = { all }`)
- **原因**：在 `/etc/config/homeproxy` 中手动写 `option routing_port 'all'` 会导致 `firewall_post.ut` 生成非法 nftables 集合。
- **修复**：HomeProxy 中「全部端口」的正确表示方式是**删除该选项**：
  ```sh
  uci delete homeproxy.config.routing_port
  uci commit homeproxy
  fw4 check && /etc/init.d/homeproxy restart
  ```

### 坑 3：写入 eMMC 重启后海外域名出现 DNS 污染
- **原因**：`ophub` btrfs 根分区启动时序下，`/etc/init.d/homeproxy` 将配置文件写入 `/tmp/dnsmasq.d/dnsmasq-homeproxy.conf`，而默认 `dnsmasq` 仅读取 `/tmp/dnsmasq.cfg*.d`。
- **修复**：显式固定 `dnsmasq` 的 `confdir`：
  ```sh
  uci set dhcp.@dnsmasq[0].confdir='/tmp/dnsmasq.d'
  uci commit dhcp
  /etc/init.d/dnsmasq restart
  /etc/init.d/homeproxy restart
  ```

### 坑 4：修改 LAN IP 后执行 `/etc/init.d/network restart` 失联
- **原因**：Amlogic `meson8b-dwmac` 网卡驱动在热重启 `netifd/br-lan` 时偶发链路假死。
- **修复**：改完 IP 并 `uci commit network`（注意显式带上 `option netmask '255.255.255.0'` 防变成 `/32`）后，直接执行冷重启：
  ```sh
  sync && (sleep 1; reboot) &
  ```

### 坑 5：HomeProxy `bypass_mainland_china` 模式下 DNS 泄露检测报「中国运营商 DNS 泄露」
- **原因**：HomeProxy 在绕过大陆模式下会默认生成一条逻辑 DNS 规则（`!geosite-noncn && geoip-cn -> china-dns`）。当遇到冷门域名或 DNS 泄露检测站的随机子域（如 `*.edns.ip-api.com`）时，`sing-box` 必须先向国内明文 UDP `223.5.5.5` 预探测一遍以判断返回的 IP 是否在 `geoip-cn` 中，导致第一发查询直接暴露国内运营商 DNS。
- **修复**（已集成进 [`scripts/fix-homeproxy-luci.sh`](scripts/fix-homeproxy-luci.sh)）：
  1. 将 `china_dns_server` 改为加密 IP-DoH：`https://223.5.5.5/dns-query`（IP 证书直连免引导查询，国内实测仅 `5.8ms`），海外 DNS 推荐 `https://1.0.0.1/dns-query`（无 ECS 泄露）；
  2. 备份并移除 `/etc/homeproxy/scripts/generate_client.uc` 中该条 `geoip-cn` 预探测 DNS 规则——仅明确命中 `geosite-cn` 的国内域名走加密国内 DNS，其余全部直接走海外加密 DoH（流量转发层仍保留 `geoip-cn` 直连，国内访问速度无损，DNS 泄露检测 100% 通过）。

### 坑 6：单臂旁路由国内直连被锁死在 ~140 Mbps 且网卡狂报 FIFO 溢出
- **现象**：主路由直连可跑满 500M+ 宽带，设备网关切到 N1 后，**哪怕彻底关掉 HomeProxy**，国内直连测速也被锁死在 `~140 Mbps`；查 `ethtool -S eth0 | grep overflow` 可见 `mmc_rx_fifo_overflow` 单次测速狂飙 `+50,000` 以上。
- **根因**：N1 单臂只有 1 个千兆口（`meson8b-dwmac`，且 `tx-tcp-segmentation: off [fixed]`）。开启 `lan.masq='1'` 后，500M 国内下载流量被迫 **“主路由 → N1 RX(500M) → SNAT → N1 TX(500M) → 终端”** 双向穿心 N1 两次，直接把单网口 RX FIFO 灌爆并引发 TCP 拥塞降速。
- **修复**（已集成进 [`scripts/n1-harden.sh`](scripts/n1-harden.sh)，适用于爱快 iKuai 等支持同网段非对称回程的主路由）：
  ```sh
  uci set firewall.@zone[0].masq='0'
  uci set firewall.@zone[0].mtu_fix='0'
  uci set firewall.@defaults[0].fullcone='0'
  uci set firewall.@defaults[0].syn_flood='0'
  uci set firewall.@defaults[0].drop_invalid='0'
  uci commit firewall && /etc/init.d/firewall restart
  ```
  配合 `send_redirects=0`（全接口含 `eth0`/`br-lan`）与 `nf_conntrack_tcp_be_liberal=1` 后，国内下载回程直接 **主路由 → 终端** 绕过 N1：`mmc_rx_fifo_overflow` 增量从 `+52,350` 降至 **`0`**，国内直连瞬间恢复 **500M+ 满速**，海外透明代理（`Redirect/TProxy` 均在 N1 本机终结）不受任何影响。
  > **提示**：若少数严格状态检测型主路由拒绝非对称回包导致无法上网，将 `firewall.@zone[0].masq` 改回 `'1'` 即可秒回滚。

### 坑 7：国内 500M 正常，但 iOS / Android 手机端海外测速上传跌至 `0.6 Mbps`
- **现象**：同网关下电脑端上传跑满 50M，但手机端 Speedtest 下载正常、上传掉到 `< 1 Mbps`；或高延迟美西节点单线程下载只有 10 Mbps。
- **根因**：
  1. N1 默认 `tcp_ecn=2`（被动接受 ECN）且 `tcp_mtu_probing=0`，而 iOS/部分手机默认主动发起 TCP ECN 并带 `DF=1` 1500B 大包，在 PPPoE（MTU 1492/1480）及跨海骨干网中间设备上极易触发 ECN 丢包/PMTU 黑洞导致上传窗口锁死；
  2. N1 虽开了 `bbr`，但默认队列仍是 `pfifo_fast` 且 `rmem_max/wmem_max` 仅 `208 KB`，高 RTT（250ms）链路 BDP 严重不足。
- **修复**（写入 `/etc/sysctl.d/99-n1-network-tune.conf` + `/etc/modules.d/99-sch-fq`）：
  ```ini
  net.core.default_qdisc = fq
  net.ipv4.tcp_congestion_control = bbr
  net.core.rmem_max = 16777216
  net.core.wmem_max = 16777216
  net.ipv4.tcp_rmem = 4096 262144 16777216
  net.ipv4.tcp_wmem = 4096 262144 16777216
  net.ipv4.tcp_mtu_probing = 1
  net.ipv4.tcp_ecn = 0
  net.ipv4.tcp_slow_start_after_idle = 0
  ```
  实测手机端上传立即恢复 **50M 满速**，跨海单节点下载提升 **+75%**，N1 上 **AnyTLS 协议实测最高跑到 `263.8 Mbps ↓ / 48.4 Mbps ↑`**（且务必保持 **`Redirect+TProxy`**，切勿在 N1 上开 `TUN`——实测 `TUN` 模式会让 A53 吞吐直接腰斩：`180M → 90M`）。

### 坑 8：`/etc/init.d/dnsmasq` 默认仅劫持 UDP 53 且优先级晚于 `fw4`，导致 TCP 53 污染与 AAAA 泄露
- **根因**：系统默认规则仅写 `priority -95` + `udp dport 53 redirect to :53`。客户端发 **TCP 53** 到 `114.114.114.114` 会穿透到国内明文 DNS 拿回 GFW 污染 IP 并绕过 `filter-AAAA` 泄露假 IPv6；发 TCP 53 到 `8.8.8.8` 则在 `priority -100` 被 `fw4` 抢先劫走绕过分流。
- **修复**：备份 `/etc/init.d/dnsmasq`，将优先级改为 **`-105`（`dstnat - 5`）** 且同时劫持 **`meta l4proto { tcp, udp } th dport 53`**；同步将 `min_cache_ttl` / `use_stale_cache` 从 `3600` 调降至 `300`（防 DDNS/CDN 切 IP 后硬缓存 1 小时）。

### 坑 9：HomeProxy `mixed:5330` 无国内直连分流 + 节点域名 `SERVFAIL` + 双引擎定时更新撞车
- **根因**：
  1. `bypass_mainland_china` 模式下 `/etc/homeproxy/scripts/generate_client.uc` 未在 `route.rules` 中写 `ip_is_private` / `geosite-cn`+`geoip-cn` → `direct-out`，导致显式连 `5330` 访问国内全绕美（撞 VPS 防回国直接超时）；
  2. 固定 IP 的 VPS 节点若填小众海外域名，偶发上游国内 DoH `SERVFAIL` 会导致代理短时断联；
  3. OpenClash 启用时若开启 `bypass_gateway_compatible='1'`，会重新引入单臂 `masquerade` 导致国内单流带宽折半（实测 `223–257 Mbps` 跌至 `46–117 Mbps`）；且 HomeProxy 每周更新 `china_ip4` 若盲目 `firewall reload` 会冲掉运行中的 OpenClash 防火墙规则。
- **完整根治方案与双引擎终极配置蓝图**：详见姊妹仓库 **[homeproxy-vs-openclash-playbook · ULTIMATE-DUAL-ENGINE-SOP.md](https://github.com/sixgod-Code/homeproxy-vs-openclash-playbook/blob/main/docs/ULTIMATE-DUAL-ENGINE-SOP.md)**（含完整脱敏模板、双引擎 `sniffer` 保真钩子、守卫版定时更新脚本与双 N1 1:1 同步脚本）。

---

## 6. 写入内置 eMMC 与健康度巡检

### 查看内置 eMMC 剩余寿命
```sh
cat /sys/block/mmcblk2/device/life_time /sys/block/mmcblk2/device/pre_eol_info
```
- `life_time`：`0x01`=0–10%、`0x02`=10–20%、`0x05`=40–50% 已磨损；
- `pre_eol_info`：`0x01` 正常、`0x02` 预警（已用 80% 备用块）、`0x03` 紧急。

### 安全写入内置 eMMC（保留原安全 u-boot）
```sh
openwrt-install-amlogic no 101 auto ext4
```
- `no`：不刷写激进主线 u-boot，使用稳定 `u-boot-2015-phicomm-n1.bin`；
- `101`：`Phicomm-N1`（`meson-gxl-s905d-phicomm-n1.dtb`）；
- 完成后执行 `poweroff`，**拔出 U 盘后重新插电**即可从内置 eMMC 启动。

---

## 7. 双 N1 1:1 冷备母版克隆方案

如果你有两台 N1（主力 + 冷备），可用 [`scripts/backup-clone.sh`](scripts/backup-clone.sh) 一键打包配置母版（含 `/etc/config/*`、已修补的 `client.js`、SSH 公钥及可选的休眠态 OpenClash 配置），在备用 N1 上解压恢复、改一下静态 IP 即可形成 **1:1 插电即顶替的冷备机**。

---

## License

[MIT License](LICENSE) — 仅用于合法网络运维、家庭实验室与技术研究。
