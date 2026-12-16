import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Sesli arama oturumunun sonucu.
enum VoiceOutcome {
  /// Söylenen cümle anlaşıldı; [VoiceResult.text] dolu.
  heard,

  /// Dinlendi ama anlaşılır bir şey duyulmadı.
  nothingHeard,

  /// Mikrofon izni yok ya da cihaz/tarayıcı konuşma tanımayı desteklemiyor.
  unavailable,
}

class VoiceResult {
  const VoiceResult(this.outcome, [this.text = '']);
  final VoiceOutcome outcome;
  final String text;
}

/// Mikrofondan Türkçe konuşmayı metne çevirir. Ses kaydedilmez ve
/// sunucumuza gönderilmez; yalnızca çıkan metin aramaya gider.
abstract class VoiceInput {
  /// Dinlemeye başlar; konuşma bitince (sessizlik ya da [stop]) döner.
  /// [onPartial] söylenenleri anlık olarak verir.
  Future<VoiceResult> listen({required void Function(String) onPartial});

  /// Dinlemeyi erken bitirir; o ana kadar duyulan metinle [listen] döner.
  Future<void> stop();

  /// Dinlemeyi sonuçsuz iptal eder (ekrandan çıkılırken).
  Future<void> cancel();
}

/// `speech_to_text`: iOS'ta Speech framework, Android'de SpeechRecognizer,
/// web'de tarayıcının Web Speech API'si (Chrome, Edge, Safari).
class DeviceVoiceInput implements VoiceInput {
  DeviceVoiceInput([SpeechToText? speech]) : _speech = speech ?? SpeechToText();

  final SpeechToText _speech;
  Completer<VoiceResult>? _session;
  String _text = '';

  static String get _locale => kIsWeb ? 'tr-TR' : 'tr_TR';

  void _finish(VoiceResult result) {
    final session = _session;
    if (session != null && !session.isCompleted) session.complete(result);
  }

  void _finishWithText() => _finish(
    _text.trim().isEmpty
        ? const VoiceResult(VoiceOutcome.nothingHeard)
        : VoiceResult(VoiceOutcome.heard, _text.trim()),
  );

  void _onStatus(String status) {
    if (status == SpeechToText.doneStatus) _finishWithText();
  }

  void _onError(SpeechRecognitionError error) {
    // İzin reddi ve desteklenmeyen tarayıcı kalıcı hatadır; "no match" ve
    // "speech timeout" yalnızca bir şey duyulmadığı anlamına gelir.
    final denied = RegExp(
      r'permission|not-allowed|service-not-allowed|audio-capture|insufficient',
      caseSensitive: false,
    ).hasMatch(error.errorMsg);
    if (denied) {
      _finish(const VoiceResult(VoiceOutcome.unavailable));
    } else {
      _finishWithText();
    }
  }

  @override
  Future<VoiceResult> listen({required void Function(String) onPartial}) async {
    await cancel();
    final session = _session = Completer<VoiceResult>();
    _text = '';
    try {
      final ready = await _speech.initialize(
        onStatus: _onStatus,
        onError: _onError,
      );
      if (!ready) return const VoiceResult(VoiceOutcome.unavailable);
      await _speech.listen(
        onResult: (SpeechRecognitionResult r) {
          _text = r.recognizedWords;
          onPartial(_text);
          if (r.finalResult) _finishWithText();
        },
        listenOptions: SpeechListenOptions(
          localeId: _locale,
          partialResults: true,
          cancelOnError: true,
          listenMode: ListenMode.search,
          pauseFor: const Duration(seconds: 3),
          listenFor: const Duration(seconds: 15),
        ),
      );
    } on Exception {
      _finish(const VoiceResult(VoiceOutcome.unavailable));
    }
    return session.future;
  }

  @override
  Future<void> stop() async {
    if (_speech.isListening) await _speech.stop();
    _finishWithText();
  }

  @override
  Future<void> cancel() async {
    if (_speech.isListening) await _speech.cancel();
    _finish(const VoiceResult(VoiceOutcome.nothingHeard));
    _session = null;
  }
}

/// Testlerde sahte bir girişle override edilir.
final voiceInputProvider = Provider<VoiceInput>((ref) => DeviceVoiceInput());
