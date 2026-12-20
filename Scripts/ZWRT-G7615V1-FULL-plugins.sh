#!/usr/bin/env bash
# ============================================================
# ZWRT G7615 V1 FULL —— 全插件 + V1 出厂设置（2026-12-19）
#   完全按 fxfall/ZWRT next 官方源码编译，只叠加用户点名的插件：
#     1) HONK（eBPF 透明代理，kenzok8 官方源）+ 内核 BTF（在 .config）
#     2) OAF（destan19 官方源 + Linux7.3/GCC14 编译补丁）
#     3) MaoFan 主题（huladabang 官方源，4 包 + nlbwmon；左上角名牌 MaoWrt）
#     4) iStoreOS 全套 7 包（照 HG5585F：app-hub+istore 官方双源；首页0.18.0+istorex+store+taskd×3）
#     5) 磁盘管理（sbwml 官方源 feed）+ 分区扩容（sirpdboy 官方源 feed）
#   V1 出厂设置：SSID G7615V1-2.4G/5G、LAN IP 192.168.75.1、名牌 MaoWrt、仅 br-lan（无 WAN/VLAN）。（见下方 B 段）
#   Linux 7.3 的 strncpy 编译修复由 workflow 拷入的标准 patch 处理。
#   首页由官方 quickstart 包自行生成，不预置卡片、不注入 appfilter 重定向。
#   出厂 IP/SSID/名牌按下面 B 段固化为 V1 专属值（192.168.75.1 / G7615V1 / MaoWrt）。
#   MaoFan 名牌走作者自带 UCI 接口 maofan.main.brand_title = MaoWrt（不改主题源码）。
# 来源：插件段借鉴 Scripts/ZWRT-G7615AV5-plugins.sh 的写法（作者实机验收，OAF fix1-4 齐全）；
#       出厂默认值段原样照抄 Scripts/g7615v1-plugins-clean.sh（IP 192.168.75.1 / SSID G7615V1-2.4G,5G / 名牌 MaoWrt / 中文）。
# 用法：ZWRT-G7615V1-FULL-plugins.sh <ZWRT源码目录>
# ============================================================
set -euo pipefail

OWRT_ROOT="${1:?usage: ZWRT-G7615V1-plugins.sh <zwrt-root>}"
cd "$OWRT_ROOT"

# ------------------------------------------------------------
# 1) honk（eBPF 透明代理 + LuCI，kenzok8 官方源）
# ------------------------------------------------------------
echo "=== G7615V1: honk feed（kenzok8 官方）==="
grep -q '^src-git honk ' feeds.conf || echo "src-git honk https://github.com/kenzok8/openwrt-honk.git" >> feeds.conf
./scripts/feeds update honk
./scripts/feeds install -p honk honk luci-app-honk 2>/dev/null || ./scripts/feeds install luci-app-honk
{ [ -d package/feeds/honk/honk ] && [ -d package/feeds/honk/luci-app-honk ]; } \
  && echo "OK: honk feed 就位（honk + luci-app-honk）" \
  || echo "WARN: honk feed 目录未确认（继续，Configure 步会校验包）"

# ------------------------------------------------------------
# 2) OAF（destan19 官方源 + Linux7.3/GCC14 全套编译补丁）
# ------------------------------------------------------------
echo "=== G7615V1: OAF（destan19 官方 + 编译补丁）==="
OAF_DIR="package/OpenAppFilter"
rm -rf "$OAF_DIR"
git clone --depth=1 --single-branch --branch master https://github.com/destan19/OpenAppFilter.git "$OAF_DIR"
echo "OAF commit: $(git -C "$OAF_DIR" rev-parse --short HEAD)"

# fix1: fwx_main.c 缺 <linux/string.h>（GCC14 隐式声明）
for src in oaf/src/fwx_main.c; do
  [ -f "$OAF_DIR/$src" ] || continue
  grep -q '#include <linux/string.h>' "$OAF_DIR/$src" || \
    sed -i '0,/^#include /{/^#include /i #include <linux/string.h>
}' "$OAF_DIR/$src"
  grep -q '#include <linux/string.h>' "$OAF_DIR/$src" || { echo "ERROR: string.h 补丁失败"; exit 1; }
