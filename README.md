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
- 支持把 UVC 按需启动相机服务作为运行时支持层注入 `/run`：开机后 host 可枚举 `UVC Camera`，但 OV13B10/CAMSS/`lmi-isp` 只在 host `STREAMON` 后启动，不向普通 rootfs 落盘安装服务。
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

主内核 release 配置会通过 `CONFIG_INITRAMFS_SOURCE` 嵌入该 initramfs，所以修改菜单、early boot 逻辑或 UVC 相机运行时支持层后，需要重新构建内核，再用 boot 工具仓库重新打包 boot image。

## UVC 按需启动支持层

默认 `scripts/build-initramfs.sh` 会在相邻 `linux-sm8250-xiaomi-lmi` 仓库存在时，把 Rust `lmi-camera` 运行时（默认 `aarch64-unknown-linux-musl` 静态 binary）以及静态编译的 `lmi-isp`、`lmi-uvc-gadget`、`lmi-venus-enc` 打进 initramfs。`lmi-venus-enc` 只是为手工 H.264/Venus UVC 验证路径预置的桥接 helper；默认开机 unit 仍走已验证的 MJPEG `native-modes`。`/init` 在选定 rootfs 后，把这些文件复制到将被 `switch_root` 继承的 `/run/lmi-camera/`，并生成 transient systemd unit：

```text
/run/systemd/system/lmi-camera-uvc.service
/run/systemd/system/multi-user.target.wants/lmi-camera-uvc.service
```

该 unit 只依赖 rootfs 自带 systemd，不再依赖 `/usr/bin/python3`；它只存在于 `/run` tmpfs，不修改 `/etc/systemd` 或其它持久 rootfs 内容，Rust runtime、C helper、FIFO、event FIFO、ready file 都放在 `/run/lmi-camera/`。启用时 `/init` 还会在同一个 `/run` tmpfs 里临时 mask rootfs 的旧 `lmi-usb-gadget.service`，并让 UVC unit `Conflicts=`/`Before=` 该旧服务，避免普通 rootfs 的调试 USB gadget 在同一个 UDC 上抢占 UVC；这个 mask 不写入 `/etc/systemd`。只有 transient UVC unit 写入成功后 `/init` 才会解绑早期 ACM gadget，若 staging 失败则保留早期 ACM 作为维护通道而不是留下空 UDC。

默认 UVC unit 运行 `lmi-camera run --output uvc --profile native-modes`。host 只会看到 OV13B10 的 6 个原生 MJPEG frame：`4208x3120`、`4160x3120`、`4160x2340`、`2104x1560`、`2080x1170`、`1364x768`。host `COMMIT` 某个 frame 后，Rust demand-start runtime 会切到对应 OV13B10 `mode_index`，把 `/dev/video3` 重新配置为同尺寸真实 RAW `pgAA`，再让用户态 `lmi-isp` 输出同尺寸 MJPEG。默认/public profile 不自动添加 common/downscaled fallback。

启动后 UVC gadget 先保持枚举，Windows/host 可看到 `UVC Camera`；OV13B10 media route、`/dev/video3` RAW stream 和 `lmi-isp` 只在 host 应用触发 UVC `STREAMON` 后启动，`STREAMOFF`/`DISCONNECT` 后按 helper 的 idle grace 停止。这个支持层仍是用户态 software-ISP/UVC 输出，不代表内核已有 VFE processed YUV/RGB，也不会把 `/dev/video3` 伪装成非 RAW 节点。

禁用方式：kernel cmdline 加 `lmi.uvc=0` 或 `lmi.no_uvc`。构建时也可用 `LMI_CAMERA_UVC=0 scripts/build-initramfs.sh` 完全不内嵌相机 helper。

## 启动菜单说明

菜单只使用英文和可打印 ASCII。release 内核当前使用 `fbcon=font:TER16x32`，该字体只有 256 个字符，不包含中文/CJK 字形；因此早期菜单不尝试显示中文。

菜单维护入口包括：

- `Recovery`
- `Fastbootd`
- `Bootloader Fastboot`

如果需要禁用菜单，可通过 kernel cmdline 使用 `lmi.menu=0` 或 `lmi.nomenu`。

## 开源边界

本仓库不保存构建产物、设备日志、rootfs 镜像、原厂固件或本地环境文件。`out/` 和 `local/` 的内容不应提交。
