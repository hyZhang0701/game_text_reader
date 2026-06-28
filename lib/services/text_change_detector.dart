/// 检测文本变化的服务
/// 播报触发条件（满足任一即触发）：
/// 1. 文案内容发生实质性变化（相似度低于阈值）
/// 2. 内容消失后重新出现（黑框消失再显示）
class TextChangeDetector {
  String _lastText = '';
  bool _wasEmpty = true; // 上一次是否为空（用于检测"消失后重现"）
  final double _similarityThreshold;
  double _lastSimilarity = 1.0; // 上次计算的相似度（用于调试日志）

  TextChangeDetector({double similarityThreshold = 0.85})
      : _similarityThreshold = similarityThreshold;

  /// 上次计算的相似度（用于调试日志）
  double get lastSimilarity => _lastSimilarity;

  /// 检查是否应该触发播报
  /// 返回 true 表示需要播报，false 表示跳过
  bool shouldSpeak(String newText) {
    final trimmed = newText.trim();

    // 当前无内容
    if (trimmed.isEmpty) {
      _wasEmpty = true;
      _lastSimilarity = 1.0;
      return false;
    }

    // 条件2：之前是空的，现在有内容了（黑框消失后重新出现）
    if (_wasEmpty) {
      _wasEmpty = false;
      _lastText = trimmed;
      _lastSimilarity = 0.0;
      return true;
    }

    // 条件1：内容发生了实质性变化
    final similarity = _calculateSimilarity(_lastText, trimmed);
    _lastSimilarity = similarity;
    if (similarity < _similarityThreshold) {
      _lastText = trimmed;
      return true;
    }

    // 内容没有变化，不播报
    return false;
  }

  /// 重置状态
  void reset() {
    _lastText = '';
    _wasEmpty = true;
    _lastSimilarity = 1.0;
  }

  /// 计算两个字符串的相似度 (0~1)
  double _calculateSimilarity(String a, String b) {
    if (a == b) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;

    final longer = a.length > b.length ? a : b;
    final shorter = a.length > b.length ? b : a;

    int matches = 0;
    final used = List<bool>.filled(longer.length, false);

    for (int i = 0; i < shorter.length; i++) {
      for (int j = 0; j < longer.length; j++) {
        if (!used[j] && shorter[i] == longer[j]) {
          matches++;
          used[j] = true;
          break;
        }
      }
    }

    return (2.0 * matches) / (a.length + b.length);
  }
}
