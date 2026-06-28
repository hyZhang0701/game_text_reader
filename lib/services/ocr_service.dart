import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;

/// OCR 识别结果，自动拆分为角色名和对话内容
class DialogueResult {
  final String name;    // 角色名
  final String content; // 对话内容

  const DialogueResult({required this.name, required this.content});

  /// 拼成 "yy说：xxxxxx" 句式
  String toSpeechText() {
    if (name.isNotEmpty && content.isNotEmpty) {
      return '$name说：$content';
    } else if (content.isNotEmpty) {
      return content;
    } else {
      return name;
    }
  }

  @override
  String toString() => 'DialogueResult(name: "$name", content: "$content")';
}

/// OCR 完整结果（含调试信息）
class OcrResult {
  final DialogueResult dialogue;
  final String splitStrategy;       // 使用了哪个拆分策略
  final List<Map<String, dynamic>> allBlocks;       // 全部识别到的块
  final List<Map<String, dynamic>> filteredBlocks;  // ROI 过滤后的块
  final ui.Size? imageSize;         // 原图尺寸
  final double? darkRatio;          // ROI 区域暗色像素占比

  const OcrResult({
    required this.dialogue,
    this.splitStrategy = '',
    this.allBlocks = const [],
    this.filteredBlocks = const [],
    this.imageSize,
    this.darkRatio,
  });
}

class OcrService {
  final TextRecognizer _textRecognizer =
      TextRecognizer(script: TextRecognitionScript.chinese);

  /// 暗色像素亮度阈值（0~255），低于此值认为是暗色）
  static const int _darkThreshold = 80;

  /// 暗色像素占比阈值，高于此值认为对话框存在
  static const double _darkRatioThreshold = 0.35;

  /// 从图片文件识别对话框，自动拆分角色名和内容
  /// [roi] 是归一化区域 (0~1)
  Future<OcrResult> recognizeDialogue(String filePath, ui.Rect? roi) async {
    // 先检测 ROI 区域是否有对话框（暗色背景）
    double? darkRatio;
    if (roi != null) {
      darkRatio = await _computeDarkRatio(filePath, roi);
      debugPrint('[OcrService] ROI 暗色像素占比: ${(darkRatio * 100).toStringAsFixed(1)}%');

      if (darkRatio < _darkRatioThreshold) {
        debugPrint('[OcrService] 暗色占比过低 (< ${(_darkRatioThreshold * 100).toInt()}%)，判定无对话框');
        return OcrResult(
          dialogue: const DialogueResult(name: '', content: ''),
          splitStrategy: '无对话框(暗色占比不足)',
          darkRatio: darkRatio,
        );
      }
    }

    final inputImage = InputImage.fromFilePath(filePath);
    final recognizedText = await _textRecognizer.processImage(inputImage);

    debugPrint('[OcrService] 识别到 ${recognizedText.blocks.length} 个文本块');

    // 序列化全部块（用于调试日志）
    final allBlocksData = recognizedText.blocks
        .map((b) => _serializeBlock(b))
        .toList();

    if (recognizedText.blocks.isEmpty) {
      return OcrResult(
        dialogue: const DialogueResult(name: '', content: ''),
        splitStrategy: '空结果',
        darkRatio: darkRatio,
      );
    }

    // 如果有 ROI，需要获取图片尺寸来做坐标映射
    ui.Size? imageSize;
    List<TextBlock> blocks;
    if (roi != null) {
      imageSize = await _getImageSize(filePath);
      if (imageSize != null) {
        blocks = _filterBlocksByRoi(recognizedText.blocks, roi, imageSize);
        debugPrint('[OcrService] ROI 过滤后剩余 ${blocks.length} 个文本块');
      } else {
        blocks = recognizedText.blocks.toList();
      }
    } else {
      blocks = recognizedText.blocks.toList();
    }

    if (blocks.isEmpty) {
      return OcrResult(
        dialogue: const DialogueResult(name: '', content: ''),
        splitStrategy: 'ROI过滤后为空',
        allBlocks: allBlocksData,
        filteredBlocks: [],
        imageSize: imageSize,
        darkRatio: darkRatio,
      );
    }

    // 按垂直位置排序
    blocks.sort((a, b) => a.boundingBox.top.compareTo(b.boundingBox.top));

    for (final b in blocks) {
      debugPrint('[OcrService] 文本块: "${b.text}" '
          'y=${b.boundingBox.top.toInt()}~${b.boundingBox.bottom.toInt()} '
          'h=${b.boundingBox.height.toInt()}');
    }

    final filteredBlocksData = blocks.map((b) => _serializeBlock(b)).toList();
    final (dialogue, strategy) = _splitDialogue(blocks);

    return OcrResult(
      dialogue: dialogue,
      splitStrategy: strategy,
      allBlocks: allBlocksData,
      filteredBlocks: filteredBlocksData,
      imageSize: imageSize,
      darkRatio: darkRatio,
    );
  }

