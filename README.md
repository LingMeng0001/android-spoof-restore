# Android Spoof Restore

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-Android%208.0%2B-green.svg)]()
[![Root: KernelSU](https://img.shields.io/badge/Root-KernelSU-blue.svg)]()
[![Version](https://img.shields.io/badge/Version-v3.0-orange.svg)]()

机型伪装的完整备份与还原工具包。

针对机型伪装模块卸载后系统属性残留的问题，提供属性备份、完整还原与残留痕迹清理。

---

## 一、设计背景

在红魔 11、红魔 12、一加 16 三台设备上执行伪装与卸载测试后，确认早期还原方案存在三项缺陷：

| 缺陷 | 后果 | v3 的处理方式 |
|---|---|---|
| `ro.build.display.id` 不在备份范围内 | 卸载后版本号停留在伪装值（显示 `AQ3A.240812.002` 而非 `RedMagicOS10.0.12`） | 从 `/system/build.prop` 直接读取原值 |
| AppOps 指纹文件未清理 | `/data/system/appops/zteExtra/` 下残留以伪装指纹命名的 XML 文件，暴露伪装记录 | 自动扫描并按伪装关键字清理 |
| 认为重启后属性会自动回落 | `resetprop` 写入的值不会自行失效，必须显式写回 | 全部属性逐一执行 `resetprop -n` |

---

## 二、核心原理

### 2.1 属性备份不能依赖 `getprop`

```
getprop ro.product.model
        ↓
   读取内存属性表
        ↓
   resetprop 改写后该表已被污染
        ↓
   备份结果为伪装值
```

正确做法是直接读取分区文件：

```sh
# 从 /system/build.prop、/vendor/build.prop 等文件读取原值
_orig=$(grep -m1 '^ro.product.model=' /system/build.prop | cut -d= -f2-)
```

| 数据来源 | 可信度 | 说明 |
|---|---|---|
| `getprop` | 不可信 | 内存层，可能已被改写 |
| `/system/build.prop` | 可信 | 只读分区，原始定义 |
| `/vendor/build.prop` | 可信 | 同上 |
| `/odm/build.prop` | 可信 | 同上 |
| `/product/build.prop` | 可信 | 同上 |

### 2.2 `resetprop` 写入值的生命周期

常见误解是认为 `resetprop` 仅操作内存，因此无需处理。实际情况取决于卸载后是否重启：

| 场景 | 是否自动恢复 |
|---|---|
| 重启设备 | 会恢复，内存属性表重新初始化 |
| 卸载模块后不重启 | 不会恢复，属性仍为伪装值 |
| 卸载模块后重启 | 会恢复 |

因此在卸载至重启之间，任何读取设备属性的应用都会获得伪装值。`uninstall.sh` 必须在卸载瞬间写回真实值。

### 2.3 AppOps 残留的产生原因

Android 的 AppOps 服务在运行时会将以设备指纹派生的标识写入 XML：

```
/data/system/appops/
├── zteExtra/
│   └── <fingerprint_hash>.xml      ← 以伪装后的指纹命名
└── ...
```

卸载模块不会删除这些文件。其影响为：

- 文件名即为伪装机型的指纹哈希
- 具备 root 权限的工具或取证软件可直接识别伪装行为
- 部分安全类应用会检查该目录

处理方式是在还原时扫描并删除：

```sh
# 扫描 appops 目录下所有 xml，检查内容中是否包含伪装关键字
for f in /data/system/appops/*/*.xml; do
  if grep -q "$SPOOF_KEYWORD" "$f" 2>/dev/null; then
    rm -f "$f"
  fi
done
```

---

## 三、脚本分工

### 3.1 `backup_props.sh`：伪装前运行

需在安装任何伪装模块之前执行。

| 项目 | 内容 |
|---|---|
| 运行时机 | 安装伪装模块之前 |
| 输出位置 | `/sdcard/红魔本机/原机型参数备份/prop_full_backup_<时间戳>_<机型>.txt` |
| 数据来源 | 直接读取分区 `build.prop` 文件 |
| 包含内容 | model / device / name / brand / fingerprint / display.id，8 个分区副本全部采集 |

输出文件格式：

```
ORIG_MODEL=NX729J
ORIG_DEVICE=NX729J
ORIG_NAME=NX729J
ORIG_BRAND=nubia
ORIG_DISPLAY_ID=RedMagicOS10.0.12
ORIG_FP=nubia/NX729J/NX729J:15/AQ3A.../user/release-keys
...
```

该文件是还原时唯一可确认原厂参数的依据，应妥善保管。

### 3.2 `full_restore.sh`：卸载前运行

模块自带的 `uninstall.sh` 可完成基础还原，本脚本提供更完整的还原覆盖。

| 项目 | 内容 |
|---|---|
| 运行时机 | 卸载伪装模块之前，或卸载后立即执行 |
| 取值优先级 | 备份文件 → 分区 `build.prop` 现场采集 → 兜底默认值 |
| 执行步骤 | 见下表 |

| 步骤 | 动作 |
|---|---|
| 1 | 采集原厂值 |
| 2 | 还原 8 个分区副本（model / device / name） |
| 3 | 还原指纹（`ro.build.fingerprint` + `ro.product.build.fingerprint`） |
| 4 | 还原版本号（`ro.build.display.id`） |
| 5 | 清理 AppOps 伪装残留 |
| 6 | 清理模块目录与日志 |
| 末 | 逐项 `getprop` 比对校验 |

### 3.3 `fix_display.sh`：应急修复

仅修复 `ro.build.display.id` 单个属性。

适用于模块已卸载但版本号仍为错值的场景。

```sh
#!/system/bin/sh
RP=/data/adb/ksu/bin/resetprop
[ -x "$RP" ] || RP=resetprop

echo "=== 修改前 ==="
getprop ro.build.display.id

"$RP" -n ro.build.display.id RedMagicOS10.0.12 2>&1

echo "=== 修改后 ==="
getprop ro.build.display.id
```

脚本中的 `RedMagicOS10.0.12` 为示例值，使用前需替换为设备真实版本号。

---

## 四、使用流程

### 完整流程

```sh
# ① 安装伪装模块之前，先执行备份
su -c 'sh backup_props.sh'

# ② 确认备份文件已生成
cat /sdcard/红魔本机/原机型参数备份/prop_full_backup_*.txt

# ③ 安装伪装模块
#    ...

# ④ 需要恢复时，先执行完整还原
su -c 'sh full_restore.sh'

# ⑤ 从模块管理器卸载伪装模块
# ⑥ 重启设备
```

### 仅版本号异常

```sh
# 修改 fix_display.sh 中的目标值后执行
su -c 'sh fix_display.sh'
```

---

## 五、环境要求

| 项目 | 要求 |
|---|---|
| Android | 8.0+ |
| Root | KernelSU（LKM / GKI）或 Magisk，需提供 `resetprop` |
| resetprop 路径 | `/data/adb/ksu/bin/resetprop` 或 PATH 中的 `resetprop` |
| 已测试设备 | 红魔 8S Pro+（NX729J）、红魔 11 Pro+（NX809J） |

其他品牌未测试。不同厂商的 `ro.product.*` 副本数量不同，脚本中的 8 个分区为红魔 / 中兴系实测结果，其他品牌可能存在缺失或多余项。

---

## 六、风险提示

| 风险 | 说明 |
|---|---|
| 属性错误可导致开机失败 | 改写 `ro.hardware` 等属性可能造成黑屏。本工具仅修改 product 类属性，不涉及硬件相关属性 |
| 备份文件丢失 | 备份丢失后只能依赖分区文件现场采集；若分区文件同样被改写，则无法还原 |
| AppOps 误删 | 清理逻辑基于关键字匹配，判定条件过宽时可能删除无关 XML |
| 不适用于写分区型伪装 | 本工具针对内存属性型伪装（resetprop），对直接改写分区的方案无效 |

使用前需完成备份。本工具按现状提供，使用者自行承担风险。

---

## 七、文件说明

| 文件 | 行数 | 作用 |
|---|---:|---|
| `backup_props.sh` | 约 80 | 伪装前备份，读取分区文件而非内存 |
| `full_restore.sh` | 约 230 | 完整还原（6 步 + 最终校验） |
| `fix_display.sh` | 12 | 应急修复 `ro.build.display.id` |

---

## 八、许可

[MIT](LICENSE) © 2026 LM

---

## 相关项目

| 项目 | 说明 |
|---|---|
| [android-memory-recycle](https://github.com/LingMeng0001/android-memory-recycle) | 内存回收模块（KernelSU LKM） |
| [android-device-spoof](https://github.com/LingMeng0001/android-device-spoof) | 机型伪装模块（KernelSU LKM） |
| [android-spoof-restore](https://github.com/LingMeng0001/android-spoof-restore) | 伪装备份与还原工具 |
| [android-login-snapshot](https://github.com/LingMeng0001/android-login-snapshot) | App 登录态快照 |
| [android-remote-actions](https://github.com/LingMeng0001/android-remote-actions) | 服务端下发指令框架 |
| [dex-toolkit](https://github.com/LingMeng0001/dex-toolkit) | DEX 静态分析工具集 |