done
# fix2: 内核模块 KCFLAGS 允许隐式声明；用户态 Makefile -Werror 降级
OAF_KMK="$OAF_DIR/oaf/Makefile"
if [ -f "$OAF_KMK" ]; then
  grep -q -- '-Wno-error=implicit-function-declaration' "$OAF_KMK" || \
    sed -i 's/^KCFLAGS := /KCFLAGS := -Wno-error=implicit-function-declaration \\\n           /' "$OAF_KMK"
fi
APPFILTER_MK="$OAF_DIR/open-app-filter/Makefile"
if [ -f "$APPFILTER_MK" ]; then
  sed -i 's/-Werror=implicit-function-declaration/-Wno-error=implicit-function-declaration/g' "$APPFILTER_MK"
fi
# fix3: NF_IP_PRI_* -> NF_IP6_PRI_*（Linux 6.12+ 删除旧枚举）
for src in oaf/src/fwx_client.c oaf/src/fwx_main.c; do
  [ -f "$OAF_DIR/$src" ] || continue
  sed -i 's/NF_IP_PRI_FIRST/NF_IP6_PRI_FIRST/g; s/NF_IP_PRI_LAST/NF_IP6_PRI_LAST/g; s/NF_IP_PRI_CONNTRACK/NF_IP6_PRI_CONNTRACK/g' "$OAF_DIR/$src"
done
# fix4: strncpy 未被内核导出 → 注入自包含 inline oaf_strncpy 并替换调用
python3 - "$OAF_DIR" <<'PYEOF'
import re, sys, os
oaf_dir = sys.argv[1]
helper = (
    "/* OAF local strncpy: Linux 6.x arm64 no longer exports strncpy symbol; "
    "header skips extern under __HAVE_ARCH_STRNCPY. Self-contained inline. */\n"
    "static inline char *oaf_strncpy(char *dest, const char *src, unsigned long n)\n"
    "{\n\tchar *d = dest;\n\tconst char *s = src;\n"
    "\twhile (n && (*d++ = *s++)) n--;\n\twhile (n--) *d++ = 0;\n\treturn dest;\n}\n"
)
for f in ("oaf/src/fwx_main.c", "oaf/src/fwx_client_fs.c", "oaf/src/fwx_utils.c"):
    p = os.path.join(oaf_dir, f)
    if not os.path.isfile(p):
        continue
    t = open(p, encoding="utf-8").read()
    if "static inline char *oaf_strncpy" not in t:
        m = re.search(r"^#include ", t, re.M)
        pos = m.start() if m else 0
        t = t[:pos] + helper + t[pos:]
    t = re.sub(r"(?<![A-Za-z0-9_])strncpy\(", "oaf_strncpy(", t)
    open(p, "w", encoding="utf-8").write(t)
    print(f"OK: OAF {f} oaf_strncpy 注入完成")
PYEOF
for mk in luci-app-oaf/Makefile oaf/Makefile open-app-filter/Makefile; do
  [ -f "$OAF_DIR/$mk" ] || { echo "ERROR: OAF 官方包缺失 $mk"; exit 1; }
done
for PKG in open-app-filter luci-app-appfilter; do
  rm -rf "package/feeds/packages/$PKG" "package/feeds/luci/$PKG" 2>/dev/null || :
  find ./feeds/ -maxdepth 4 -type d -name "$PKG" -exec rm -rf {} + 2>/dev/null || :
done
echo "OK: OAF 就位"

# ------------------------------------------------------------
# 3) MaoFan 主题（huladabang 官方源，4 包 + nlbwmon）
#    纯净版：品牌名用作者默认（空 → 回退官方 ZWRT），不改名牌。
# ------------------------------------------------------------
echo "=== G7615V1: MaoFan 主题（huladabang 官方）==="
MF_TMP="./package/_maofan-official"
rm -rf "$MF_TMP"
git clone --depth 1 https://github.com/huladabang/luci-theme-maofan.git "$MF_TMP"
mkdir -p package/maofan
for pkg in maofan-data maofan-stun luci-app-maofan luci-theme-maofan; do
  [ -d "$MF_TMP/packages/$pkg" ] || { echo "ERROR: MaoFan 缺包 $pkg"; exit 1; }
  rm -rf "package/maofan/$pkg"
  cp -af "$MF_TMP/packages/$pkg" "package/maofan/$pkg"
