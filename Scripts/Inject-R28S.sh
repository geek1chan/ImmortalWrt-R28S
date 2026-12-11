#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# 上游 ImmortalWrt 已正式收录 R28S (016-01/016-02 设备树补丁 + friendlyarm 设备定义
# + board.d 网络/LED + uboot), 本脚本只补上游没给的:
#   1) 设备定义补 AIC8800 WiFi/蓝牙/wpad 包 + 旧固件 sysupgrade 校验兼容行
#   2) U-Boot 包 BUILD_DEVICES 补 R28S (若上游已含则跳过)
#   3) 首启清理脚本 + /opt 开机自启脚本
# 调试口: 上游 chosen serial0:1500000n8 + bootscript console=ttyS0, 即 CH340 DEBUG 口
#         (UART0), 原生正常, 无需改动; UART2 是 AIC8800 蓝牙口, 不要动.
# 调用时机: feeds install 之后、make defconfig 之前 (工作目录为源码根)
set -e

PATCH_DIR="target/linux/rockchip/patches-6.18"
RK_DIR="target/linux/rockchip"
IMG_MK="target/linux/rockchip/image/armv8.mk"
BOARD_D="target/linux/rockchip/armv8/base-files/etc/board.d"

echo "===== Inject R28S: upstream DTS + package supplement + board check ====="

# ---- 1. 设备树: 用上游 016-01/016-02, 不再注入自带 999 补丁 ----
# 自带 999-r28s-dts.patch 新建的 rk3528-nanopi-r28s.dts 与上游 016-02 同名冲突
# (Hunk FAILED), 故停拷; 若补丁目录残留旧文件一并清掉.
rm -f "$PATCH_DIR/999-r28s-dts.patch"
echo "[1] using upstream R28S DTS (016-01/016-02), own DTS patch removed"

# ---- 2. image.mk 设备定义 ----
# 上游已有 Device/friendlyarm_nanopi-r28s, 但 DEVICE_PACKAGES 没带
# AIC8800 WiFi/蓝牙驱动与 wpad, 补上; 再加 SUPPORTED_DEVICES 兼容旧固件
# (旧固件 board_name=friendlyelec,nanopi-r28s, 不加则 sysupgrade 校验拒绝).
if grep -q "define Device/friendlyarm_nanopi-r28s" "$IMG_MK"; then
	if ! grep -q "kmod-aic8800-sdio" "$IMG_MK"; then
		awk '
			/^define Device\/friendlyarm_nanopi-r28s$/ { in_dev=1 }
			in_dev && /DEVICE_PACKAGES/ && !done {
				print
				print "  DEVICE_PACKAGES += kmod-aic8800-sdio aic8800-sdio-firmware kmod-bluetooth wpad-openssl"
				print "  SUPPORTED_DEVICES += friendlyelec,nanopi-r28s"
				done=1
				next
			}
			{ print }
		' "$IMG_MK" > "$IMG_MK.tmp" && mv "$IMG_MK.tmp" "$IMG_MK"
		echo "[2] upstream device define supplemented (aic8800/bluetooth/wpad + SUPPORTED_DEVICES)"
	else
		echo "[2] device define already supplemented, skip"
	fi
	grep -A8 "define Device/friendlyarm_nanopi-r28s" "$IMG_MK"
else
	cat ../Patches/armv8-r28s.mk >> "$IMG_MK"
	echo "[2] upstream has no r28s define, appended own Device/friendlyarm_nanopi-r28s"
fi

# ---- 2.5 U-Boot 包 BUILD_DEVICES 补 R28S ----
# 现象: 只选 R28S 构建时, uboot-rockchip 的 nanopi-zero2-rk3528 变体 BUILD_DEVICES
#       只含 friendlyarm_nanopi-zero2, 不含 r28s -> 该变体被跳过 -> 打包阶段找不到
#       u-boot-nanopi-zero2-rk3528.bin -> pine64-img 报错.
# 修法: 把 friendlyarm_nanopi-r28s 追加进该变体的 BUILD_DEVICES.
UBOOT_MK="package/boot/uboot-rockchip/Makefile"
if [ -f "$UBOOT_MK" ] && ! grep -q "BUILD_DEVICES := friendlyarm_nanopi-zero2 friendlyarm_nanopi-r28s" "$UBOOT_MK"; then
	sed -i 's/BUILD_DEVICES := friendlyarm_nanopi-zero2$/BUILD_DEVICES := friendlyarm_nanopi-zero2 friendlyarm_nanopi-r28s/' "$UBOOT_MK"
	echo "[2.5] uboot BUILD_DEVICES += friendlyarm_nanopi-r28s"
	grep -A5 "nanopi-zero2-rk3528" "$UBOOT_MK" | head -6
else
	echo "[2.5] uboot BUILD_DEVICES already includes r28s (or Makefile missing), skip"
fi

