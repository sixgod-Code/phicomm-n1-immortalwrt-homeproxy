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
   - 防火墙开启 LAN `masquerade`（IP 动态伪装），**关闭**软件/硬件 Flow Offloading（避免绕过 `nftables` 透明代理钩子）；
   - **单网口多核网络调优（Ring Buffer + RPS/RFS）**：N1 的 `meson8b-dwmac` 只有 1 条硬件队列，单臂旁路由流量一进一出双倍吞吐，容易在高并发下触发 `mmc_rx_fifo_overflow`。将硬件队列扩到上限 `RX=1024 / TX=1024`，并配合 `balethirq.pl`（硬中断绑 `CPU3` + `rps_cpus=7` 分发给 `CPU0-2`）开启 RFS 流亲和（`rps_flow_cnt=4096`），可显著降低突发丢包并提升多核缓存命中率（写入 `/etc/rc.local` 延迟 5 秒执行以避开启动竞态）。
5. **安装 HomeProxy + 主题**：
   ```sh
   apk update
   apk add luci-app-homeproxy luci-i18n-homeproxy-zh-cn luci-theme-argon
   ```

---

## 5. 2026 新版 ImmortalWrt 必避 4 大天坑（实测修复）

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
  1. 将 `china_dns_server` 改为加密 DoH：`https://223.5.5.5/dns-query`（IP 证书直连免引导查询，防运营商 UDP 53 劫持）；
  2. 备份并移除 `/etc/homeproxy/scripts/generate_client.uc` 中该条 `geoip-cn` 预探测 DNS 规则——仅明确命中 `geosite-cn` 的国内域名走加密国内 DNS，其余全部直接走代理 `8.8.8.8`（流量转发层仍保留 `geoip-cn` 直连，国内访问速度无损，DNS 泄露检测 100% 通过）。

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
