import 'package:flutter/material.dart';

/// 单区域 ROI 选择组件
/// 用户拖拽选择一个大框，框住角色名+对话内容
class RoiSelector extends StatefulWidget {
  final ValueChanged<Rect> onRoiChanged;
  final bool enabled;

  const RoiSelector({
    super.key,
    required this.onRoiChanged,
    this.enabled = true,
  });

  @override
  State<RoiSelector> createState() => _RoiSelectorState();
}

class _RoiSelectorState extends State<RoiSelector> {
  Rect? _roi;
  Offset? _startPoint;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          onPanStart: widget.enabled
              ? (details) {
                  setState(() {
                    _startPoint = details.localPosition;
                    _roi = null;
                  });
                }
              : null,
          onPanUpdate: widget.enabled
              ? (details) {
                  if (_startPoint == null) return;
                  setState(() {
                    _roi = Rect.fromPoints(_startPoint!, details.localPosition);
                  });
                }
              : null,
          onPanEnd: widget.enabled
              ? (details) {
                  if (_roi != null) {
                    final size = constraints.biggest;
                    final normalizedRoi = Rect.fromLTRB(
                      (_roi!.left / size.width).clamp(0.0, 1.0),
                      (_roi!.top / size.height).clamp(0.0, 1.0),
                      (_roi!.right / size.width).clamp(0.0, 1.0),
                      (_roi!.bottom / size.height).clamp(0.0, 1.0),
                    );
                    widget.onRoiChanged(normalizedRoi);
                  }
                  _startPoint = null;
                }
              : null,
          child: CustomPaint(
            size: constraints.biggest,
            painter: _RoiPainter(roi: _roi, enabled: widget.enabled),
          ),
        );
      },
    );
  }
}

class _RoiPainter extends CustomPainter {
  final Rect? roi;
  final bool enabled;

  _RoiPainter({this.roi, this.enabled = true});

  @override
  void paint(Canvas canvas, Size size) {
    if (roi == null) {
      if (enabled) {
        final textPainter = TextPainter(
          text: const TextSpan(
            text: '请框选整个对话框区域（包含角色名和对话内容）',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.bold,
              shadows: [Shadow(blurRadius: 6, color: Colors.black)],
            ),
          ),
          textDirection: TextDirection.ltr,
        );
        textPainter.layout(maxWidth: size.width * 0.8);
        textPainter.paint(
          canvas,
          Offset(
            (size.width - textPainter.width) / 2,
            size.height * 0.15,
          ),
        );
      }
      return;
    }

    // 半透明遮罩
    final maskPaint = Paint()..color = Colors.black.withValues(alpha: 0.4);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, roi!.top), maskPaint);
    canvas.drawRect(
        Rect.fromLTWH(0, roi!.top, roi!.left, roi!.height), maskPaint);
    canvas.drawRect(
        Rect.fromLTWH(
            roi!.right, roi!.top, size.width - roi!.right, roi!.height),
        maskPaint);
    canvas.drawRect(
        Rect.fromLTWH(0, roi!.bottom, size.width, size.height - roi!.bottom),
        maskPaint);

    // 边框
    final borderPaint = Paint()
      ..color = Colors.blue
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    canvas.drawRect(roi!, borderPaint);

    // 半透明填充
    final fillPaint = Paint()..color = Colors.blue.withValues(alpha: 0.1);
    canvas.drawRect(roi!, fillPaint);

    // 四角装饰
    final cornerPaint = Paint()
      ..color = Colors.blue
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;
    const cl = 20.0;
    canvas.drawLine(
        roi!.topLeft, roi!.topLeft + const Offset(cl, 0), cornerPaint);
    canvas.drawLine(
        roi!.topLeft, roi!.topLeft + const Offset(0, cl), cornerPaint);
    canvas.drawLine(
        roi!.topRight, roi!.topRight + const Offset(-cl, 0), cornerPaint);
    canvas.drawLine(
        roi!.topRight, roi!.topRight + const Offset(0, cl), cornerPaint);
    canvas.drawLine(
        roi!.bottomLeft, roi!.bottomLeft + const Offset(cl, 0), cornerPaint);
    canvas.drawLine(
        roi!.bottomLeft, roi!.bottomLeft + const Offset(0, -cl), cornerPaint);
    canvas.drawLine(
        roi!.bottomRight, roi!.bottomRight + const Offset(-cl, 0), cornerPaint);
    canvas.drawLine(
        roi!.bottomRight, roi!.bottomRight + const Offset(0, -cl), cornerPaint);
  }

  @override
  bool shouldRepaint(covariant _RoiPainter oldDelegate) {
    return roi != oldDelegate.roi || enabled != oldDelegate.enabled;
  }
}
