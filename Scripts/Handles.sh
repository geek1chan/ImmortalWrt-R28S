#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

PKG_PATH="$GITHUB_WORKSPACE/wrt/package/"

#预置HomeProxy数据
if [ -d *"homeproxy"* ]; then
	echo " "

	HP_RULE="surge"
	HP_PATH="homeproxy/root/etc/homeproxy"

	rm -rf ./$HP_PATH/resources/*

	git clone -q --depth=1 --single-branch --branch "release" "https://github.com/Loyalsoldier/surge-rules.git" ./$HP_RULE/
	cd ./$HP_RULE/ && RES_VER=$(git log -1 --pretty=format:'%s' | grep -o "[0-9]*")

	echo $RES_VER | tee china_ip4.ver china_ip6.ver china_list.ver gfw_list.ver
	awk -F, '/^IP-CIDR,/{print $2 > "china_ip4.txt"} /^IP-CIDR6,/{print $2 > "china_ip6.txt"}' cncidr.txt
	sed 's/^\.//g' direct.txt > china_list.txt ; sed 's/^\.//g' gfw.txt > gfw_list.txt
	mv -f ./{china_*,gfw_list}.{ver,txt} ../$HP_PATH/resources/

	cd .. && rm -rf ./$HP_RULE/

	cd $PKG_PATH && echo "homeproxy date has been updated!"
fi

#移除PassWall对lyaml的依赖
#immortalwrt 的 packages/luci 均无 lyaml, 且 lyaml 编译需要 luarocks/host(同样缺失)
#去掉后仅影响"导入 Clash YAML 订阅", 导入分享链接与 xray 节点不受影响
PW_FILE="./luci-app-passwall/Makefile"
if [ -f "$PW_FILE" ]; then
	echo " "

	sed -i 's/ +lyaml//g' $PW_FILE

	cd $PKG_PATH && echo "passwall lyaml dependency has been removed!"
fi

#修改qca-nss-drv启动顺序
NSS_DRV="../feeds/nss_packages/qca-nss-drv/files/qca-nss-drv.init"
if [ -f "$NSS_DRV" ]; then
	echo " "

	sed -i 's/START=.*/START=85/g' $NSS_DRV

	cd $PKG_PATH && echo "qca-nss-drv has been fixed!"
fi

#修改qca-nss-pbuf启动顺序
NSS_PBUF="./kernel/mac80211/files/qca-nss-pbuf.init"
if [ -f "$NSS_PBUF" ]; then
	echo " "

	sed -i 's/START=.*/START=86/g' $NSS_PBUF

	cd $PKG_PATH && echo "qca-nss-pbuf has been fixed!"
fi

#修复Rust编译失败
RUST_FILE=$(find ../feeds/packages/ -maxdepth 3 -type f -wholename "*/rust/Makefile")
if [ -f "$RUST_FILE" ]; then
	echo " "

	sed -i 's/ci-llvm=true/ci-llvm=false/g' $RUST_FILE

	cd $PKG_PATH && echo "rust has been fixed!"
fi

#修复DiskMan编译失败
DM_FILE="./luci-app-diskman/applications/luci-app-diskman/Makefile"
if [ -f "$DM_FILE" ]; then
	echo " "

	sed -i '/ntfs-3g-utils /d' $DM_FILE

	cd $PKG_PATH && echo "diskman has been fixed!"
fi

#修复luci-app-netspeedtest相关问题
if [ -d *"luci-app-netspeedtest"* ]; then
	echo " "

	cd ./luci-app-netspeedtest/

	sed -i '$a\exit 0' ./netspeedtest/files/99_netspeedtest.defaults
	sed -i 's/ca-certificates/ca-bundle/g' ./speedtest-cli/Makefile

	cd $PKG_PATH && echo "netspeedtest has been fixed!"
fi

#修复aic8800编译失败
#上游mac80211将cfg80211的add_key/get_key/del_key参数bool pairwise改为enum nl80211_key_type
#aic8800驱动未适配; 在Makefile的BuildPackage前插入Build/Prepare, prepare后sed替换签名
#参数名pairwise不变, GROUP=0/PAIRWISE=1与内部bool用法兼容; 上游修复后删除本段
AIC_MK="./kernel/aic8800/Makefile"
if [ -f "$AIC_MK" ]; then
	echo " "

	printf 'define Build/Prepare\n\t$(call Build/Prepare/Default)\n\tsed -i %s $(PKG_BUILD_DIR)/src/SDIO/driver_fw/driver/aic8800/aic8800_fdrv/rwnx_main.c\nendef\n\n' "'s/bool pairwise/enum nl80211_key_type pairwise/g'" > /tmp/aic_prepare.mk
	awk '/^..eval ..call BuildPackage,aic8800-pcie-firmware/ && !done {while ((getline line < "/tmp/aic_prepare.mk") > 0) print line; done=1} {print}' "$AIC_MK" > "$AIC_MK.tmp" && mv "$AIC_MK.tmp" "$AIC_MK"

	cd $PKG_PATH && echo "aic8800 cfg80211 key type fix added!"
fi

#修复uboot-rockchip镜像文件名
#上游2026-12-15合并后InstallDev首分支遮蔽TPL分支, staging只装u-boot.bin
#拼镜像需要u-boot-rockchip.bin; 给nanopi-zero2-rk3528变体补UBOOT_IMAGE; 上游修复后删除本段
UBOOT_MK="./boot/uboot-rockchip/Makefile"
if [ -f "$UBOOT_MK" ]; then
	echo " "

	sed -i 's|NAME:=NanoPi R28S/Zero2|&\n  UBOOT_IMAGE:=u-boot-rockchip.bin|' "$UBOOT_MK"

	cd $PKG_PATH && echo "uboot-rockchip image name fix added!"
fi
