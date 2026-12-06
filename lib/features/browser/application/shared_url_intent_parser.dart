/// Parses incoming Android `ACTION_SEND` (`text/plain`) payloads into safe HTTP/HTTPS URLs.
class SharedUrlIntent {
  final String url;
  final String? subject;
  final String rawText;

  const SharedUrlIntent({
    required this.url,
    this.subject,
    required this.rawText,
  });
}

class SharedUrlIntentParser {
  SharedUrlIntentParser._();

  static final RegExp _httpUrlPattern = RegExp(
    r'https?://[^\s<>"{}|\\^`\[\]]+',
    caseSensitive: false,
  );

  static final RegExp _disallowedSchemePattern = RegExp(
    r'\b(javascript|file|content|data|blob|intent)\s*:',
    caseSensitive: false,
  );

  /// Extracts the first safe `http://` or `https://` URL from a share payload.
  ///
  /// Rejects dangerous schemes (`javascript:`, `file:`, `content:`, `data:`)
  /// and strings without a valid HTTP(S) host.
  static SharedUrlIntent? parse({
    String? text,
    String? subject,
  }) {
    final raw = (text ?? '').trim();
    if (raw.isEmpty) return null;

    for (final match in _httpUrlPattern.allMatches(raw)) {
      var candidate = match.group(0) ?? '';
      candidate = _trimTrailingPunctuation(candidate);
      if (candidate.isEmpty) continue;
      if (_disallowedSchemePattern.hasMatch(candidate)) continue;

      final uri = Uri.tryParse(candidate);
      if (uri == null) continue;
      final scheme = uri.scheme.toLowerCase();
      if (scheme != 'http' && scheme != 'https') continue;
      if (uri.host.trim().isEmpty) continue;

      final cleanSubject = subject?.trim();
      return SharedUrlIntent(
        url: uri.toString(),
        subject: (cleanSubject == null || cleanSubject.isEmpty) ? null : cleanSubject,
        rawText: raw,
      );
    }
    return null;
  }

  static String _trimTrailingPunctuation(String input) {
    var result = input;
    const trailingChars = '.,;:!?)]\'"';
    while (result.isNotEmpty && trailingChars.contains(result[result.length - 1])) {
      result = result.substring(0, result.length - 1);
    }
    return result;
  }
}
