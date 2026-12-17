import 'dart:async';

/// Uploads raw bytes directly using platform sockets when available.
/// Returns `(statusCode, responseText)` or `null` when unsupported (e.g. Web).
Future<({int statusCode, String body})?> uploadRawBytesPlatform({
  required Uri uri,
  required Map<String, String> headers,
  required Stream<List<int>> byteStream,
  required int totalBytes,
  required Duration responseTimeout,
  required void Function(double progress, double speedKbps) onProgress,
  bool Function()? isCancelled,
}) async {
  return null;
}
