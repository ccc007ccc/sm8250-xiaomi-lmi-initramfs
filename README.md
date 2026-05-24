# sm8250-xiaomi-lmi-initramfs

Redmi K30 Pro / POCO F2 Pro（lmi，SM8250）主线 Linux 的早期启动 initramfs。

这个仓库提供内核启动后的第一阶段用户态，负责发现 Linux rootfs、显示系统选择菜单、处理下一次启动目标，并提供 recovery fastbootd / fastboot / bootloader 等维护入口。硬件适配仍放在内核和 DTS 中，initramfs 只承担启动编排和早期支持层。

## 当前功能

- 自动扫描 UFS 上可启动的 Linux rootfs。
- 即使只有一个 rootfs，也显示启动菜单，方便进入维护入口。
- 使用 fbcon `/dev/console` 绘制英文 ASCII 菜单，避免早期 console 字体缺少 CJK 字形导致乱码。
- 音量键上下选择，电源键确认。
- 默认短超时自动启动；检测到音量键操作后暂停自动启动，等待电源键确认。
- 支持 next-boot 标记，用于指定下次启动的 rootfs。
- 支持 reboot 到 recovery、fastbootd 和 bootloader fastboot。
- 提供 lmi 专用小工具：`lmi-blkid`、`lmi-key-wait`、`lmi-reboot-mode`、`lmi-btmgmt-public-addr`。

## 目录

```text
init       initramfs 主入口
scripts/   构建、检查和 next-root 辅助脚本
tools/     initramfs 内使用的 lmi 小工具源码
locks/     busybox / cpio 等构建工具锁定记录
out/       生成的 cpio.gz、manifest 和日志，仅保留 .gitkeep
local/     本地临时输入，不提交
```

## 构建

仓库内默认使用锁定的 busybox 和 host cpio：

```sh
scripts/build-initramfs.sh
scripts/check-initramfs.sh
```

输出文件：

```text
out/initramfs-sm8250-xiaomi-lmi.cpio.gz
out/initramfs-sm8250-xiaomi-lmi.manifest
```

主内核 release 配置会通过 `CONFIG_INITRAMFS_SOURCE` 嵌入该 initramfs，所以修改菜单或 early boot 逻辑后，需要重新构建内核，再用 boot 工具仓库重新打包 boot image。

## 启动菜单说明

菜单只使用英文和可打印 ASCII。release 内核当前使用 `fbcon=font:TER16x32`，该字体只有 256 个字符，不包含中文/CJK 字形；因此早期菜单不尝试显示中文。

菜单维护入口包括：

- `Recovery`
- `Fastbootd`
- `Bootloader Fastboot`

如果需要禁用菜单，可通过 kernel cmdline 使用 `lmi.menu=0` 或 `lmi.nomenu`。

## 开源边界

本仓库不保存构建产物、设备日志、rootfs 镜像、原厂固件或本地环境文件。`out/` 和 `local/` 的内容不应提交。
