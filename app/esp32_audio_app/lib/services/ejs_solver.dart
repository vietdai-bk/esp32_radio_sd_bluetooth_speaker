import 'dart:async';
import 'dart:convert';

import 'package:esp32_audio_app/services/youtube_challenge_solver.dart';
import 'package:flutter/services.dart';

/// Executes the bundled `yt-dlp/ejs 0.9.0` solver inside Android's offscreen
/// WebView V8 engine via [MethodChannel].
class MethodChannelEjsSolver implements YoutubeChallengeSolver {
  static const MethodChannel _channel = MethodChannel('esp32_audio_app/js_engine');

  bool _initialized = false;
  final Set<String> _cachedPlayerUrls = <String>{};

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    final libJs = await rootBundle.loadString('assets/ejs/yt.solver.lib.min.js');
    final coreJs = await rootBundle.loadString('assets/ejs/yt.solver.core.min.js');

    try {
      await _channel
          .invokeMethod<dynamic>('initEjs', <String, dynamic>{
            'libJs': libJs,
            'coreJs': coreJs,
          })
          .timeout(const Duration(seconds: 15));
      _initialized = true;
    } on TimeoutException {
      throw StateError('Hết thời gian khởi tạo bộ giải mã YouTube EJS.');
    } on PlatformException catch (e) {
      throw StateError(
        'Lỗi khởi tạo bộ giải mã YouTube (${e.code}): ${e.message ?? ''}',
      );
    }
  }

  @override
  Future<Map<String, String>> solve({
    required String playerUrl,
    required Future<String> Function() loadPlayerJs,
    required List<Map<String, dynamic>> requests,
  }) async {
    if (requests.isEmpty) return const <String, String>{};
    await _ensureInitialized();

    final requestsJson = jsonEncode(requests);
    var useCached = _cachedPlayerUrls.contains(playerUrl);

    for (var attempt = 0; attempt < 2; attempt++) {
      final playerJs = useCached ? '' : await loadPlayerJs();
      final String? rawJson;
      try {
        rawJson = await _channel
            .invokeMethod<String>('solveEjs', <String, dynamic>{
              'playerUrl': playerUrl,
              'playerJs': playerJs,
              'requestsJson': requestsJson,
            })
            .timeout(const Duration(seconds: 35));
      } on TimeoutException {
        throw StateError('Hết thời gian giải mã chữ ký phát nhạc YouTube.');
      } on PlatformException catch (e) {
        final msg = e.message ?? '';
        if (attempt == 0 &&
            (msg.contains('NEED_PLAYER_JS') || msg.contains('NOT_INITIALIZED'))) {
          if (msg.contains('NOT_INITIALIZED')) {
            _initialized = false;
            _cachedPlayerUrls.clear();
            await _ensureInitialized();
          } else {
            _cachedPlayerUrls.remove(playerUrl);
          }
          useCached = false;
          continue;
        }
        throw StateError('Lỗi giải mã YouTube (${e.code}): $msg');
      }

      if (rawJson == null || rawJson.isEmpty) {
        throw StateError('Không nhận được kết quả giải mã YouTube.');
      }

      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      if (decoded['type'] != 'result') {
        throw StateError(
          'Bộ giải mã YouTube trả lỗi: ${decoded['error'] ?? decoded['type']}',
        );
      }

      final responses = (decoded['responses'] as List<dynamic>?) ?? const [];
      final solved = <String, String>{};
      String? lastErr;
      for (final item in responses.whereType<Map<String, dynamic>>()) {
        if (item['type'] == 'result' && item['data'] is Map) {
          final map = item['data'] as Map;
          for (final entry in map.entries) {
            final k = entry.key?.toString();
            final v = entry.value?.toString();
            if (k != null && v != null && v.isNotEmpty) {
              solved[k] = v;
            }
          }
        } else if (item['type'] == 'error') {
          lastErr = item['error']?.toString();
        }
      }

      if (solved.isEmpty) {
        throw StateError(
          lastErr != null
              ? 'Không giải mã được link YouTube ($lastErr).'
              : 'Không giải mã được chữ ký phát nhạc YouTube.',
        );
      }

      _cachedPlayerUrls.add(playerUrl);
      return solved;
    }

    throw StateError('Không thể giải mã chữ ký phát nhạc YouTube.');
  }

  @override
  Future<Map<String, String>?> getPoToken(String videoId) async {
    try {
      final res = await _channel
          .invokeMethod<Map<Object?, Object?>>('getPoToken', {
            'videoId': videoId,
          })
          .timeout(const Duration(seconds: 15));
      if (res == null) return null;
      final pot = res['pot']?.toString() ?? '';
      final ua = res['ua']?.toString() ?? '';
      if (pot.isEmpty) return null;
      return <String, String>{'pot': pot, 'ua': ua};
    } catch (_) {
      return null;
    }
  }
}