  /// 计算 ROI 区域内暗色像素占比（0~1）
  /// 对话框有黑色半透明背景 → 暗色占比高
  /// 无对话框时是正常游戏画面 → 暗色占比低
  Future<double> _computeDarkRatio(String filePath, ui.Rect roi) async {
    try {
      final bytes = await File(filePath).readAsBytes();
      final original = img.decodeImage(bytes);
      if (original == null) return 0.0;

      // 裁剪到 ROI 区域
      final x = (roi.left * original.width).round().clamp(0, original.width - 1);
      final y = (roi.top * original.height).round().clamp(0, original.height - 1);
      final w = (roi.width * original.width).round().clamp(1, original.width - x);
      final h = (roi.height * original.height).round().clamp(1, original.height - y);
      final cropped = img.copyCrop(original, x: x, y: y, width: w, height: h);

      // 采样统计（为了性能，间隔采样）
      int darkCount = 0;
      int totalCount = 0;
      final step = (cropped.width * cropped.height > 10000) ? 3 : 1;

      for (int py = 0; py < cropped.height; py += step) {
        for (int px = 0; px < cropped.width; px += step) {
          final pixel = cropped.getPixel(px, py);
          // 计算亮度 (ITU-R BT.601)
          final luminance = (0.299 * pixel.r + 0.587 * pixel.g + 0.114 * pixel.b);
          if (luminance < _darkThreshold) {
            darkCount++;
          }
          totalCount++;
        }
      }

      return totalCount > 0 ? darkCount / totalCount : 0.0;
    } catch (e) {
      debugPrint('[OcrService] 暗色检测失败: $e');
      return 0.0;
    }
  }

  /// 序列化 TextBlock 为 Map（用于调试日志）
  Map<String, dynamic> _serializeBlock(TextBlock block) {
    return {
      'text': block.text,
      'boundingBox': {
        'left': block.boundingBox.left,
        'top': block.boundingBox.top,
        'right': block.boundingBox.right,
        'bottom': block.boundingBox.bottom,
        'width': block.boundingBox.width,
        'height': block.boundingBox.height,
      },
      'lines': block.lines.map((line) => {
        'text': line.text,
        'boundingBox': {
          'left': line.boundingBox.left,
          'top': line.boundingBox.top,
          'right': line.boundingBox.right,
          'bottom': line.boundingBox.bottom,
          'width': line.boundingBox.width,
          'height': line.boundingBox.height,
        },
      }).toList(),
    };
  }

  /// 过滤出 ROI 区域内的文本块
  List<TextBlock> _filterBlocksByRoi(
      List<TextBlock> blocks, ui.Rect roi, ui.Size imageSize) {
    final roiPixel = ui.Rect.fromLTRB(
      roi.left * imageSize.width,
      roi.top * imageSize.height,
      roi.right * imageSize.width,
      roi.bottom * imageSize.height,
    );

    return blocks.where((block) {
      final box = block.boundingBox;
      final overlapLeft = box.left > roiPixel.left ? box.left : roiPixel.left;
      final overlapTop = box.top > roiPixel.top ? box.top : roiPixel.top;
      final overlapRight =
          box.right < roiPixel.right ? box.right : roiPixel.right;
      final overlapBottom =
          box.bottom < roiPixel.bottom ? box.bottom : roiPixel.bottom;

      if (overlapRight <= overlapLeft || overlapBottom <= overlapTop) {
        return false;
      }

      final overlapArea =
          (overlapRight - overlapLeft) * (overlapBottom - overlapTop);
      final blockArea = box.width * box.height;
      return blockArea > 0 && (overlapArea / blockArea) > 0.5;
    }).toList();
  }

  /// 智能拆分角色名和对话内容
  /// 返回 (DialogueResult, 策略名称)
  (DialogueResult, String) _splitDialogue(List<TextBlock> blocks) {
    if (blocks.length == 1) {
      final block = blocks.first;
      if (block.lines.length >= 2) {
        final firstLine = block.lines.first;
        final restLines = block.lines.sublist(1);

        if (firstLine.text.trim().length <= 6 &&
            restLines.first.text.trim().length > firstLine.text.trim().length) {
          debugPrint('[OcrService] 单块行拆分: name="${firstLine.text.trim()}"');
          return (
            DialogueResult(
              name: firstLine.text.trim(),
              content: restLines.map((l) => l.text).join('').trim(),
            ),
            '单块行拆分',
          );
        }
      }
      return (DialogueResult(name: '', content: block.text.trim()), '单块全内容');
    }

    final firstBlock = blocks.first;
    final restBlocks = blocks.sublist(1);
    final firstText = firstBlock.text.trim();
    final restText = restBlocks.map((b) => b.text).join('').trim();

    // 策略1: 第一个 block 很短（角色名通常 2~5 个字）
    if (firstText.length <= 6 && restText.length > firstText.length) {
      final gap = restBlocks.first.boundingBox.top - firstBlock.boundingBox.bottom;
      if (gap > 0 || firstBlock.boundingBox.height < restBlocks.first.boundingBox.height) {
        debugPrint('[OcrService] 策略1匹配: name="$firstText" (${firstText.length}字)');
        return (
          DialogueResult(name: firstText, content: restText),
          '策略1-短文本+间距',
        );
      }
    }

    // 策略2: 第一个 block 高度明显小于第二个
    if (blocks.length >= 2) {
      final h1 = firstBlock.boundingBox.height;
      final h2 = restBlocks.first.boundingBox.height;
      if (h1 < h2 * 0.6 && firstText.length <= 8) {
        debugPrint('[OcrService] 策略2匹配: name="$firstText" (高度比=${(h1 / h2).toStringAsFixed(2)})');
        return (
          DialogueResult(name: firstText, content: restText),
          '策略2-高度比',
        );
      }
    }

    // 策略3: 无法区分，全部当作内容
    final allText = blocks.map((b) => b.text).join('').trim();
    debugPrint('[OcrService] 策略3: 全部作为内容');
    return (DialogueResult(name: '', content: allText), '策略3-全部内容');
  }

  /// 获取图片文件的尺寸
  Future<ui.Size?> _getImageSize(String filePath) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromFilePath(filePath);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final size = ui.Size(
        descriptor.width.toDouble(),
        descriptor.height.toDouble(),
      );
      descriptor.dispose();
      buffer.dispose();
      return size;
    } catch (e) {
      debugPrint('[OcrService] 获取图片尺寸失败: $e');
      return null;
    }
  }

  void dispose() {
    _textRecognizer.close();
  }
}
