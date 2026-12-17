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
	sed 's/^\\.//g' direct.txt > china_list.txt ; sed 's/^\\.//g' gfw.txt > gfw_list.txt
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

	sed -i '$a\\exit 0' ./netspeedtest/files/99_netspeedtest.defaults
	sed -i 's/ca-certificates/ca-bundle/g' ./speedtest-cli/Makefile

	cd $PKG_PATH && echo "netspeedtest has been fixed!"
fi

#修复aic8800编译失败
#上游mac80211将cfg80211的add_key/get_key/del_key参数bool pairwise改为enum nl80211_key_type
#aic8800驱动未适配, 注入补丁适配新接口; 上游修复后删除本段
AIC_PATCH_DIR="./kernel/aic8800/patches"
if [ -d "$AIC_PATCH_DIR" ]; then
	echo " "

	cat > "$AIC_PATCH_DIR/090-fix-cfg80211-key-type.patch" <<'PATCH_EOF'
--- a/src/SDIO/driver_fw/driver/aic8800/aic8800_fdrv/rwnx_main.c
+++ b/src/SDIO/driver_fw/driver/aic8800/aic8800_fdrv/rwnx_main.c
@@ -2283,9 +2283,11 @@
 static int rwnx_cfg80211_add_key(struct wiphy *wiphy, struct net_device *netdev,
 #if (LINUX_VERSION_CODE >= HIGH_KERNEL_VERSION2)
                                int link_id,
 #endif
-                               u8 key_index, bool pairwise, const u8 *mac_addr,
+                               u8 key_index, enum nl80211_key_type key_type,
+                               const u8 *mac_addr,
                                struct key_params *params)
 {
+    bool pairwise = (key_type == NL80211_KEYTYPE_PAIRWISE);
     struct rwnx_hw *rwnx_hw = wiphy_priv(wiphy);
     struct rwnx_vif *vif = netdev_priv(netdev);
     int i, error = 0;
@@ -2398,7 +2400,7 @@
 static int rwnx_cfg80211_get_key(struct wiphy *wiphy, struct net_device *netdev,
 #if (LINUX_VERSION_CODE >= HIGH_KERNEL_VERSION2)
                                int link_id,
 #endif
-                               u8 key_index, bool pairwise, const u8 *mac_addr,
+                               u8 key_index, enum nl80211_key_type key_type, const u8 *mac_addr,
                                void *cookie,
                                void (*callback)(void *cookie, struct key_params*))
 {
@@ -2416,7 +2418,7 @@
 static int rwnx_cfg80211_del_key(struct wiphy *wiphy, struct net_device *netdev,
 #if (LINUX_VERSION_CODE >= HIGH_KERNEL_VERSION2)
                                int link_id,
 #endif
-                               u8 key_index, bool pairwise, const u8 *mac_addr)
+                               u8 key_index, enum nl80211_key_type key_type, const u8 *mac_addr)
 {
     struct rwnx_hw *rwnx_hw = wiphy_priv(wiphy);
     struct rwnx_vif *vif = netdev_priv(netdev);
@@ -1,5 +1,5 @@
         rwnx_cfg80211_add_key(wiphy, dev,
 #if (LINUX_VERSION_CODE >= HIGH_KERNEL_VERSION2)
                               0,
 #endif
-                              sme->key_idx, false, NULL, &key_params);
+                              sme->key_idx, NL80211_KEYTYPE_GROUP, NULL, &key_params);
PATCH_EOF

	cd $PKG_PATH && echo "aic8800 cfg80211 key type patch added!"
fi
