# Game Text Reader — 游戏对话文本朗读器

## 这是什么

一个 Flutter Android 应用，用来解决玩主机/TV 游戏时的文字阅读问题。

使用场景：玩《创世小玩家2》等日系游戏时，游戏对话以文字形式显示在电视屏幕上，但玩家可能不方便逐字阅读（比如距离远、字小、或者想边做别的事边听剧情）。这个 app 通过手机摄像头对准电视屏幕，实时识别游戏对话框中的文字，并以语音播报出来，播报格式为 **"角色名说：对话内容"**。

## 核心功能

**摄像头实时 OCR + 语音播报**：手机摄像头对准电视上的游戏画面，每 1.5 秒拍照一次，识别用户框选区域内的中文文字，自动区分角色名和对话内容，拼成"xx说：xxxxxx"的句式进行 TTS 语音播报。

**ROI 区域选择**：打开 app 后在摄像头预览画面上拖拽框选对话框区域（一个大框同时包含角色名和对话内容），框选后点击开始按钮即可开始监听。运行时绿色边框标示当前监听区域，可随时重新框选。

**智能角色名拆分**：OCR 识别出的文本块会按照垂直位置和间距自动拆分为"角色名"和"对话内容"两部分。游戏对话框的典型布局是上方小块为角色名、下方大块为对话内容，程序通过分析文本块的垂直间隔、高度差异、行数等特征自动完成拆分。

**播报触发条件**：不是每次识别到文字都播报，而是满足以下任一条件才触发：(1) 对话内容发生实质性变化（相似度低于 85% 阈值）；(2) 对话框消失后重新出现（黑框消失再显示，即 ROI 区域从无文字变为有文字）。这样避免了同一段文字被反复朗读。

**播报不被打断**：TTS 正在朗读时会跳过 OCR 识别周期，等当前播报说完后才拍下一张照片进行识别，确保完整播报每一句对话。

**语速可调**：底部控制面板提供语速滑块，范围 0.1~1.0，实时调节。

## 技术方案

### 整体架构

```
摄像头 (Camera) 
    ↓ 每1.5秒 takePicture()
图片文件
    ↓
OCR 识别 (Google ML Kit, 中文模型)
    ↓ 返回 TextBlock 列表
智能拆分 (按垂直位置/间距/高度)
    ↓ 输出 DialogueResult { name, content }
变化检测 (TextChangeDetector)
    ↓ 满足播报条件时
TTS 语音播报 (flutter_tts, zh-CN)
```

### 技术选型

| 模块 | 方案 | 说明 |
|------|------|------|
| 跨平台框架 | Flutter 3.x (Dart) | 一套代码，当前构建 Android |
| 摄像头 | `camera: ^0.11.1` | 后置摄像头，高分辨率，NV21 格式 |
| OCR | `google_mlkit_text_recognition: ^0.14.0` + `com.google.mlkit:text-recognition-chinese:16.0.1` | 本地离线中文文字识别，无需网络和账号 |
| TTS | `flutter_tts: ^4.2.0` | 调用系统 TTS 引擎，中文语音，本地离线 |
| 权限管理 | `permission_handler: ^11.3.1` | 摄像头权限请求 |

关键点：OCR 和 TTS 全部在本地完成，不依赖任何云服务，不需要账号和 API Key。

### 抓帧方式

使用 `CameraController.takePicture()` 拍照获取图片文件，而非 `startImageStream`/`stopImageStream` 视频流方式。后者在部分 Android 设备上存在反复启停流导致静默失败的问题，`takePicture()` 更稳定可靠。

### 角色名智能拆分策略

OCR 返回的 `TextBlock` 列表按垂直位置排序后，通过三级策略拆分：

1. **单块多行**：如果只有一个 TextBlock 但包含多个 TextLine，第一行作为角色名，其余行合并为对话内容。
2. **多块按间隔**：多个 TextBlock 时，找到最大的垂直间隔位置作为分割点，间隔上方为角色名，下方为对话内容。
3. **多块按高度**：如果垂直间隔不明显（小于平均块高度的 30%），则找最矮的文本块作为角色名（角色名通常只有一行，高度最小），其余为对话内容。

### 变化检测算法

`TextChangeDetector` 使用字符级相似度计算（公共字符数 / 总字符数），阈值 0.85。同时维护一个 `_wasEmpty` 状态标记，用于检测"对话框消失后重新出现"的场景——当 ROI 区域从无文字变为有文字时，即使内容与之前相同也会触发播报。

## 项目结构

```
lib/
├── main.dart                         # 入口，权限请求
├── screens/
│   └── camera_screen.dart            # 主界面：摄像头预览、ROI 显示、控制面板、OCR/TTS 调度
├── services/
│   ├── ocr_service.dart              # OCR 识别 + 角色名/内容智能拆分
│   ├── tts_service.dart              # TTS 语音播报封装
│   └── text_change_detector.dart     # 文本变化检测 + 消失重现检测
└── widgets/
    └── roi_selector.dart             # ROI 区域拖拽选择组件
```

## 构建与安装

```bash
# 构建 debug APK
cd ~/Documents/game_text_reader
flutter build apk --debug

# 通过 USB 安装到 Android 手机
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

Android 端额外依赖了 ML Kit 中文识别模型，已在 `android/app/build.gradle.kts` 中声明：

```kotlin
dependencies {
    implementation("com.google.mlkit:text-recognition-chinese:16.0.1")
}
```

Android Gradle 使用阿里云 Maven 镜像，已在 `android/build.gradle.kts` 和 `settings.gradle.kts` 中配置。

## 使用方法

1. 打开 app，授予摄像头权限
2. 手机对准电视屏幕上的游戏对话框
3. 在预览画面上拖拽框选整个对话框区域（包含角色名和对话内容）
4. 点击蓝色播放按钮开始监听
5. 游戏中推进对话，app 会自动识别并播报"xx说：xxxxxx"
6. 可通过底部滑块调节语速，点击静音按钮停止当前播报，点击红色按钮暂停监听
7. 点击左侧裁剪图标可重新框选区域

## 踩过的坑

**ML Kit 中文模型 ClassNotFoundException**：`google_mlkit_text_recognition` 的 Flutter 插件在 Dart 层面支持 `TextRecognitionScript.chinese`，但 Android 端必须在 `build.gradle.kts` 中额外声明 `com.google.mlkit:text-recognition-chinese` 原生依赖，否则运行时会因找不到 `ChineseTextRecognizerOptions$Builder` 类而崩溃。

**startImageStream 反复启停导致静默失败**：最初用 `startImageStream` 获取一帧后立即 `stopImageStream`，在部分 Android 设备上流根本不会启动就超时返回 null，表现为"一直监听但没反应"。改用 `takePicture()` 后稳定解决。

**摄像头预览黑屏**：最初使用 `OverflowBox` + `ClipRect` 方式铺满全屏，在某些设备上显示黑屏。改用 `SizedBox.expand` + `FittedBox(fit: BoxFit.cover)` 后正常。

**TTS 播报被打断**：`flutter_tts` 的 `speak()` 方法在 Android 上不会等播报结束才返回（是异步发送到引擎），导致 1.5 秒后下一轮 OCR 进来直接打断。通过在 `_processFrame` 入口检查 `_ttsService.isSpeaking` 状态来跳过，等说完再进行下一轮识别。

**Docker 代理配置（Colima）**：构建 Android 依赖时如遇下载慢，Colima 虚拟机内的 Docker daemon 不会自动使用 macOS 的代理，需要手动配置 systemd 级别的 HTTP_PROXY 环境变量。
