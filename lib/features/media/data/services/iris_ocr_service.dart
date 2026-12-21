import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

/// Text-extraction boundary for Iris ("Extract text") and, later, the
/// searchable-PDF OCR program (`AN-PARITY-OCR`). The runner is injectable
/// so host tests exercise composition without the platform ML Kit.
typedef OcrRunner = Future<String> Function(String imagePath);

class IrisOcrService {
  IrisOcrService({OcrRunner? runner}) : _runner = runner ?? _mlKitRun;

  final OcrRunner _runner;

  /// Recognizes Latin-script text in the image at [imagePath], preserving
  /// block/line structure. Returns an empty string when no text is found.
  Future<String> recognizeText(String imagePath) => _runner(imagePath);

  static Future<String> _mlKitRun(String imagePath) async {
    final recognizer =
        TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final result =
          await recognizer.processImage(InputImage.fromFilePath(imagePath));
      final lines = <String>[];
      for (final block in result.blocks) {
        for (final line in block.lines) {
          lines.add(line.text);
        }
      }
      return lines.join('\n');
    } finally {
      await recognizer.close();
    }
  }
}
