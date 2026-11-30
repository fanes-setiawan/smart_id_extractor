import 'dart:collection';
import 'dart:io';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

// Single recognizer for the app lifetime to save resources and avoid re-initialization.
final TextRecognizer _recognizer =
    TextRecognizer(script: TextRecognitionScript.latin);

final LinkedHashMap<String, Future<RecognizedText>> _cache = LinkedHashMap();

/// Runs ML Kit OCR on [file] with a shared recognizer and a small LRU cache,
/// so crop -> extract -> fallback flows never recognize the same capture twice.
///
/// The key includes size + mtime: a host app that overwrites the same path
/// with a new customer's photo will never get stale previous OCR results.
Future<RecognizedText> recognizeFile(File file) async {
  final FileStat stat = await file.stat();
  final String key = '${file.absolute.path}|${stat.size}|'
      '${stat.modified.microsecondsSinceEpoch}';
  final Future<RecognizedText>? hit = _cache.remove(key);
  if (hit != null) return _cache[key] = hit;

  final Future<RecognizedText> future =
      _recognizer.processImage(InputImage.fromFile(file));
  _cache[key] = future;
  if (_cache.length > 4) _cache.remove(_cache.keys.first);

  // Failed results must not be served from cache on retry.
  future.then<void>((_) {}, onError: (Object _) {
    if (identical(_cache[key], future)) _cache.remove(key);
  });
  return future;
}
