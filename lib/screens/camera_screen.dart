import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import '../services/ocr_service.dart';
import '../services/tts_service.dart';
import '../services/text_change_detector.dart';
import '../services/debug_logger.dart';
import '../widgets/roi_selector.dart';

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> with WidgetsBindingObserver {
  CameraController? _cameraController;
  List<CameraDescription> _cameras = [];

  final OcrService _ocrService = OcrService();
  final TtsService _ttsService = TtsService();
  final TextChangeDetector _textChangeDetector = TextChangeDetector();
  final DebugLogger _debugLogger = DebugLogger.instance;

  bool _isInitialized = false;
  bool _isRunning = false;
  bool _isProcessing = false;
  bool _isSelectingRoi = true;

  ui.Rect? _normalizedRoi; // 归一化的 ROI (0~1)
  String _currentText = '';
  String _statusMessage = '请框选对话框区域';

  Timer? _ocrTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCamera();
    _ttsService.init();
    _debugLogger.init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ocrTimer?.cancel();
    _cameraController?.dispose();
    _ocrService.dispose();
    _ttsService.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_cameraController == null || !_cameraController!.value.isInitialized) {
      return;
    }
    if (state == AppLifecycleState.inactive) {
      _stopRecognition();
      _cameraController?.dispose();
    } else if (state == AppLifecycleState.resumed) {
      _initCamera();
    }
  }

  Future<void> _initCamera() async {
    _cameras = await availableCameras();
    if (_cameras.isEmpty) return;

    final camera = _cameras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
      orElse: () => _cameras.first,
    );

    _cameraController = CameraController(
      camera,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.nv21,
    );

    try {
      await _cameraController!.initialize();
      if (mounted) {
        setState(() {
          _isInitialized = true;
        });
      }
    } catch (e) {
      setState(() {
        _statusMessage = '摄像头初始化失败: $e';
      });
    }
  }

  void _onRoiChanged(Rect roi) {
    setState(() {
      _normalizedRoi = roi;
      _statusMessage = '区域已选择，点击"开始"按钮';
    });
  }

  void _startRecognition() {
    if (_cameraController == null || !_cameraController!.value.isInitialized) {
      return;
    }

    setState(() {
      _isRunning = true;
      _isSelectingRoi = false;
      _statusMessage = '正在监听文字变化...';
    });

    _textChangeDetector.reset();

    // 启动定时识别
    _ocrTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      _processFrame();
    });
  }

  void _stopRecognition() {
    _ocrTimer?.cancel();
    _ocrTimer = null;
    _ttsService.stop();

    setState(() {
      _isRunning = false;
      _statusMessage = '已暂停';
    });
  }

  Future<void> _processFrame() async {
    // TTS 正在播报时跳过，等说完再识别下一帧
    final wasSpeaking = _ttsService.isSpeaking;
    if (_isProcessing || wasSpeaking || _cameraController == null) {
      return;
    }
    _isProcessing = true;

    String? debugId;

    try {
      final xFile = await _cameraController!.takePicture();
      debugPrint('[OCR] 拍照成功: ${xFile.path}');

      // 保存原图（调试）
      debugId = await _debugLogger.saveImage(xFile.path);

      // 智能识别：自动拆分角色名和对话内容
      final ocrResult = await _ocrService.recognizeDialogue(
        xFile.path,
        _normalizedRoi,
      );
      final dialogue = ocrResult.dialogue;

      debugPrint('[OCR] 角色: "${dialogue.name}", 内容: "${dialogue.content}"');

      // 播报条件：1.对话内容变化 2.内容消失后重新出现
      final shouldSpeak = _textChangeDetector.shouldSpeak(dialogue.content);
      final similarity = _textChangeDetector.lastSimilarity;
      String? speechText;

      if (shouldSpeak && mounted) {
        speechText = dialogue.toSpeechText();
        debugPrint('[TTS] 触发播报: "$speechText"');
        setState(() {
          _currentText = speechText!;
        });
        await _ttsService.speak(speechText);
      } else {
        debugPrint('[OCR] 不满足播报条件，跳过 (similarity=${similarity.toStringAsFixed(2)})');
      }

      // 写调试日志
      if (debugId != null) {
        await _debugLogger.logEntry(debugId, {
          'timestamp': DateTime.now().toIso8601String(),
          'image': '${debugId}_photo.jpg',
          'roi': rectToMap(_normalizedRoi),
          'imageSize': ocrResult.imageSize != null
              ? {'width': ocrResult.imageSize!.width, 'height': ocrResult.imageSize!.height}
              : null,
          'allBlocks': ocrResult.allBlocks,
          'filteredBlocks': ocrResult.filteredBlocks,
          'dialogue': {
            'name': dialogue.name,
            'content': dialogue.content,
          },
          'splitStrategy': ocrResult.splitStrategy,
          'darkRatio': ocrResult.darkRatio,
          'decision': {
            'shouldSpeak': shouldSpeak,
            'similarity': similarity,
            'threshold': 0.85,
            'wasSpeaking': wasSpeaking,
          },
          'tts': speechText != null
              ? {'triggered': true, 'text': speechText}
              : {'triggered': false},
        });
      }
    } catch (e, stack) {
      debugPrint('[OCR] 处理出错: $e\n$stack');
      // 即使出错也记录日志
      if (debugId != null) {
        await _debugLogger.logEntry(debugId, {
          'timestamp': DateTime.now().toIso8601String(),
          'image': '${debugId}_photo.jpg',
          'error': '$e',
          'stackTrace': '$stack',
        });
      }
    } finally {
      _isProcessing = false;
    }
  }

  void _resetRoi() {
    _stopRecognition();
    setState(() {
      _normalizedRoi = null;
      _isSelectingRoi = true;
      _currentText = '';
      _statusMessage = '请框选对话框区域';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 摄像头预览
          if (_isInitialized && _cameraController != null)
            _buildCameraPreview()
          else
            const Center(child: CircularProgressIndicator()),

          // ROI 选择层
          if (_isInitialized && _isSelectingRoi)
            Positioned.fill(
              child: RoiSelector(
                onRoiChanged: _onRoiChanged,
                enabled: _isSelectingRoi,
              ),
            ),

          // ROI 显示层（运行时显示已选区域）
          if (_isInitialized && !_isSelectingRoi && _normalizedRoi != null)
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = constraints.biggest;
                  final displayRoi = Rect.fromLTRB(
                    _normalizedRoi!.left * size.width,
                    _normalizedRoi!.top * size.height,
                    _normalizedRoi!.right * size.width,
                    _normalizedRoi!.bottom * size.height,
                  );
                  return CustomPaint(
                    painter: _ActiveRoiPainter(roi: displayRoi),
                  );
                },
              ),
            ),

          // 底部控制面板
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildControlPanel(),
          ),
        ],
      ),
    );
  }

  Widget _buildCameraPreview() {
    return SizedBox.expand(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: _cameraController!.value.previewSize?.height ?? 1,
          height: _cameraController!.value.previewSize?.width ?? 1,
          child: CameraPreview(_cameraController!),
        ),
      ),
    );
  }

  Widget _buildControlPanel() {
    return Container(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        bottom: MediaQuery.of(context).padding.bottom + 16,
        top: 12,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.8)],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 识别到的文字显示
          if (_currentText.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.blue.withValues(alpha: 0.5)),
              ),
              child: Text(
                _currentText,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  height: 1.4,
                ),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ),

          // 状态信息
          Text(
            _statusMessage,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 12),

          // 语速调节
          if (_isRunning || _normalizedRoi != null)
            Row(
              children: [
                const Text('语速', style: TextStyle(color: Colors.white70, fontSize: 13)),
                Expanded(
                  child: Slider(
                    value: _ttsService.speechRate,
                    min: 0.1,
                    max: 1.0,
                    onChanged: (value) {
                      setState(() {
                        _ttsService.setSpeechRate(value);
                      });
                    },
                  ),
                ),
                Text(
                  _ttsService.speechRate.toStringAsFixed(1),
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ),

          // 控制按钮
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              // 重新选择区域
              IconButton(
                onPressed: _resetRoi,
                icon: const Icon(Icons.crop_free, size: 28),
                tooltip: '重新选择区域',
                color: Colors.white,
              ),

              // 开始/暂停
              GestureDetector(
                onTap: () {
                  if (_normalizedRoi == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('请先框选对话框区域')),
                    );
                    return;
                  }
                  if (_isRunning) {
                    _stopRecognition();
                  } else {
                    _startRecognition();
                  }
                },
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _isRunning ? Colors.red : Colors.blue,
                  ),
                  child: Icon(
                    _isRunning ? Icons.pause : Icons.play_arrow,
                    color: Colors.white,
                    size: 32,
                  ),
                ),
              ),

              // 停止播报
              IconButton(
                onPressed: () {
                  _ttsService.stop();
                },
                icon: const Icon(Icons.volume_off, size: 28),
                tooltip: '停止播报',
                color: Colors.white,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 运行状态下显示 ROI 边框
class _ActiveRoiPainter extends CustomPainter {
  final Rect roi;

  _ActiveRoiPainter({required this.roi});

  @override
  void paint(Canvas canvas, Size size) {
    final borderPaint = Paint()
      ..color = Colors.green
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRect(roi, borderPaint);
  }

  @override
  bool shouldRepaint(covariant _ActiveRoiPainter oldDelegate) {
    return roi != oldDelegate.roi;
  }
}