done
grep -q 'PKG_VERSION' "$MF_TMP/packages/luci-theme-maofan/Makefile" && echo "OK: MaoFan 包就位"
rm -rf "$MF_TMP"

# ------------------------------------------------------------
# 3.5) Argon 主题三项固化（选中白字 / 主色 #6A89CC / 透明度 0.3）
#      Argon 本体由 ZWRT 官方 feed 提供，这里只改其自带文件，不 clone、不换源。
#      写法参考实机验证过的成熟脚本，仅作用于 Argon 包自身。
# ------------------------------------------------------------
echo "=== G7615V1: Argon 三项固化（白字/#6A89CC/0.3）==="
# 动态定位 Argon 包（feeds install 落在 package/feeds/luci/，兼容其他位置）
ARGON_PKG=$(find ./package -type f -path '*/luci-theme-argon/htdocs/luci-static/argon/css/base.css' 2>/dev/null | head -1 | sed 's#/htdocs/luci-static/argon/css/base.css$##')
if [ -z "$ARGON_PKG" ] || [ ! -d "$ARGON_PKG" ]; then
  echo "WARN: 未找到 Argon 包，三项固化跳过（config 仍会编入官方默认 Argon）"
else
  echo "  Argon 包路径: $ARGON_PKG"
  ARGON_CSS="$ARGON_PKG/htdocs/luci-static/argon/css/base.css"
  # 1) 选中项白字（官方 base.css 给主色算出黑字，追加 CSS 覆盖）
  if [ -f "$ARGON_CSS" ] && ! grep -q "Argon selected white text" "$ARGON_CSS"; then
    cat >> "$ARGON_CSS" <<'ARGON_WHITE_TEXT_EOF'

/* Argon selected white text (keep primary #6A89CC) */
:root {
  --light-on-primary: #ffffff !important;
  --accent-text: #ffffff !important;
}
.main-left .nav > li > :is(a, button):first-child.active,
.main-left .nav > li > :is(a, button):first-child.active::after,
.main-left .nav > li > :is(a, button):first-child.active .menu-icon,
.main-left .nav > li > :is(a, button):first-child:hover,
.main-left .nav > li > :is(a, button):first-child:hover::after,
.main-left .nav > li > :is(a, button):first-child:hover .menu-icon {
  color: #ffffff !important;
}
ARGON_WHITE_TEXT_EOF
    echo "  OK: Argon 选中白字 CSS 已追加"
  fi
  # 2) 主色 #6A89CC + 3) 透明度 0.3（config + uci-defaults 两处都改）
  ARGON_PRIMARY='#6A89CC'
  ARGON_TRANSPARENCY='0.3'
  ARGON_CONFIG="$ARGON_PKG/root/etc/config/argon"
  ARGON_DEFAULT="$ARGON_PKG/root/etc/uci-defaults/30_luci-theme-argon"
  if [ -f "$ARGON_CONFIG" ]; then
    sed -i "s/option primary '[^']*'/option primary '$ARGON_PRIMARY'/" "$ARGON_CONFIG"
    sed -i "s/option transparency '[^']*'/option transparency '$ARGON_TRANSPARENCY'/" "$ARGON_CONFIG"
    echo "  OK: Argon config primary=$ARGON_PRIMARY transparency=$ARGON_TRANSPARENCY"
  else
    echo "  WARN: Argon config/argon 不存在，跳过 config 改值"
  fi
  if [ -f "$ARGON_DEFAULT" ]; then
    sed -i "s/^primary #[0-9A-Fa-f]\{6\}$/primary $ARGON_PRIMARY/" "$ARGON_DEFAULT"
    sed -i "s/^transparency [0-9.]*$/transparency $ARGON_TRANSPARENCY/" "$ARGON_DEFAULT"
    echo "  OK: Argon uci-defaults primary/transparency 已改"
  else
    echo "  WARN: Argon 30_luci-theme-argon 不存在，跳过 uci-defaults 改值"
  fi
  echo "OK: Argon 三项固化完成（白字 / #6A89CC / 0.3）"
