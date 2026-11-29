#!/system/bin/sh
# ============================================================
# full_restore.sh — 机型伪装「完整还原」脚本（标准模板 v3.0）
#
# 【为什么需要 v3】
#   Android 11+ 起，ro.product.model / brand 等主属性不再是
#   单一 build.prop 里的定义，而是由分区副本按
#   ro.product.property_source_order（如 odm,vendor,product,system_ext,system）
#   合成出来的「虚拟属性」，实际值只存在于内存中。
#
#   因此还原必须：
#     ① 从各分区 build.prop 读取 ro.product.<分区>.model 作为原厂值
#     ② 按 property_source_order 优先级选取
#     ③ ro.build.display.id 从 /system/build.prop 读（唯一权威）
#     ④ 显式写回全部属性，并清理 AppOps 指纹残留文件
#
# 用法：
#   sh full_restore.sh                  # 从分区自动读取原厂值
#   sh full_restore.sh <备份文件路径>    # 用指定备份文件
# ============================================================

RP=/data/adb/ksu/bin/resetprop
if [ ! -x "$RP" ]; then
  RP=$(command -v resetprop 2>/dev/null)
fi
if [ -z "$RP" ] || [ ! -x "$RP" ]; then
  echo "!! 找不到 resetprop，请确认 KSU 正常"
  exit 1
fi

PROP_FILES="/odm/build.prop /vendor/build.prop /product/build.prop /system_ext/build.prop /system/build.prop /system/system/build.prop"
APPOPS_DIR="/data/system/appops/zteExtra"

echo "=========================================="
echo "    机型伪装 完整还原 v3.0"
echo "=========================================="
echo "resetprop : $RP"
echo ""

if [ -n "$1" ] && [ -f "$1" ]; then
  SRC="$1"
  echo "原厂值来源：指定备份 $SRC"
else
  SRC="AUTO"
  echo "原厂值来源：系统分区 build.prop（自动推导）"
fi
echo ""

# ---------- 工具函数 ----------

# 从所有分区 build.prop 中找到某个 key 的第一个非空定义
prop_lookup() {
  _k="$1"
  for _f in $PROP_FILES; do
    [ -f "$_f" ] || continue
    _v=$(grep -m1 "^${_k}=" "$_f" 2>/dev/null | cut -d= -f2-)
    if [ -n "$_v" ]; then
      echo "$_v"
      return 0
    fi
  done
  return 1
}

# 从备份文件读取
bak_lookup() {
  _k="$1"
  [ "$SRC" = "AUTO" ] && return 1
  grep -m1 "^\[${_k}\]: \[" "$SRC" 2>/dev/null | sed 's/^\[[^]]*\]: \[//; s/\]$//'
}

# 获取原厂机型值：按 property_source_order 分区副本 → 备份 → 当前值
get_product_orig() {
  _field="$1"    # model / device / name / brand / manufacturer
  _cur=$(getprop "ro.product.${_field}")
  _order=$(getprop ro.product.property_source_order)
  [ -z "$_order" ] && _order="odm,vendor,product,system_ext,system"

  echo "$_order" | tr ',' '\n' | while read -r _part; do
    [ -z "$_part" ] && continue
    _v=$(prop_lookup "ro.product.${_part}.${_field}")
    if [ -n "$_v" ]; then
      echo "$_v"
      return 0
    fi
  done
}

# 简单取原厂值（指纹、版本号等全局属性）
get_global_orig() {
  _k="$1"
  _v=$(prop_lookup "$_k")
  if [ -n "$_v" ]; then echo "$_v"; return 0; fi
  _v=$(bak_lookup "$_k")
  if [ -n "$_v" ]; then echo "$_v"; return 0; fi
  getprop "$_k"
}

# ---------- 步骤 1：采集原厂值 ----------
echo "[1/6] 采集原厂值"
echo ""

ORIG_MODEL=$(get_product_orig model)
ORIG_DEVICE=$(get_product_orig device)
ORIG_NAME=$(get_product_orig name)
ORIG_BRAND=$(get_product_orig brand)
ORIG_MFR=$(get_product_orig manufacturer)

ORIG_FP=$(get_global_orig ro.build.fingerprint)
ORIG_DISPLAY=$(get_global_orig ro.build.display.id)
ORIG_INCR=$(get_global_orig ro.build.version.incremental)

# 兜底
[ -z "$ORIG_DEVICE" ] && ORIG_DEVICE="$ORIG_MODEL"
[ -z "$ORIG_NAME" ] && ORIG_NAME="$ORIG_MODEL"
[ -z "$ORIG_MFR" ] && ORIG_MFR="$ORIG_BRAND"
[ -z "$ORIG_DISPLAY" ] && ORIG_DISPLAY=$(getprop ro.build.id)

echo "  model       = $ORIG_MODEL      (当前 $(getprop ro.product.model))"
echo "  device      = $ORIG_DEVICE      (当前 $(getprop ro.product.device))"
echo "  name        = $ORIG_NAME      (当前 $(getprop ro.product.name))"
echo "  brand       = $ORIG_BRAND      (当前 $(getprop ro.product.brand))"
echo "  manufacturer= $ORIG_MFR      (当前 $(getprop ro.product.manufacturer))"
echo "  fingerprint = $ORIG_FP"
echo "  display.id  = $ORIG_DISPLAY      (当前 $(getprop ro.build.display.id))"
echo "  incremental = $ORIG_INCR"

