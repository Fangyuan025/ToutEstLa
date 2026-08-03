<div align="center">

<img src="docs/icon.png" width="128" alt="Tout est là 图标">

# Tout est là

**macOS 原生的 Everything —— 全盘文件即时搜索**

[English](README.md) | **简体中文**

一切都在这里。以 [voidtools Everything](https://www.voidtools.com/) 为蓝本,用纯 Swift + AppKit 从零实现:
整机索引、逐字即搜、实时更新、重启秒开。零第三方依赖,完全离线。

[![Release](https://img.shields.io/github/v/release/Fangyuan025/ToutEstLa?color=orange)](https://github.com/Fangyuan025/ToutEstLa/releases/latest)
[![Platform](https://img.shields.io/badge/platform-macOS%2013%2B-blue)](#-本地构建)
[![Swift](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)](Package.swift)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

<img src="docs/screenshot-zh.png" width="850" alt="主界面截图">

</div>

---

## ✨ 特性

- **整机索引** —— 多线程 `getattrlistbulk` 并行扫描,约 30 万项/秒,全盘数百万文件首次索引仅需十几秒
- **逐字即搜** —— 文件名连续内存整体扫描(Everything 同款策略),50 万条目常规查询 1–8 毫秒
- **实时更新** —— FSEvents 文件级事件流增量维护索引,新建/删除/改名秒级反映到结果列表
- **重启秒开** —— 索引持久化 + FSEvents 事件 ID 重放,重启后无需重扫且不漏任何变更
- **完整 Everything 搜索语法** —— AND/OR/NOT、短语、分组、通配符、`ext:` `size:` `dm:` `dc:` `path:` `regex:` `case:` `ww:` `parent:` `infolder:` `empty:` 等
- **原生体验** —— AppKit 界面、类型筛选、四列排序、右键菜单、拖拽到 Finder、CSV 导出、`⌥空格` 全局呼出
- **跟随系统语言** —— 简体中文系统显示中文,其余默认英文;设置中可随时切换(跟随系统 / 简体中文 / English),即时生效
- **轻若无物** —— 应用不到 1 MB,50 万条目索引仅占约 40 MB 内存

## 📦 安装

### 方式一:下载现成的 App

1. 从 [**Releases**](https://github.com/Fangyuan025/ToutEstLa/releases/latest) 下载最新的 `ToutEstLa-x.x.x.zip` 并解压
2. 把 `ToutEstLa.app` 拖入 **应用程序** 文件夹
3. 按下面的 [首次运行指南](#-首次运行本应用未经-apple-公证) 放行,再按 [索引授权说明](#-索引授权完全磁盘访问权限) 授权

### 🚦 首次运行:本应用未经 Apple 公证

本项目是个人开源作品,没有加入 Apple Developer Program(99 美元/年),因此 App 只有本地 ad-hoc 签名、未经公证。**首次打开时 macOS 会提示"无法验证开发者"或"已阻止使用"——这是正常现象**,源代码完全公开,可自行审计或[自行构建](#-本地构建)。放行方法(任选其一):

**方法 A:系统设置放行(推荐,适用于所有 macOS 版本)**

1. 双击打开 `ToutEstLa.app`,在弹出的警告中点「完成」(不要点"移到废纸篓")
2. 打开 **系统设置 → 隐私与安全性**,滚动到底部的「安全性」区域
3. 找到 *"已阻止 ToutEstLa 使用,因为它不是来自被认可的开发者"*,点 **仍要打开**
4. 再次确认 **仍要打开**,之后一劳永逸

**方法 B:命令行去除隔离属性(一条命令)**

```bash
xattr -d com.apple.quarantine /Applications/ToutEstLa.app
```

> macOS 14 及更早版本也可以:右键点击 App → 打开 → 在弹窗中再点「打开」。
> macOS 15 Sequoia 起 Apple 移除了右键放行通道,请使用方法 A 或 B。

### 🔐 索引授权:完全磁盘访问权限

要做到"整机无死角"检索,App 需要 **完全磁盘访问权限(Full Disk Access)**。这是 macOS 的统一隐私闸门,邮件库、信息附件、Safari 数据、其他用户目录、`~/Library` 中受保护的部分等都在它背后。

**授权步骤:**

1. 打开 **系统设置 → 隐私与安全性 → 完全磁盘访问权限**
   (App 内黄色横幅上的「打开系统设置…」按钮可直达;或在终端执行
   `open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"`)
2. 点左下角 **＋**,选择 `/Applications/ToutEstLa.app`,并确保开关处于打开状态
3. 完全退出并重新打开 App(权限在进程启动时生效)
4. 菜单栏 **索引 → 重建索引**,让受保护目录纳入索引

**不授权会怎样?** App 仍可正常使用,能索引绝大多数常规文件;但受 TCC 保护的目录(邮件、信息、部分 `~/Library`、其他用户的家目录等)会被系统静默拒绝,搜索结果自然不含这些内容。App 内会显示黄色横幅提示,授权后横幅消失。

**隐私承诺:** 本应用**完全离线运行,没有任何网络请求代码**(全部源码就在本仓库,欢迎审计)。索引数据仅保存在本机 `~/Library/Application Support/ToutEstLa/index.bin`,除文件名、路径、大小、日期外不读取任何文件内容。

## 🔍 搜索语法

| 语法 | 说明 | 示例 |
|---|---|---|
| `空格` | AND,所有词都要匹配 | `报告 2024` |
| `\|` | OR,任一匹配 | `jpg\|png` |
| `!` | NOT,排除 | `安装包 !dmg` |
| `"…"` | 精确短语(可含空格) | `"project plan"` |
| `< >` / `( )` | 分组 | `<jpg\|png> 截图` |
| `*` `?` | 通配符,锚定整个文件名 | `*.swift`、`IMG_????.jpg` |
| `ext:` | 扩展名,分号分隔多个 | `ext:mp4;mkv` |
| `size:` | 大小比较、区间与命名尺寸 | `size:>100mb`、`size:1mb..10mb`、`size:huge` |
| `dm:` / `dc:` | 修改/创建日期 | `dm:today`、`dm:2024-06`、`dc:>2024-01-01`、`dm:lastweek..thisweek` |
| `file:` / `folder:` | 只匹配文件 / 文件夹 | `folder:项目` |
| `empty:` | 空文件夹 | `empty:` |
| `path:` | 在完整路径中匹配(词含 `/` 时自动生效) | `path:downloads ext:zip` |
| `parent:` | 某目录的直接子项 | `parent:/Users/me/Desktop` |
| `infolder:` | 某目录下所有层级 | `infolder:/Applications 财务` |
| `case:` | 区分大小写 | `case:README` |
| `ww:` | 全字匹配 | `ww:log` |
| `regex:` | 正则表达式 | `regex:^IMG_\d+` |

组合示例:`ext:mp4 size:>100mb dm:thisyear` —— 今年修改过的大视频。
完整说明见应用内 **帮助 → 搜索语法帮助**。

## ⌨️ 快捷键

| 按键 | 功能 |
|---|---|
| `⌥ 空格` | 全局呼出 / 隐藏窗口(可在设置中关闭) |
| `回车` / `⌘回车` | 打开选中项 / 在 Finder 中显示 |
| `⌘F` | 聚焦搜索框 |
| `⌘I` `⌘B` `⌘U` `⌘R` | 切换 区分大小写 / 全字 / 匹配路径 / 正则 |
| `⌘E` | 导出搜索结果(CSV / 文本) |

## ⚡ 性能

49 万个真实文件的实测(`--bench /Applications`):

| 操作 | 耗时 |
|---|---|
| 全量建立索引 | **1.6 秒**(约 31 万项/秒) |
| 文本 / 通配符 / `ext:` / `size:` 查询 | **1–8 毫秒** |
| 全量按名称排序 | 63 毫秒 |
| 索引核心内存 | 41 MB |
| 重启加载持久化索引 | < 1 秒 |

## 🏗 架构:如何在 macOS 上复刻 Everything

Everything 的秒建索引依赖 NTFS 的 MFT 与 USN Journal,APFS 没有对等的公开接口。本项目用 macOS 的原生机制逐项对应:

| Everything(Windows / NTFS) | Tout est là(macOS / APFS) |
|---|---|
| 直接读 MFT 建立索引 | `getattrlistbulk` 多线程并行扫描,一次系统调用批量取回文件名+元数据 |
| USN Journal 实时监控 | FSEvents 文件级事件流,增量维护索引 |
| 索引常驻内存 | Struct-of-Arrays 布局:文件名存连续字节 blob,目录树用父指针表示,路径按需拼装 |
| 逐字符即时搜索 | 对整个文件名 blob 做 memchr 扫描再映射回条目,而非逐条目匹配;AND 词项按代价重排序 |
| 数据库持久化 + 快速启动 | 二进制索引持久化 + 保存 FSEvents 事件 ID,重启后重放差量,秒开且不漏更新 |

## 🛠 本地构建

**要求:** macOS 13+,Xcode 命令行工具(`xcode-select --install`),无任何其他依赖。

```bash
git clone https://github.com/Fangyuan025/ToutEstLa.git
cd ToutEstLa
./build_app.sh        # 编译 release + 生成图标 + 打包 ToutEstLa.app + ad-hoc 签名
```

产物就是当前目录下的 `ToutEstLa.app`。自行构建的 App 不带隔离属性,无需 Gatekeeper 放行,但完全磁盘访问权限仍需授权。

开发调试:

```bash
swift build                                        # 编译
./.build/release/ToutEstLa --selftest              # 47 项自动化测试(语法/索引/FSEvents/持久化)
./.build/release/ToutEstLa --bench /Applications   # 性能基准
TEL_ROOTS=/some/dir ./.build/release/ToutEstLa     # 限定索引根,便于调试
```

代码结构(约 3300 行,无依赖):

```
Sources/ToutEstLa/
├── FileIndex.swift       # 内存索引:SoA 布局 + 读写锁 + 无锁快照
├── Scanner.swift         # getattrlistbulk 多线程全盘扫描
├── FSEventsWatcher.swift # 实时增量更新 + 事件重放
├── Query.swift           # Everything 语法解析与编译
├── SearchEngine.swift    # blob 快扫 + 并行匹配 + 排序
├── Persistence.swift     # 索引二进制持久化(保存时压实)
├── MainWindow.swift      # 主窗口(搜索框/结果表/状态栏)
├── AppDelegate.swift     # 菜单与应用生命周期
├── AppState.swift        # 索引生命周期与偏好
├── TypeFilters.swift     # 音频/文档/图片等类型预设
├── HotKey.swift          # ⌥空格 全局热键(Carbon)
├── PrefsWindow.swift     # 设置与语法帮助窗口
└── SelfTest.swift        # 自动化测试
```

## ❓ FAQ

**完全磁盘访问权限会跨版本保留吗?**
会 —— v1.1.1 起。应用签名时把"指定需求"固定绑定到 bundle identifier,TCC 记录的授权对之后每个版本都持续匹配。如果你在 v1.1.0 或更早版本授权过(旧版 ad-hoc 签名每次构建都会变),需要修复一次:**系统设置 → 隐私与安全性 → 完全磁盘访问权限 → 选中 ToutEstLa → 用 − 移除,再用 ＋ 重新添加**,然后重启应用。已知权衡:没有付费的 Developer ID 证书就没有加密锚点,授权只绑定标识符而非经过验证的发布者 —— 在意这点的话请从源码构建或校验 Release 的 SHA-256。

**为什么不直接用 Spotlight?**
Spotlight 侧重内容与元数据的模糊检索,文件名检索不完整(默认排除大量系统路径)、语法有限、且无法保证实时。本项目只做一件事:像 Everything 一样,把"按文件名找文件"做到极致。

**首次索引要多久?会一直占资源吗?**
视文件总数,通常十几秒到一分钟,期间就能边建边搜。完成后仅靠 FSEvents 增量维护,CPU 占用可忽略;窗口隐藏时结果刷新也会暂停。

**索引存在哪里?怎么彻底卸载?**
索引在 `~/Library/Application Support/ToutEstLa/`。删除 App 与该目录即完成卸载,系统无其他残留(设置项在 `defaults delete com.stevenlin.toutestla`)。

**支持外置硬盘吗?**
支持。设置 → 勾选「索引外置卷」→ 重建索引。默认关闭以加快首次体验。

**能排除某些目录吗?**
设置 → 排除列表中添加即可(系统噪音目录如 Preboot、固件链接重复挂载点等已默认排除)。

## 📄 许可证

[MIT](LICENSE) © Fangyuan Lin

灵感来自 [voidtools Everything](https://www.voidtools.com/)。本项目与 voidtools 无隶属关系;"Everything" 为其各自所有者的商标。
