import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Uploads raw bytes via `dart:io` [HttpClient] with explicit flushing so
/// progress and speed reflect actual TCP/Wi-Fi transfer to the ESP32-C3.
Future<({int statusCode, String body})?> uploadRawBytesPlatform({
  required Uri uri,
  required Map<String, String> headers,
  required Stream<List<int>> byteStream,
  required int totalBytes,
  required Duration responseTimeout,
  required void Function(double progress, double speedKbps) onProgress,
  bool Function()? isCancelled,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.postUrl(uri).timeout(const Duration(seconds: 10));
    req.contentLength = totalBytes;
    req.bufferOutput = false;
    headers.forEach(req.headers.set);

    final startTime = DateTime.now();
    var sentBytes = 0;
    var bytesSinceFlush = 0;
    const packetSize = 8192;
    const flushThreshold = 32768;

    try {
      await for (final chunk in byteStream) {
        if (isCancelled != null && isCancelled()) {
          req.abort();
          throw StateError('Đã hủy tải tệp lên loa.');
        }

        for (var offset = 0; offset < chunk.length; offset += packetSize) {
          if (isCancelled != null && isCancelled()) {
            req.abort();
            throw StateError('Đã hủy tải tệp lên loa.');
          }
          final end = (offset + packetSize < chunk.length)
              ? offset + packetSize
              : chunk.length;
          req.add(chunk.sublist(offset, end));
          final delta = end - offset;
          sentBytes += delta;
          bytesSinceFlush += delta;

          if (bytesSinceFlush >= flushThreshold || sentBytes >= totalBytes) {
            bytesSinceFlush = 0;
            await req.flush().timeout(const Duration(seconds: 30));
          }

          final elapsedMs = DateTime.now()
              .difference(startTime)
              .inMilliseconds
              .clamp(1, 3600000);
          final speedKbps = (sentBytes / 1024.0) / (elapsedMs / 1000.0);
          final progress = (sentBytes / totalBytes).clamp(0.0, 1.0);
          onProgress(progress, speedKbps);
        }
      }
    } catch (e) {
      req.abort();
      rethrow;
    }

    final response = await req.close().timeout(responseTimeout);
    final bodyBytes = await response
        .fold<List<int>>(<int>[], (acc, part) => acc..addAll(part))
        .timeout(const Duration(seconds: 15));
    final body = utf8.decode(bodyBytes, allowMalformed: true).trim();
    return (statusCode: response.statusCode, body: body);
  } finally {
    client.close(force: true);
  }
}