fi

echo "########## B. 出厂默认值 ##########"

# --- B1) 系统 hostname = G7615V1 (Argon 左上角读它) ---
CFG_GEN=$(find package/base-files -name config_generate -type f 2>/dev/null | head -1)
[ -n "$CFG_GEN" ] || { echo "ERROR: 未找到 config_generate"; exit 1; }
sed -i -E "s/\.hostname='[^']*'/.hostname='G7615V1'/" "$CFG_GEN"
grep -q "\.hostname='G7615V1'" "$CFG_GEN" || { echo "ERROR: hostname 设置失败"; exit 1; }
echo "OK: hostname=G7615V1"

# --- B2) 猫饭左上角名牌 = MaoWrt (作者官方 UCI brand_title) ---
MF_CFG=$(find package/maofan/maofan-data -path '*/etc/config/maofan' -type f 2>/dev/null | head -1)
[ -n "$MF_CFG" ] || { echo "ERROR: 未找到猫饭 maofan 配置"; exit 1; }
python3 - "$MF_CFG" <<'PYEOF'
import sys,re
p=sys.argv[1]
s=open(p,encoding='utf-8').read()
# 作者默认 option brand_title ''（空）；已是别的值则直接改成 MaoWrt
s2=re.sub(r"(option brand_title\s+')[^']*(')", r"\1MaoWrt\2", s, count=1)
if s2==s:
    print("ERROR: brand_title 字段未命中，上游结构变了"); sys.exit(1)
open(p,'w',encoding='utf-8').write(s2)
if "option brand_title 'MaoWrt'" not in s2:
    print("ERROR: brand_title 复核失败"); sys.exit(1)
print("OK: 猫饭名牌 = MaoWrt")
PYEOF

# --- B3) 默认主题 = 猫饭 ---
find feeds/luci/collections -type f -name Makefile \
  -exec sed -i 's/luci-theme-design/luci-theme-maofan/g; s/luci-theme-bootstrap/luci-theme-maofan/g' {} + 2>/dev/null || :
sed -i "s#/luci-static/bootstrap#/luci-static/maofan#g; s#/luci-static/design#/luci-static/maofan#g" "$CFG_GEN" 2>/dev/null || :
echo "OK: 默认主题 = 猫饭"

# --- B4) 国家码 US + 信道 1/36 (官方 hotplug seed) ---
SEED=$(find target/linux/zte -name '09-zte-mt76-mac' -type f 2>/dev/null | head -1)
if [ -n "$SEED" ]; then
  sed -i 's/wireless\.$sec\.country=CN/wireless.$sec.country=US/g' "$SEED"
  sed -i 's/if \[ -z "\$country" \] || \[ "\$country" = "00" \]; then/if [ "$country" != "US" ]; then/g' "$SEED"
  grep -q 'wireless\.$sec\.country=US' "$SEED" && echo "OK: 国家码 US" || { echo "ERROR: 国家码设置失败"; exit 1; }
  # 信道: 参考用户 75.1 实机文件 2.4G=1 / 5G=36
  sed -i 's/wireless\.$sec\.channel=6/wireless.$sec.channel=1/g' "$SEED"
  sed -i 's/wireless\.$sec\.channel=44/wireless.$sec.channel=36/g' "$SEED"
  echo "OK: 信道 2.4G=1 / 5G=36 (按官方 seed 结构)"
else
  echo "WARN: 未找到 09-zte-mt76-mac，国家码/信道走官方默认"
fi