if [ -z "$ORIG_MODEL" ] || [ -z "$ORIG_BRAND" ]; then
  echo ""
  echo "!! 严重错误：无法确定原厂 model/brand，已中止"
  echo "!! 请手动指定备份：sh full_restore.sh <备份路径>"
  exit 1
fi

# ---------- 步骤 2：还原各分区副本 ----------
echo ""
echo "[2/6] 还原各分区副本机型属性"

for p in '' .system .system_ext .odm .vendor .vendor_dlkm .product .system_dlkm .bootimage; do
  "$RP" -n "ro.product${p}.model" "$ORIG_MODEL"
  "$RP" -n "ro.product${p}.device" "$ORIG_DEVICE"
  "$RP" -n "ro.product${p}.name" "$ORIG_NAME"
  "$RP" -n "ro.product${p}.brand" "$ORIG_BRAND"
  "$RP" -n "ro.product${p}.manufacturer" "$ORIG_MFR"
  _pp="$p"
  [ -z "$_pp" ] && _pp="根"
  echo "  [$_pp] 5 项已写入"
done

# ---------- 步骤 3：还原指纹 ----------
echo ""
echo "[3/6] 还原指纹属性"

"$RP" -n ro.build.fingerprint "$ORIG_FP"
"$RP" -n ro.product.build.fingerprint "$ORIG_FP"
"$RP" -n ro.system.build.fingerprint "$ORIG_FP"
"$RP" -n ro.system_ext.build.fingerprint "$ORIG_FP"
echo "  4 项指纹已写入"

# ---------- 步骤 4：还原版本号 ----------
echo ""
echo "[4/6] 还原版本号属性  <<< 旧版 v1 漏掉的部分"

"$RP" -n ro.build.display.id "$ORIG_DISPLAY"
"$RP" -n ro.build.version.incremental "$ORIG_INCR"
"$RP" -n ro.product.build.version.incremental "$ORIG_INCR"
"$RP" -n ro.system.build.version.incremental "$ORIG_INCR"
echo "  ro.build.display.id           = $(getprop ro.build.display.id)"
echo "  ro.build.version.incremental  = $(getprop ro.build.version.incremental)"

# ---------- 步骤 5：清理 AppOps 伪装残留 ----------
echo ""
echo "[5/6] 清理 AppOps 伪装指纹残留  <<< 旧版完全没做"

if [ -d "$APPOPS_DIR" ]; then
  SAFE_FP=$(echo "$ORIG_FP" | tr -cd 'A-Za-z0-9')
  echo "  正确指纹标识前 40 位：$(echo "$SAFE_FP" | cut -c1-40)"

  CLEANED=0
  for f in "$APPOPS_DIR"/*.xml; do
    [ -f "$f" ] || continue
    base=$(basename "$f")
    case "$base" in
      ZteAppOpsPerm_*)
        fps="${base#ZteAppOpsPerm_}"
        fps="${fps%_Last.xml}"
        fps="${fps%.xml}"
        if [ "$fps" != "$SAFE_FP" ]; then
          if echo "$fps" | grep -qiE 'oneplus|pyb|oxygen|coloros|reddevil|redmagic1[0-9]'; then
            rm -f "$f"
            echo "  已删伪装残留：$base"
            CLEANED=$((CLEANED+1))
          fi
        fi
        ;;
    esac
  done
  echo "  AppOps 清理数量：$CLEANED"
else
  echo "  AppOps 目录不存在，跳过"
fi

# ---------- 步骤 6：清理模块与日志 ----------
echo ""
echo "[6/6] 清理 KSU 模块与日志"

for m in /data/adb/modules/*; do
  [ -d "$m" ] || continue
  name=$(basename "$m")
  case "$name" in
    *spoof*)
      rm -rf "$m"
      echo "  已删模块：$name"
      ;;
  esac
done

rm -f /data/local/tmp/*_spoof.log 2>/dev/null
echo "  日志已清"

# ---------- 最终校验 ----------
echo ""
echo "=========================================="
echo "    还原后校验"
echo "=========================================="
FAIL=0
for pair in "ro.product.model|$ORIG_MODEL" \
            "ro.product.device|$ORIG_DEVICE" \
            "ro.product.name|$ORIG_NAME" \
            "ro.product.brand|$ORIG_BRAND" \
            "ro.product.manufacturer|$ORIG_MFR" \
            "ro.build.fingerprint|$ORIG_FP" \
            "ro.build.display.id|$ORIG_DISPLAY" \
            "ro.build.version.incremental|$ORIG_INCR"; do
  k="${pair%%|*}"
  exp="${pair#*|}"
  cur=$(getprop "$k")
  if [ "$cur" = "$exp" ]; then
    echo "  OK   $k = $cur"
  else
    echo "  DIFF $k"
    echo "        当前: $cur"
    echo "        期望: $exp"
    FAIL=$((FAIL+1))
  fi
done

echo ""
if [ "$FAIL" = "0" ]; then
  echo "  全部一致 ✅"
else
  echo "  有 $FAIL 项不一致，请检查"
fi

echo ""
echo "残留扫描："
echo "  OnePlus/PYB110 属性命中 = $(getprop | grep -icE 'oneplus|pyb110')"
echo "  红魔11/12 属性命中      = $(getprop | grep -icE 'nx809j|nx819j|reddevil')"
echo "  模块目录剩余           = $(ls /data/adb/modules/ 2>/dev/null | wc -l) 个"
echo ""
echo "RESTORE_DONE"