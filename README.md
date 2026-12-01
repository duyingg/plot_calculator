# 剧情计算器 · Plot Calculator

<img src="android/app/src/main/res/drawable-nodpi/ic_story.png" width="112" alt="剧情计算器图标">

[English](README.en.md) · [下载 Android 安装包](https://github.com/duyingg/plot_calculator/releases/latest) · [反馈问题](https://github.com/duyingg/plot_calculator/issues) · [MIT License](LICENSE)

基于 Flutter 的本地创作工具，提供自定义计算器、剧情网、人物关系网、知识与灵感管理，以及正文章节分析。

## 功能

| 模块 | 功能 |
| --- | --- |
| 首页工具台 | 自定义工具图标、拖动排序、透明文件夹、工具搜索和移动 |
| 自定义计算器 | 变量、公式、即时预览、快捷计算与计算历史 |
| 数列与创作辅助 | 求和、连乘、平均值、最值等模板，以及境界实力和货币购买力比较 |
| 剧情网 | 主线、暗线、伏笔切换，分叉、汇合、独立故事结构和孤立节点 |
| 人物关系网 | 聚焦人物、周边角色、双向关系名称、人物及关系编辑 |
| 知识库与灵感库 | 分类、搜索、TXT/DOCX 导入，以及与剧情节点、人物关联 |
| 字数与章节分析 | 字数、段落、对话、句长、标点和词频统计，复制或导出报告 |
| 小说与本地数据 | 多小说管理、独立副本、自动保存、备份预览和导入 |

内置三批共 4,517 条参考资料，条目可查看来源。计算、资料管理与正文分析在本地完成。

## 下载安装

当前公开版本为 **Android 1.3.8，构建号 30**，包含 ARMv7、ARM64 和 x86_64。

在 [Releases](https://github.com/duyingg/plot_calculator/releases/latest) 下载 APK、源码归档和 `SHA256SUMS.txt`。安装前可核对文件摘要。

```powershell
Get-FileHash .\plot-calculator-1.3.8-android.apk -Algorithm SHA256
```

```text
448141a0cfb1c5e373bface15314d34e5fd39b0e4d7f1c4d0dd0fe83e3fab887
```

首个公开 APK 复用已交付的 release 构建，使用既有本地调试证书签名。与该证书一致的既有版本可覆盖安装。更换签名或清理应用数据前，请从应用内导出小说备份。

iOS 工程和 Codemagic Ad Hoc 配置已纳入源码，签名构建和安装验证仍在进行。iOS 安装包生成后会单独提供。

## 快速使用

1. 在小说管理中创建或选择小说。
2. 从首页进入知识库、灵感库，或创建计算器与数列工具。
3. 计算器配置变量与公式，保存后直接输入本次数值计算。
4. 在剧情网添加节点，通过“连线”连接事件，并切换主线、暗线或伏笔。
5. 在关系网添加人物并编辑关系名称与连接。
6. 在字数工具中粘贴正文或导入 TXT/DOCX，打开章节报告查看分析。
7. 在设置中导出完整备份，也可以从小说菜单单独导出某部小说。

资料和正文按小说组织。备份导入先校验和预览，再创建新的小说，关联引用会重新映射。

## 开发环境

当前项目使用的工具链如下。

| 工具 | 版本 |
| --- | --- |
| Flutter | 3.47.0 |
| Dart | 3.13.0 |
| JDK | 21 |
| Android SDK | 36 |
| Android Gradle Plugin | 9.0.1 |
| Gradle | 9.1.0 |
| Kotlin | 2.3.20 |

保留 `pubspec.lock`。项目根目录即 Flutter 工程根目录。

### 常规构建

安装上述 Flutter 和 Android 工具链，确保 Flutter 能找到 Android SDK，执行以下命令。

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

APK 输出到 `build/app/outputs/flutter-apk/app-release.apk`。Gradle Wrapper 随仓库提供，首次构建需要获取依赖。

### Windows 共享依赖构建

`scripts/build.ps1` 可复用共享依赖目录。默认 Flutter 路径为 `D:\download\flutter_windows_3.47.0-stable\flutter`，依赖目录为 `D:\ChatGPT\dependence`，Android SDK 位于当前用户的 Android SDK 目录。

```powershell
.\scripts\build.ps1 -Target check
.\scripts\build.ps1 -Target test
.\scripts\build.ps1 -Target android
```

其他机器可传入实际路径。

```powershell
.\scripts\build.ps1 -Target android `
  -FlutterSdk 'D:\path\to\flutter' `
  -DependencyRoot 'D:\path\to\dependencies' `
  -AndroidSdk 'D:\path\to\Android\Sdk'
```

该脚本按离线方式解析依赖，首次使用需先准备好对应的 Pub 和 Gradle 缓存。Android 机器配置文件 `android/local.properties` 由脚本按实际路径生成。

### iOS 与 Codemagic

iOS Bundle ID 为 `cn.storyatelier.plotCalculator`，Android 包名为 `cn.storyatelier.plot_calculator`。

仓库中的 `codemagic.yaml` 定义 `ios-adhoc` 工作流。签名文件通过 Codemagic 的 Code signing identities 配置，引用名分别为 `plot_calculator_distribution` 和 `plot_calculator_adhoc`。证书、描述文件和密码需在 Codemagic 中单独配置。

Fork 到自己的开发者账号后，应调整 Xcode 项目、`ios/ExportOptions.plist` 和 `scripts/verify_ios_signing.py` 中的团队、证书与描述文件标识。实际构建需要 macOS、Xcode 和相应 Flutter SDK。

## 源码结构

| 路径 | 职责 |
| --- | --- |
| `lib/main.dart`、`lib/projects.dart` | 启动、导航、设置、小说管理与备份 |
| `lib/tools.dart` | 首页布局、文件夹、工具编辑、知识与灵感资料 |
| `lib/graph.dart` | 剧情和关系画布、连线、搜索、锁定、撤销重做 |
| `lib/expression.dart`、`lib/workbenches.dart` | 受限表达式解析和数值工作台 |
| `lib/manuscript.dart` | TXT/DOCX 提取和正文章节分析 |
| `lib/domain.dart`、`lib/store.dart` | 数据模型、校验、迁移、本地保存与恢复 |
| `lib/widgets.dart` | 通用主题和编辑交互 |
| `test/` | 业务、回归、数值工具和界面测试 |
| `assets/` | 字体、词典、参考资料及许可 |
| `scripts/` | 构建、资料生成与 iOS 签名核验 |

## 本地资料与已知限制

个人小说、工具配置和正文保存在应用本地。清理应用数据或浏览器站点存储会删除本地内容，请使用应用内备份保存或迁移资料。

当前 JSON 导入上限为 25 MiB，完整导出尚未套用同一上限。长篇正文较多时，可按小说分别导出，并检查备份文件大小。

实体 Android 手机的文件导入、拖放及大画布性能仍待验证。首个公开 APK 已有 Android 模拟器安装与主要交互检查记录。

## 问题反馈

通过 [GitHub Issues](https://github.com/duyingg/plot_calculator/issues) 提交问题时，请提供应用版本、设备与系统版本、复现步骤和预期行为。示例正文可使用便于公开的最小文本。

版本说明见 [CHANGELOG.md](CHANGELOG.md)。

## 许可证

项目原创代码和文档采用 [MIT License](LICENSE)，Copyright (c) 2026 duyingg。

字体、第三方词典和第三方来源内容保留各自许可与声明，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