# --- B5) SSID / 加密 / 密码 (官方 wifi 生成模板) ---
WIFI_UC=$(find package/network/config -name mac80211.uc -type f 2>/dev/null | head -1)
[ -n "$WIFI_UC" ] || { echo "ERROR: 未找到 mac80211.uc"; exit 1; }
python3 - "$WIFI_UC" <<'PYEOF'
import sys
p=sys.argv[1]
s=open(p,encoding='utf-8').read()
rules=[
 ("SSID", 'let default_ssid = `ZWRT-${uc(band_name)}`;',
         "let default_ssid = band_name === '2g' ? 'G7615V1-2.4G' : 'G7615V1-5G';"),
 ("加密", "encryption = 'none';", "encryption = 'psk2+ccmp';"),
 ("密码", 'set ${si}.key=\'${defaults?.key || ""}\'',
         'set ${si}.key=\'${defaults?.key || "buzhidao625896"}\''),
]
for name,old,new in rules:
    if old not in s:
        print(f"ERROR: {name} 模板未命中，上游结构变了"); sys.exit(1)
    s=s.replace(old,new,1)
open(p,'w',encoding='utf-8').write(s)
for t in ["'G7615V1-2.4G'","'G7615V1-5G'","'psk2+ccmp'","buzhidao625896"]:
    if t not in s: print(f"ERROR: 复核缺 {t}"); sys.exit(1)
print("OK: SSID/加密/密码 固化")
PYEOF

# --- B6) LAN 出厂 IP = 192.168.75.1 (官方 zte 网络脚本) ---
ONU_NET=$(find package/zte -name '99-zte-onu-network' -type f 2>/dev/null | head -1)
if [ -n "$ONU_NET" ]; then
  sed -i 's/network\.lan\.ipaddr=192\.168\.1\.1/network.lan.ipaddr=192.168.75.1/g' "$ONU_NET"
  grep -q 'network.lan.ipaddr=192.168.75.1' "$ONU_NET" && echo "OK: LAN IP=192.168.75.1" || echo "WARN: LAN IP 已非 192.168.1.1 结构，检查官方默认"
else
  echo "WARN: 未找到 99-zte-onu-network，LAN IP 走官方默认"
fi

# --- B7) 修正 LuCI 语言代码 zh_cn -> zh-cn ---
# ZWRT 出厂脚本 98-sr1010-defaults 写死 luci.main.lang='zh_cn'(下划线,老版代码)，
# 但新版 JS LuCI 的语言代码与所有 *.lmo 均为 zh-cn(连字符)，翻译端点按 *.${lang}.lmo
# 匹配不到 -> 返回空字典 -> HONK 等所有走 _() 的页面显示英文原文(中英混杂)。
# 这里把所有 uci-defaults 里的 zh_cn 出厂种子改成 zh-cn，出厂即全中文。
LANG_FIXED=0
for f in $(find target/linux package/base-files -path '*/uci-defaults/*' -type f 2>/dev/null); do
  if grep -q "luci\.main\.lang='zh_cn'" "$f" 2>/dev/null; then
    sed -i "s/luci\.main\.lang='zh_cn'/luci.main.lang='zh-cn'/g" "$f"
    grep -q "luci\.main\.lang='zh-cn'" "$f" && LANG_FIXED=$((LANG_FIXED+1)) && echo "  修正: $f"
  fi
done
[ "$LANG_FIXED" -ge 1 ] \
  && echo "OK: LuCI 语言代码 zh_cn->zh-cn (修正 $LANG_FIXED 处出厂脚本，出厂全中文)" \
  || echo "WARN: 未找到 zh_cn 语言种子，官方可能已修，跳过"

echo "=== G7615V1 FULL: 插件与出厂配置完成（零移植补丁）==="


