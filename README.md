# sm8250-xiaomi-lmi-initramfs

Redmi K30 Pro / POCO F2 Pro（lmi, SM8250）主线 Linux 第一阶段使用的最小 initramfs。

## 边界

- 只用于 `fastboot boot` 临时启动验证。
- 成功信号只看屏幕可见日志或 banner。
- 不写入 boot、dtbo、recovery、vbmeta 或 userdata。
- 不自动重启，进入 initramfs 后停留等待人工观察。

## 产物

构建脚本输出：

- `out/initramfs-sm8250-xiaomi-lmi.cpio.gz`
- `out/initramfs-sm8250-xiaomi-lmi.manifest`

`/init` 会挂载 `/proc`、`/sys`、`/dev`、`/sys/kernel/debug`，尝试挂载 pstore，并打印：

```text
sm8250-xiaomi-lmi mainline initramfs reached
```

同时输出 kernel cmdline、`uname -a`、DT model/compatible 和内存信息。

## 构建

仓库内默认使用：

- `tools/arm64-busybox/busybox`
- `tools/host-cpio/cpio`

然后运行：

```sh
scripts/build-initramfs.sh
scripts/check-initramfs.sh
```

默认拒绝动态链接或非 arm64/aarch64 busybox；仅本地调试时可设置 `ALLOW_DYNAMIC_BUSYBOX=1` 或 `ALLOW_NON_AARCH64_BUSYBOX=1`，但不能用于 M2 启动门禁。
