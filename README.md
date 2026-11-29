# Android Spoof Restore

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-Android%208.0%2B-green.svg)]()
[![Root: KernelSU](https://img.shields.io/badge/Root-KernelSU-blue.svg)]()
[![Version](https://img.shields.io/badge/Version-v3.0-orange.svg)]()

机型伪装的**完整备份与还原工具包**。

用来解决一个很多人踩过的坑：**装了机型伪装模块，卸载后发现系统没干净。**

---

## 一、为什么需要这套工具

2026-11-18 ~ 11-19 连续做了三台机型的伪装（红魔 11 / 红魔 12 / 一加 16），卸载后发现**旧还原方案有三个致命缺陷**：

| # | 缺陷 | 后果 | v3 修正 |
|---|---|---|---|
| ① | `ro.build.display.id` 不在备份里 | 卸载后版本号停在错值（显示 `AQ3A.240812.002` 而非 `RedMagicOS10.0.12`） | 从 `/system/build.prop` 直读原值 |
| ② | AppOps 指纹文件没清 | `/data/system/appops/zteExtra/` 里留下以伪装指纹命名的 XML，**暴露伪装机型** | 自动扫描并按伪装关键字清理 |
| ③ | 以为"重启会自动回落" | 实际 `resetprop` 改的值**不会自己弹回**，必须显式写回 | 全部属性逐一显式 `resetprop -n` |

---

## 二、核心原理

### 2.1 为什么不能靠 `getprop` 备份

```
getprop ro.product.model
        ↓
   读的是内存属性表
        ↓
   resetprop 改过之后就污染了
        ↓
   备份下来的是"假值"
```

**正确做法：直接从分区文件读。**

```sh
# 从 /system/build.prop、/vendor/build.prop 等文件里 grep 原值
_orig=$(grep -m1 '^ro.product.model=' /system/build.prop | cut -d= -f2-)
```

| 数据来源 | 可信度 | 说明 |
|---|---|---|
| `getprop` | ❌ 不可信 | 内存层，可能已被改写 |
| `/system/build.prop` | ✅ 可信 | 只读分区，原始定义 |
| `/vendor/build.prop` | ✅ 可信 | 同上 |
| `/odm/build.prop` | ✅ 可信 | 同上 |
| `/product/build.prop` | ✅ 可信 | 同上 |

### 2.2 为什么 `resetprop` 改的值不会自动恢复

很多人的误解：

> 「resetprop 是内存操作，重启就没了，不用管。」

**这个理解只对了一半。**

| 场景 | 是否自动恢复 |
|---|---|
| 重启手机 | ✅ 会恢复（内存清空） |
| 卸载模块后**不重启** | ❌ **不会恢复**，属性还是假值 |
| 卸载模块后重启 | ✅ 会恢复 |

所以**卸载时如果不显式写回真实值，在重启之前属性一直是假的**。这期间的任何 App 检查都会看到假机型。

`uninstall.sh` 必须做到：**卸载瞬间就把值写回去**。

### 2.3 AppOps 残留是怎么产生的

Android 的 AppOps 服务在运行时会把一些设备指纹写进 XML：

```
/data/system/appops/
├── zteExtra/
│   └── <fingerprint_hash>.xml      ← 用伪装后的指纹命名
└── ...
```

**问题是：卸载模块不会删这些 XML。**

后果：
- 文件名叫伪装机型的指纹 hash
- 任何有 root 权限的工具（或取证软件）能一眼看出你伪装过
- 部分安全 App 会检查这个目录

**修复：还原时扫描并删除。**

```sh
# 扫描 appops 目录下所有 xml，检查内容里有没有伪装关键字
for f in /data/system/appops/*/*.xml; do
  if grep -q "$SPOOF_KEYWORD" "$f" 2>/dev/null; then
    rm -f "$f"
  fi
done
```

---

## 三、两个脚本的分工

### 3.1 `backup_props.sh` —— 伪装**前**运行

**必须先跑这个，再装伪装模块。**

| 项目 | 内容 |
|---|---|
| 运行时机 | 安装任何伪装模块**之前** |
| 输出位置 | `/sdcard/红魔本机/原机型参数备份/prop_full_backup_<时间戳>_<机型>.txt` |
| 数据来源 | 直接读分区 `build.prop` 文件 |
| 包含内容 | model / device / name / brand / fingerprint / display.id（8 个分区副本全采集） |

**输出格式示例：**

```
ORIG_MODEL=NX729J
ORIG_DEVICE=NX729J
ORIG_NAME=NX729J
ORIG_BRAND=nubia
ORIG_DISPLAY_ID=RedMagicOS10.0.12
ORIG_FP=nubia/NX729J/NX729J:15/AQ3A.../user/release-keys
...
```

> ⚠️ **这个备份文件要保存好。** 它是唯一能证明你原厂机型的东西。

### 3.2 `full_restore.sh` —— 卸载**前**运行

**不是必须的**（模块自带 `uninstall.sh`），但**更彻底**。

| 项目 | 内容 |
|---|---|
| 运行时机 | 卸载伪装模块**之前**（或之后立刻） |
| 优先级 | 优先读备份文件；没备份则从分区 `build.prop` 现场采集 |
| 6 个步骤 | 见下 |

**执行流程：**

| 步骤 | 动作 |
|---|---|
| 1 | 采集原厂值（备份文件 → 分区文件 → 兜底默认） |
| 2 | 还原 8 个分区副本（model / device / name） |
| 3 | 还原指纹（`ro.build.fingerprint` + `ro.product.build.fingerprint`） |
| 4 | 还原版本号（`ro.build.display.id`）← **旧方案漏掉的就是这个** |
| 5 | 清理 AppOps 伪装残留 |
| 6 | 清理模块目录与日志 |
| 末 | 最终校验（逐项 `getprop` 比对） |

### 3.3 `fix_display.sh` —— 应急补丁

**只修 `ro.build.display.id` 这一个值。**

场景：已经卸载了但版本号还显示错的，跑一下这个就恢复了。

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

> 📌 脚本里的 `RedMagicOS10.0.12` 是**示例值**，用前请改成你自己的真实版本号。

---

## 四、使用流程

### 完整流程（推荐）

```sh
# ① 装任何伪装模块之前，先备份
su -c 'sh backup_props.sh'

# ② 确认备份文件生成
cat /sdcard/红魔本机/原机型参数备份/prop_full_backup_*.txt

# ③ 现在可以放心装伪装模块了
#    ...

# ④ 想恢复时，先跑完整还原
su -c 'sh full_restore.sh'

# ⑤ 再从模块管理器卸载伪装模块
# ⑥ 重启
```

### 只说版本号不对

```sh
# 改好 fix_display.sh 里的目标值后
su -c 'sh fix_display.sh'
```

---

## 五、环境要求

| 项目 | 要求 |
|---|---|
| Android | 8.0+ |
| Root | KernelSU（LKM / GKI）或 Magisk，需要 `resetprop` |
| resetprop 路径 | `/data/adb/ksu/bin/resetprop` 或 PATH 里的 `resetprop` |
| 已测试设备 | 红魔 8S Pro+ (NX729J)、红魔 11 Pro+ (NX809J) |

> ⚠️ **其他品牌未测试。** 不同厂商的 `ro.product.*` 副本数量不同，脚本里的 8 个分区是红魔/中兴系的实测结果，其他品牌可能有缺漏或多出。

---

## 六、风险提示

| 风险 | 说明 |
|---|---|
| **改属性会导致开机失败** | 极少数情况下写错 `ro.hardware` 之类会黑屏。本工具**只碰 product 类属性**，不碰硬件相关 |
| **备份文件丢失** | 备份没了就只能靠分区文件现场采集，如果分区文件也被改过就无从还原 |
| **AppOps 误删** | 清理逻辑按关键字匹配，若判定条件过宽可能误删无关 XML |
| **不适用于写分区型伪装** | 本工具针对**内存属性型**伪装（resetprop），对直接改分区的方案无效 |

**使用前请务必备份。本工具按现状提供，使用者自行承担风险。**

---

## 七、文件说明

| 文件 | 行数 | 作用 |
|---|---:|---|
| `backup_props.sh` | ~80 | 伪装前备份（读分区文件，不读内存） |
| `full_restore.sh` | ~230 | 完整还原（6 步 + 最终校验） |
| `fix_display.sh` | 12 | 应急修复 display.id |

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