# ---- 3. board.d 网络/LED: 用上游 friendlyarm,nanopi-r28s 分支, 不再注入 ----
# 上游 02_network / 01_leds 已有 friendlyarm,nanopi-r28s 分支 (lan/wan + LED),
# 旧的 friendlyelec 分支注入已删除; 这里只校验上游分支存在, 缺失则报错停构建,
# 免得编出没网口配置的固件.
for f in 02_network 01_leds; do
	if grep -q "friendlyarm,nanopi-r28s" "$BOARD_D/$f"; then
		echo "[3] $f: upstream friendlyarm,nanopi-r28s branch present"
	else
		echo "[3] ERROR: $f has no friendlyarm,nanopi-r28s branch!" >&2
		exit 1
	fi
done

# ---- 5. 首启清理: 删掉匿名挂载 + 非 /opt 的 fstab 挂载 ----
# 官方 friendlywrt setup.sh 把 eMMC 剩余空间格式化为 /opt 并写好 fstab;
# 所以官方挂载点干净. 我们 ImmortalWrt 不走那套, block-mount 会把 boot 分区
# (fat, /dev/mmcblk0p1) 匿名挂载到 /mnt/mmcblk0p1, 并在 fstab 生成一堆条目.
# boot 分区系统启动用不到, 匿名挂载纯属添乱 -> 首启脚本关掉并清理.
UDIR="target/linux/rockchip/armv8/base-files/etc/uci-defaults"
mkdir -p "$UDIR"
cat > "$UDIR/99-r28s-clean-mounts" <<'EOF'
#!/bin/sh
# R28S: 清理 block-mount 匿名挂载 + fstab 里非 /opt 的挂载条目
# 1) 关掉匿名挂载/swap (防重启后又自动挂 boot 分区)
# 元凶 —— block-mount 的 anon_mount 默认 1, 会把未配置分区挂到 /mnt/<dev>.
# 官方 friendlywrt 没关它, 但靠 setup.sh 提前写好 fstab 占位, 所以不显形;
# 早期 block-mount 读不到 → anon 挂载占位 → 后来 fstab 挂载失败(设备忙).
uci set fstab.@global[0].anon_mount='0'
uci set fstab.@global[0].anon_swap='0'
# 2) 删掉非 /opt 的 mount 条目 (含 block detect 生成的 boot 分区条目)
index=0
while uci -q get fstab.@mount[$index].target >/dev/null 2>&1; do
	target=$(uci -q get fstab.@mount[$index].target)
	case "$target" in
	/opt)
		index=$((index+1)) ;;
	*)
		uci -q del fstab.@mount[$index] ;;
	esac
done
uci commit fstab
# 3) 卸载已挂的匿名挂载点 (本次开机已挂上的)
for m in /mnt/mmcblk0p1 /mnt/mmcblk0p2; do
	umount "$m" 2>/dev/null
	findmnt "$m" >/dev/null 2>&1 || rmdir "$m" 2>/dev/null
done
exit 0
EOF
chmod +x "$UDIR/99-r28s-clean-mounts"
echo "[5] uci-defaults 99-r28s-clean-mounts installed"

# ---- 5b. /opt 开机自启脚本 (照搬官方 /etc/init.d/opt) ----
# 照搬官方 friendlywrt 的 /etc/init.d/opt (挂载 /opt + Docker 数据目录迁到 /opt).
# 我们 ImmortalWrt 不走那套, 改方案B: 首启 uci-defaults 里把 eMMC 剩余空间
# 格式化为 ext4 挂 /opt, 并装上这个 init.d 脚本保证每次开机自动挂载.
# 脚本本体在 Scripts/Files/opt-init.sh, 由构建流程拷到源码根 Files/ 下.
OPT_INIT_SRC="../Files/opt-init.sh"
OPT_INIT_DST="target/linux/rockchip/armv8/base-files/etc/init.d/opt"
OPT_INIT_RC="target/linux/rockchip/armv8/base-files/etc/rc.d/S99opt"
if [ -f "$OPT_INIT_SRC" ]; then
	mkdir -p "$(dirname "$OPT_INIT_DST")" "$(dirname "$OPT_INIT_RC")"
	cp -f "$OPT_INIT_SRC" "$OPT_INIT_DST"
	chmod +x "$OPT_INIT_DST"
	# 开机自启软链
	ln -sf "../init.d/opt" "$OPT_INIT_RC"
	echo "[5b] /etc/init.d/opt installed (S99opt)"
else
	echo "[5b] $OPT_INIT_SRC not found, skip"
fi

# 注: eMMC Tools 已移除(2026-09-28): 它曾是 LuCI 里的"eMMC 工具"页面,
# 它是"从 SD 卡启动 → 烧录到板载 eMMC"的工具, 而 R28S 无 SD 卡槽使用场景
# (系统直接在 116.5G 板载 eMMC 上跑), 页面提示"请改用 SD 卡烧录", 功能不适用.

echo "===== Inject done ====="
