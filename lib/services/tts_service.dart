import 'package:flutter_tts/flutter_tts.dart';

class TtsService {
  final FlutterTts _tts = FlutterTts();
  bool _isSpeaking = false;

  double _speechRate = 0.5;
  double _volume = 1.0;
  double _pitch = 1.0;

  double get speechRate => _speechRate;
  double get volume => _volume;
  double get pitch => _pitch;
  bool get isSpeaking => _isSpeaking;

  Future<void> init() async {
    await _tts.setLanguage('zh-CN');
    await _tts.setSpeechRate(_speechRate);
    await _tts.setVolume(_volume);
    await _tts.setPitch(_pitch);

    _tts.setCompletionHandler(() {
      _isSpeaking = false;
    });

    _tts.setCancelHandler(() {
      _isSpeaking = false;
    });

    _tts.setErrorHandler((msg) {
      _isSpeaking = false;
    });
  }

  Future<void> speak(String text) async {
    if (text.trim().isEmpty) return;
    // 如果正在播报，先停掉
    if (_isSpeaking) {
      await _tts.stop();
    }
    _isSpeaking = true;
    await _tts.speak(text);
  }

  Future<void> stop() async {
    await _tts.stop();
    _isSpeaking = false;
  }

  Future<void> setSpeechRate(double rate) async {
    _speechRate = rate;
    await _tts.setSpeechRate(rate);
  }

  Future<void> setVolume(double vol) async {
    _volume = vol;
    await _tts.setVolume(vol);
  }

  Future<void> setPitch(double p) async {
    _pitch = p;
    await _tts.setPitch(p);
  }

  void dispose() {
    _tts.stop();
  }
}
