#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#移除luci-app-attendedsysupgrade
sed -i "/attendedsysupgrade/d" $(find ./feeds/luci/collections/ -type f -name "Makefile")
#修改默认主题
sed -i "s/luci-theme-bootstrap/luci-theme-$WRT_THEME/g" $(find ./feeds/luci/collections/ -type f -name "Makefile")
#修改immortalwrt.lan关联IP
sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" $(find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js")

WIFI_SH=$(find ./target/linux/{mediatek/filogic,qualcommax}/base-files/etc/uci-defaults/ -type f -name "*set-wireless.sh" 2>/dev/null)
WIFI_UC="./package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
if [ -f "$WIFI_SH" ]; then
	#修改WIFI名称
	sed -i "s/BASE_SSID='.*'/BASE_SSID='$WRT_SSID'/g" $WIFI_SH
	#修改WIFI密码
	sed -i "s/BASE_WORD='.*'/BASE_WORD='$WRT_WORD'/g" $WIFI_SH
elif [ -f "$WIFI_UC" ]; then
	#修改WIFI名称
	sed -i "s/ssid='.*'/ssid='$WRT_SSID'/g" $WIFI_UC
	#修改WIFI密码
	sed -i "s/key='.*'/key='$WRT_WORD'/g" $WIFI_UC
	#修改WIFI地区
	sed -i "s/country='.*'/country='CN'/g" $WRT_UC
	#修改WIFI加密
	sed -i "s/encryption='.*'/encryption='psk2+ccmp'/g" $WIFI_UC
fi

CFG_FILE="./package/base-files/files/bin/config_generate"
#修改默认IP地址
sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" $CFG_FILE
#修改默认主机名
sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" $CFG_FILE
#修改默认时区为北京时间(Asia/Shanghai, POSIX写法 CST-8; 默认是 timezone='GMT0' zonename='UTC')
sed -i "s/timezone='GMT0'/timezone='CST-8'/g" $CFG_FILE
sed -i "s/zonename='UTC'/zonename='Asia\/Shanghai'/g" $CFG_FILE
echo "default timezone set to Asia/Shanghai (CST-8)!"

#修改默认root密码为 password (默认为空, 写 /etc/shadow, MD5crypt 哈希)
echo 'root:$1$4C5K7.$KQSzgarR6TWvov9ZTlKPS0:0:0:99999:7:::' > ./package/base-files/files/etc/shadow
echo "default root password set to 'password'!"

#IPv6自动切换: PPPoE拨号有PD用server分前缀, DHCP二级路由无PD用relay中继
#hotplug在wan6上线时检测PD, 自动切dhcp.lan模式, 两种上网方式都自动获取IPv6
mkdir -p "./package/base-files/files/etc/hotplug.d/iface"
cat > "./package/base-files/files/etc/hotplug.d/iface/98-ipv6-auto" <<'EOF'
#!/bin/sh
[ "$INTERFACE" = "wan6" ] && [ "$ACTION" = "ifup" ] || exit 0
sleep 5
STATUS=$(ifstatus wan6 2>/dev/null)
if echo "$STATUS" | grep -q '"ipv6-prefix"' && echo "$STATUS" | grep -q '"address": *"2'; then
	#有PD: server模式
	if [ "$(uci -q get dhcp.lan.ra)" != "server" ]; then
		uci set dhcp.lan.ra='server'
		uci set dhcp.lan.dhcpv6='server'
		uci set dhcp.lan.ra_management='1'
		uci -q delete dhcp.lan.ndp
		uci -q delete dhcp.wan6
		uci commit dhcp
		/etc/init.d/odhcpd restart
		logger -t ipv6-auto "PD detected, LAN IPv6 server mode"
	fi
else
	#无PD: relay模式
	if [ "$(uci -q get dhcp.lan.ra)" != "relay" ]; then
		uci set dhcp.lan.dhcpv6='relay'
		uci set dhcp.lan.ra='relay'
		uci set dhcp.lan.ndp='relay'
		uci -q delete dhcp.lan.ra_flags
		uci set dhcp.wan6='dhcp'
		uci set dhcp.wan6.interface='wan6'
		uci set dhcp.wan6.master='1'
		uci set dhcp.wan6.ra='relay'
		uci set dhcp.wan6.dhcpv6='relay'
		uci set dhcp.wan6.ndp='relay'
		uci commit dhcp
		/etc/init.d/odhcpd restart
		logger -t ipv6-auto "No PD, LAN IPv6 relay mode"
	fi
