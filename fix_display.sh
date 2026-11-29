#!/system/bin/sh
RP=/data/adb/ksu/bin/resetprop
[ -x "$RP" ] || RP=resetprop

echo "=== 修改前 ==="
getprop ro.build.display.id

"$RP" -n ro.build.display.id RedMagicOS10.0.12 2>&1

echo "=== 修改后 ==="
getprop ro.build.display.id

echo "EXIT_OK"