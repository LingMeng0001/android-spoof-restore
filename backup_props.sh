#!/system/bin/sh
# ============================================================
# backup_props.sh — 机型伪装前的「完整备份」脚本
# 作用：从系统分区 build.prop 直接读取原厂值，不靠 getprop
#       （getprop 读到的是内存层，可能已被 resetprop 污染）
# 用法：sh backup_props.sh
# ============================================================

OUT_DIR="/sdcard/红魔本机/原机型参数备份"
mkdir -p "$OUT_DIR"

# 当前机型代号（从内存属性读，仅用于命名）
CUR_MODEL=$(getprop ro.product.model)
TS=$(date +%Y%m%d_%H%M%S)
OUT="$OUT_DIR/prop_full_backup_${TS}_${CUR_MODEL}.txt"

echo "=== 开始完整备份 ==="
echo "输出文件：$OUT"

{
  echo "# ============================================"
  echo "# 机型伪装完整备份"
  echo "# 生成时间：$(date '+%Y-%m-%d %H:%M:%S')"
  echo "# 备份时 model=$CUR_MODEL"
  echo "# 注意：本文件值取自系统分区 build.prop（原厂值）"
  echo "# ============================================"
  echo ""

  echo "### [1] 核心机型属性（内存层当前值）"
  for k in ro.product.model ro.product.device ro.product.name \
           ro.product.brand ro.product.manufacturer \
           ro.build.fingerprint ro.build.display.id \
           ro.build.version.incremental ro.build.id ro.system.build.id \
           ro.product.marketname ro.product.build.id \
           ro.product.build.version.incremental; do
    echo "[$k]: [$(getprop $k)]"
  done
  echo ""

  echo "### [2] 各分区副本（内存层当前值）"
  for p in '' .system .system_ext .odm .vendor .vendor_dlkm .product .system_dlkm .bootimage; do
    for f in model device name brand manufacturer build.fingerprint build.id build.version.incremental; do
      v=$(getprop "ro.product${p}.${f}")
      [ -n "$v" ] && echo "[ro.product${p}.${f}]: [$v]"
    done
  done
  echo ""

  echo "### [3] 系统分区 build.prop 原始定义（备份脚本无法修改的真实来源）"
  for f in /system/build.prop /vendor/build.prop /product/build.prop \
           /odm/build.prop /system/system/build.prop /system_ext/build.prop; do
    if [ -f "$f" ]; then
      echo "--- FILE: $f ---"
      grep -E '^ro\.(product|build)\.(model|device|name|brand|manufacturer|fingerprint|display\.id|version\.incremental)=' "$f" 2>/dev/null
      grep -E '^ro\.(product\.(system|system_ext|odm|vendor|vendor_dlkm|product)\.(model|device|name|brand|manufacturer))=' "$f" 2>/dev/null
    fi
  done
  echo ""

  echo "### [4] 关键原厂值速查（还原时直接照抄这几行）"
  echo "# ro.build.display.id 的权威来源是 /system/build.prop，不是 getprop"
  DISPID=$(grep -m1 '^ro.build.display.id=' /system/build.prop 2>/dev/null | cut -d= -f2-)
  echo "ORIG_DISPLAY_ID=${DISPID}"

  echo ""
  echo "### [5] 系统标识"
  echo "SDK=$(getprop ro.build.version.sdk)"
  echo "RELEASE=$(getprop ro.build.version.release)"
  echo "PLATFORM=$(getprop ro.board.platform)"
  echo "HARDWARE=$(getprop ro.hardware)"
  echo "EGL=$(getprop ro.hardware.egl)"

} > "$OUT" 2>&1

echo "=== 备份完成 ==="
wc -l "$OUT"
echo ""
echo "=== 关键校验 ==="
grep -E 'ORIG_DISPLAY_ID|ro.product.model\]|ro.product.brand\]' "$OUT"
echo ""
echo "EXIT_OK"