fi
exit 0
EOF
chmod +x "./package/base-files/files/etc/hotplug.d/iface/98-ipv6-auto"
echo "hotplug 98-ipv6-auto installed!"

#配置文件修改
echo "CONFIG_PACKAGE_luci=y" >> ./.config
echo "CONFIG_LUCI_LANG_zh_Hans=y" >> ./.config
echo "CONFIG_PACKAGE_luci-theme-$WRT_THEME=y" >> ./.config
#注: 不装 luci-app-$WRT_THEME-config(主题配置器), 用主题原始状态(用户要求删除 argon-config)

#apk软件源(snapshots 滚动版)
#★2026-09-28 实测: 国内镜像对 snapshots 全部不可用——清华/USTC/阿里/腾讯 404,
#  SJTU 有但把 packages.adb 302 重定向到 mirrors.zju.edu.cn(浙大), 而浙大仅 ~6KB/s 巨慢,
#  GNU wget 跟随重定向后卡死(每源等 60s 超时), 导致 apk update/iStore 装包巨慢甚至卡死.
#  反而官方源 downloads.immortalwrt.org 走 Cloudflare CDN 最快(148KB/s, update 15 秒).
#  故 snapshots 直接用官方源, 不用国内镜像.
#VERSION_REPO 是编译变量, 写进 /etc/apk/repositories.d/distfeeds.list
#坑: 依赖链 CONFIG_IMAGEOPT -> CONFIG_VERSIONOPT -> CONFIG_VERSION_REPO, 三级都要=y
#    VERSION_REPO 在 image-config.in 里被 "if VERSIONOPT" 包裹, 而 VERSIONOPT 又是 "if IMAGEOPT" 的 menuconfig(default n)
#    少开任何一个, kconfig(olddefconfig) 都会把下级的 REPO 丢弃, 源静默不生效(25ebdcf/d1ea589/2f8abc2 三批都因此白改)
echo 'CONFIG_IMAGEOPT=y' >> ./.config
echo 'CONFIG_VERSIONOPT=y' >> ./.config
echo 'CONFIG_VERSION_REPO="https://downloads.immortalwrt.org/snapshots"' >> ./.config

#手动调整的插件
if [ -n "$WRT_PACKAGE" ]; then
	echo -e "$WRT_PACKAGE" >> ./.config
fi

#Rockchip 平台调整 (NanoPi R28S)
if [[ "${WRT_TARGET^^}" == *"ROCKCHIP"* ]]; then
	#注入 R28S 设备树/设备定义/board.d 映射
	if [ -f "$GITHUB_WORKSPACE/Scripts/Inject-R28S.sh" ]; then
		bash "$GITHUB_WORKSPACE/Scripts/Inject-R28S.sh"
	fi
fi

#高通平台调整
DTS_PATH="./target/linux/qualcommax/dts/"
if [[ "${WRT_TARGET^^}" == *"QUALCOMMAX"* ]]; then
	#取消nss相关feed
	echo "CONFIG_FEED_nss_packages=n" >> ./.config
	echo "CONFIG_FEED_sqm_scripts_nss=n" >> ./.config
	#设置NSS版本
	echo "CONFIG_NSS_FIRMWARE_VERSION_11_4=n" >> ./.config
	echo "CONFIG_NSS_FIRMWARE_VERSION_12_5=y" >> ./.config
	#无WIFI配置调整Q6大小
	if [[ "${WRT_CONFIG,,}" == *"wifi"* && "${WRT_CONFIG,,}" == *"no"* ]]; then
		echo "WRT_WIFI=wifi-no" >> $GITHUB_ENV
		find $DTS_PATH -type f ! -iname '*nowifi*' -exec sed -i 's/ipq\(6018\|8074\).dtsi/ipq\1-nowifi.dtsi/g' {} +
		echo "qualcommax set up nowifi successfully!"
	fi
	#其他调整
	echo "CONFIG_PACKAGE_kmod-usb-serial-qualcomm=y" >> ./.config
fi


#注：FULL 版代理核心已由 sing-box(homeproxy) 换成 xray-core(passwall)，
#原先"固定 sing-box 到 1.14.1"的段落已移除——保留它会误改 passwall 自带的 sing-box Makefile。