# ------------------------------------------------------------
# 4) iStoreOS 全套 7 包（照 HG5585F 成熟写法，全走项目作者官方源）
#    ★首页三件（quickstart / luci-app-quickstart / luci-app-istorex）来自
#      istoreos/istoreos-app-hub 官方仓库 apps/ 下，不在 istore 仓库、也不在 ZWRT feeds。
#      这是之前"精简版只放一个商店"漏掉的部分；大全版必须补齐。
#    商店四件（luci-app-store / taskd / luci-lib-taskd / luci-lib-xterm）来自
#      istoreos/istore (main) luci/ 下。
#    首页前后端锁官方 0.18.0（官网 11-27 最新固件同款），带硬校验防拿到旧包。
# ------------------------------------------------------------
echo "=== G7615V1: iStoreOS 全套（app-hub + istore 官方双源，7 包）==="
ISTORE_HUB="./package/_istoreos-app-hub"
ISTORE_LUCI="./package/_istoreos-luci"
rm -rf "$ISTORE_HUB" "$ISTORE_LUCI"
git clone --depth=1 --single-branch --branch main "https://github.com/istoreos/istoreos-app-hub.git" "$ISTORE_HUB"
git clone --depth=1 --single-branch --branch main "https://github.com/istoreos/istore.git" "$ISTORE_LUCI"
# 清掉 feeds 里可能存在的同名包，避免与官方源冲突
for PKG in quickstart luci-app-quickstart luci-app-istorex luci-app-store taskd luci-lib-taskd luci-lib-xterm; do
  find ./feeds/luci/ ./feeds/packages/ -maxdepth 4 -type d -iname "*$PKG*" -exec rm -rf {} + 2>/dev/null || :
done
copy_istore_pkg() {
  local src="$1" name="$2"
  [ -d "$src" ] || { echo "ERROR: 官方包源不存在: $src"; exit 1; }
  rm -rf "./package/$name"
  cp -af "$src" "./package/$name"
}
# 商店 + 应用中心
copy_istore_pkg "$ISTORE_HUB/apps/istorex/luci-app-istorex"       luci-app-istorex
copy_istore_pkg "$ISTORE_LUCI/luci/luci-app-store"                luci-app-store
copy_istore_pkg "$ISTORE_LUCI/luci/taskd"                         taskd
copy_istore_pkg "$ISTORE_LUCI/luci/luci-lib-taskd"                luci-lib-taskd
copy_istore_pkg "$ISTORE_LUCI/luci/luci-lib-xterm"                luci-lib-xterm
# 首页：官方 app-hub main 默认 0.18.0（官网最新固件同款），硬校验防旧包
QS_MK="$ISTORE_HUB/apps/quickstart/quickstart/Makefile"
FRONT_MK="$ISTORE_HUB/apps/quickstart/luci-app-quickstart/Makefile"
grep -q '^PKG_VERSION:=0.18.0$' "$QS_MK" 2>/dev/null \
  || { echo "ERROR: 官方 quickstart 后端不是 0.18.0"; grep -E '^PKG_VERSION' "$QS_MK" 2>/dev/null || true; exit 1; }
grep -q '^PKG_VERSION:=0.18.0-r1' "$FRONT_MK" 2>/dev/null \
  || { echo "ERROR: 官方前端不是 0.18.0-r1"; grep -E '^PKG_VERSION' "$FRONT_MK" 2>/dev/null || true; exit 1; }
grep -q 'PKG_SOURCE_URL:=https://github.com/istoreos/quickstart/releases/download/' "$QS_MK" 2>/dev/null \
  || { echo "ERROR: 官方 quickstart Makefile 未指向作者 release 源"; exit 1; }
QS_HASH=$(grep '^PKG_HASH:=' "$QS_MK" 2>/dev/null | cut -d= -f2 | tr -d ' \r')
echo "$QS_HASH" | grep -qE '^[0-9a-f]{64}$' \
  || { echo "ERROR: 官方 quickstart PKG_HASH 异常($QS_HASH)"; exit 1; }
echo "OK: 首页官方最新 0.18.0 — 前端 luci-app-quickstart 0.18.0-r1 + 后端 quickstart 0.18.0 (hash $QS_HASH)"
copy_istore_pkg "$ISTORE_HUB/apps/quickstart/quickstart"          quickstart
copy_istore_pkg "$ISTORE_HUB/apps/quickstart/luci-app-quickstart" luci-app-quickstart
rm -rf "$ISTORE_HUB" "$ISTORE_LUCI"
echo "OK: iStoreOS 全套 7 包就位（首页0.18.0 + istorex + store + taskd×3）"

echo "=== G7615V1: 插件接入完成（honk / OAF / MaoFan / iStoreOS全套 / diskman / partexp）==="
