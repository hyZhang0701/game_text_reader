import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 调试日志服务（单例）
/// 每次拍照保存原图 + JSON 日志，文件名用自增序号关联
class DebugLogger {
  static final DebugLogger instance = DebugLogger._();
  DebugLogger._();

  Directory? _debugDir;
  int _counter = 0;
  bool _enabled = true;

  /// 最大保留文件数（超过后自动清理旧的）
  static const int _maxFiles = 200;

  bool get isEnabled => _enabled;
  String get debugPath => _debugDir?.path ?? '';

  Future<void> init() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      _debugDir = Directory('${dir.path}/debug');
      if (!_debugDir!.existsSync()) {
        _debugDir!.createSync(recursive: true);
      }
      // 扫描已有文件，续接序号
      final files = _debugDir!.listSync();
      for (final f in files) {
        final name = f.uri.pathSegments.last;
        final match = RegExp(r'^(\d+)_').firstMatch(name);
        if (match != null) {
          final n = int.tryParse(match.group(1)!) ?? 0;
          if (n > _counter) _counter = n;
        }
      }
      debugPrint('[DebugLogger] 调试目录: ${_debugDir!.path} (已有 ${files.length} 个文件, 起始序号: ${_counter + 1})');
    } catch (e) {
      debugPrint('[DebugLogger] 初始化失败: $e');
      _enabled = false;
    }
  }

  void setEnabled(bool enabled) {
    _enabled = enabled;
    debugPrint('[DebugLogger] ${enabled ? "已启用" : "已禁用"}');
  }

  /// 保存原图，返回序号字符串（用于关联 JSON 日志）
  Future<String?> saveImage(String sourcePath) async {
    if (!_enabled || _debugDir == null) return null;

    try {
      _counter++;
      final id = _counter.toString().padLeft(4, '0');
      final dest = '${_debugDir!.path}/${id}_photo.jpg';
      await File(sourcePath).copy(dest);
      _cleanupIfNeeded();
      return id;
    } catch (e) {
      debugPrint('[DebugLogger] 保存图片失败: $e');
      return null;
    }
  }

  /// 保存 OCR + 决策日志为 JSON
  Future<void> logEntry(String id, Map<String, dynamic> data) async {
    if (!_enabled || _debugDir == null) return;

    try {
      final file = File('${_debugDir!.path}/${id}_log.json');
      final jsonStr = const JsonEncoder.withIndent('  ').convert(data);
      await file.writeAsString(jsonStr);
    } catch (e) {
      debugPrint('[DebugLogger] 写入日志失败: $e');
    }
  }

  /// 文件数超过上限时清理旧的
  void _cleanupIfNeeded() {
    if (_debugDir == null) return;
    try {
      final files = _debugDir!.listSync()
        ..sort((a, b) => a.path.compareTo(b.path));
      // 每组有 _photo.jpg + _log.json = 2 个文件
      final maxGroups = _maxFiles ~/ 2;
      final maxFiles = maxGroups * 2;
      if (files.length > maxFiles) {
        final toDelete = files.length - maxFiles;
        for (int i = 0; i < toDelete; i++) {
          files[i].deleteSync();
        }
        debugPrint('[DebugLogger] 清理了 $toDelete 个旧文件');
      }
    } catch (e) {
      debugPrint('[DebugLogger] 清理失败: $e');
    }
  }
}

/// 序列化 Rect 为 Map
Map<String, double>? rectToMap(ui.Rect? r) {
  if (r == null) return null;
  return {
    'left': r.left,
    'top': r.top,
    'right': r.right,
    'bottom': r.bottom,
    'width': r.width,
    'height': r.height,
  };
}
