import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:esp32_audio_app/services/youtube_challenge_solver.dart';
import 'package:esp32_audio_app/utils/mp4_to_adts.dart';
import 'package:http/http.dart' as http;

class YoutubeService {
  YoutubeService({
    http.Client? client,
    YoutubeChallengeSolver? solver,
  })  : _client = client ?? http.Client(),
        _solver = solver;

  final http.Client _client;
  final YoutubeChallengeSolver? _solver;
  final Map<String, String> _playerJsCache = <String, String>{};

  static const String _chromeUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const String _tvUa = 'Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version';

  static const String _tvClientVersion = '5.20260707';
  static const String _iosUa =
      'com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';
  static const String _androidVrUa =
      'com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';

  static final RegExp _stsRegex = RegExp(r'"STS":(\d+)');
  static final RegExp _vdRegex = RegExp(r'"visitorData":"([^"]+)"');
  static final RegExp _jsUrlRegex = RegExp(r'"jsUrl":"([^"]+)"');

  Future<List<String>> fetchSuggestions(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    try {
      final uri = Uri.https(
        'suggestqueries-clients6.youtube.com',
        '/complete/search',
        {
          'client': 'youtube',
          'ds': 'yt',
          'hl': 'vi',
          'gl': 'VN',
          'q': trimmed,
        },
      );
      final resp = await _client
          .get(uri, headers: const {'User-Agent': _chromeUa})
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return const [];
      }

      final raw = utf8.decode(resp.bodyBytes, allowMalformed: true);
      final start = raw.indexOf('(');
      final end = raw.lastIndexOf(')');
      if (start == -1 || end <= start) return const [];

      final decoded = jsonDecode(raw.substring(start + 1, end));
      if (decoded is! List || decoded.length < 2 || decoded[1] is! List) {
        return const [];
      }

      final suggestions = <String>[];
      for (final item in decoded[1] as List) {
        if (item is List && item.isNotEmpty && item[0] is String) {
          final text = (item[0] as String).trim();
          if (text.isNotEmpty && !suggestions.contains(text)) {
            suggestions.add(text);
            if (suggestions.length >= 6) break;
          }
        }
      }
      return suggestions;
    } catch (_) {
      return const [];
    }
  }

  Future<List<YoutubeTrackResult>> searchVideos(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final http.Response resp;
    try {
      resp = await _client
          .post(
            Uri.parse('https://www.youtube.com/youtubei/v1/search?prettyPrint=false'),
            headers: const {
              'Content-Type': 'application/json',
              'User-Agent': _chromeUa,
            },
            body: jsonEncode({
              'query': trimmed,
              'params': 'EgIQAQ%3D%3D',
              'context': {
                'client': {
                  'clientName': 'WEB',
                  'clientVersion': '2.20250312.04.00',
                  'hl': 'vi',
                  'gl': 'VN',
                },
              },
            }),
          )
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw StateError(
        'Hết thời gian tìm kiếm trên YouTube (kiểm tra kết nối Internet).',
      );
    }

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError('Tìm kiếm YouTube lỗi HTTP ${resp.statusCode}.');
    }

    final root = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final sections = (((root['contents'] as Map?)?['twoColumnSearchResultsRenderer']
                as Map?)?['primaryContents'] as Map?)?['sectionListRenderer']
            ?['contents'] as List<dynamic>? ??
        const [];

    final results = <YoutubeTrackResult>[];
    for (final section in sections.whereType<Map<String, dynamic>>()) {
      final items = (section['itemSectionRenderer'] as Map?)?['contents']
              as List<dynamic>? ??
          const [];
      for (final item in items.whereType<Map<String, dynamic>>()) {
        final vr = item['videoRenderer'];
        if (vr is! Map<String, dynamic>) continue;

        final videoId = vr['videoId']?.toString() ?? '';
        if (videoId.isEmpty) continue;

        final lengthText =
            (vr['lengthText'] as Map?)?['simpleText']?.toString().trim() ?? '';
        final duration = _parseDuration(lengthText);
        if (duration == null ||
            duration.inSeconds <= 0 ||
            duration.inSeconds > 2700) {
          continue;
        }

        final title = _joinRuns((vr['title'] as Map?)?['runs']);
        if (title.isEmpty) continue;
        final author = _joinRuns((vr['ownerText'] as Map?)?['runs']);

        final estMb = ((duration.inSeconds * 16.0) / 1024.0).clamp(0.3, 30.0);
        results.add(
          YoutubeTrackResult(
            videoId: videoId,
            title: title,
            author: author.isNotEmpty ? author : 'YouTube',
            durationLabel: _formatDuration(duration),
            thumbnailUrl: 'https://i.ytimg.com/vi/$videoId/mqdefault.jpg',
            estimatedSizeMb: double.parse(estMb.toStringAsFixed(1)),
          ),
        );
        if (results.length >= 12) return results;
      }
    }
    return results;
  }

  /// Downloads audio from YouTube (IOS HLS primary, TVHTML5 + EJS fallback)
  /// and returns ADTS `.aac` bytes directly playable by the ESP32-C3 decoder.
  Future<Uint8List> downloadAdtsAac(
    String videoId, {
    required void Function(double progress) onProgress,
    bool Function()? isCancelled,
    String? serverUrl,
  }) async {
    void checkCancelled() {
      if (isCancelled != null && isCancelled()) {
        throw StateError('Đã hủy tải từ YouTube.');
      }
    }

    onProgress(0.03);
    checkCancelled();

    final trimmedServer = (serverUrl ?? '').trim();
    if (trimmedServer.isNotEmpty) {
      final serverBytes = await _downloadViaServer(
        trimmedServer,
        videoId,
        onProgress: onProgress,
        checkCancelled: checkCancelled,
      );
      onProgress(1.0);
      return serverBytes;
    }

    // Primary fast path: IOS 21.26.4 HLS AAC-LC segments (no EJS / no 1MB 403 cap)
    final hlsBytes = await _tryDownloadViaIosHls(
      videoId,
      onProgress: onProgress,
      checkCancelled: checkCancelled,
    );
    if (hlsBytes != null) {
      onProgress(1.0);
      return hlsBytes;
    }

    // Secondary path: ANDROID_VR 1.60.19 direct audio/mp4 (no EJS / no 1MB 403 cap)
    final vrBytes = await _tryDownloadViaAndroidVr(
      videoId,
      onProgress: onProgress,
      checkCancelled: checkCancelled,
    );
    if (vrBytes != null) {
      onProgress(1.0);
      return vrBytes;
    }

    // Fallback path: TVHTML5 + EJS challenge solver
    return _downloadViaTvEjs(
      videoId,
      onProgress: onProgress,
      checkCancelled: checkCancelled,
    );
  }

  static String _normalizeServerBaseUrl(String raw) {
    var s = raw.trim();
    if (s.endsWith('/')) s = s.substring(0, s.length - 1);
    final uri = Uri.tryParse(s);
    if (uri != null &&
        uri.host.toLowerCase() == 'huggingface.co' &&
        uri.pathSegments.length >= 3 &&
        uri.pathSegments[0] == 'spaces') {
      final owner = uri.pathSegments[1].toLowerCase().replaceAll('_', '-');
      final space = uri.pathSegments[2].toLowerCase().replaceAll('_', '-');
      return 'https://$owner-$space.hf.space';
    }
    return s;
  }

  Future<Uint8List> _downloadViaServer(
    String baseUrl,
    String videoId, {
    required void Function(double progress) onProgress,
    required void Function() checkCancelled,
  }) async {
    final normalized = _normalizeServerBaseUrl(baseUrl);
    final isHuggingFaceSpace = normalized.contains('.hf.space');

    if (!isHuggingFaceSpace) {
      final uri = Uri.parse('$normalized/audio').replace(
        queryParameters: {'v': videoId},
      );
      final req = http.Request('GET', uri);
      final res = await _client.send(req).timeout(const Duration(seconds: 95));
      if (res.statusCode != 200) {
        final errBody = await res.stream.bytesToString();
        throw StateError(
          'Server YouTube lỗi HTTP ${res.statusCode}: ${errBody.length > 180 ? errBody.substring(0, 180) : errBody}',
        );
      }

      final total = res.contentLength ?? 0;
      final out = BytesBuilder(copy: false);
      await for (final chunk
          in res.stream.timeout(const Duration(seconds: 45))) {
        checkCancelled();
        out.add(chunk);
        if (total > 0) {
          onProgress(0.10 + (out.length / total).clamp(0.0, 1.0) * 0.88);
        }
      }
      final result = out.takeBytes();
      if (result.length < 1024 ||
          result[0] != 0xFF ||
          (result[1] & 0xF6) != 0xF0) {
        throw StateError('Server trả về file không đúng định dạng AAC.');
      }
      return result;
    }

    // 1. Trigger Gradio 5 API call (Hugging Face Spaces)
    final callResp = await _client
        .post(
          Uri.parse('$normalized/gradio_api/call/download_audio'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'data': [videoId],
          }),
        )
        .timeout(const Duration(seconds: 25));

    if (callResp.statusCode != 200) {
      throw StateError(
        'Server YouTube lỗi HTTP ${callResp.statusCode}: ${callResp.body.length > 160 ? callResp.body.substring(0, 160) : callResp.body}',
      );
    }

    final callJson = jsonDecode(callResp.body) as Map<String, dynamic>;
    final eventId = callJson['event_id']?.toString() ?? '';
    if (eventId.isEmpty) {
      throw StateError('Server YouTube không trả về event_id.');
    }

    onProgress(0.15);
    checkCancelled();

    // 2. Poll SSE result from Gradio 5
    final sseResp = await _client
        .get(Uri.parse('$normalized/gradio_api/call/download_audio/$eventId'))
        .timeout(const Duration(seconds: 120));

    if (sseResp.statusCode != 200) {
      throw StateError('Server YouTube lỗi SSE HTTP ${sseResp.statusCode}.');
    }

    final sseText = utf8.decode(sseResp.bodyBytes, allowMalformed: true);
    String? eventType;
    String? dataLine;
    for (final rawLine in sseText.split('\n')) {
      final line = rawLine.trim();
      if (line.startsWith('event:')) {
        eventType = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        dataLine = line.substring(5).trim();
      }
    }

    if (eventType == 'error') {
      throw StateError('Server YouTube báo lỗi: ${dataLine ?? "không rõ"}');
    }
    if (dataLine == null || dataLine.isEmpty) {
      throw StateError('Server YouTube không trả về dữ liệu file.');
    }

    final decoded = jsonDecode(dataLine);
    String? fileUrl;
    String? serverErr;
    if (decoded is List && decoded.isNotEmpty) {
      final first = decoded.first;
      if (first is Map<String, dynamic>) {
        fileUrl = first['url']?.toString();
        if ((fileUrl == null || fileUrl.isEmpty) && first['path'] != null) {
          fileUrl = '$normalized/gradio_api/file=${first['path']}';
        }
      }
      if (decoded.length > 1 && decoded[1] != null) {
        final msg = decoded[1].toString().trim();
        if (msg.isNotEmpty) serverErr = msg;
      }
    }
    if (fileUrl == null || fileUrl.isEmpty) {
      throw StateError(
        serverErr ?? 'Không tìm thấy link tải AAC từ server.',
      );
    }

    onProgress(0.45);
    checkCancelled();

    // 3. Download the generated .aac file
    final req = http.Request('GET', Uri.parse(fileUrl));
    final res = await _client.send(req).timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) {
      throw StateError('Tải file AAC từ server thất bại (HTTP ${res.statusCode}).');
    }

    final total = res.contentLength ?? 0;
    final out = BytesBuilder(copy: false);
    await for (final chunk in res.stream.timeout(const Duration(seconds: 45))) {
      checkCancelled();
      out.add(chunk);
      if (total > 0) {
        onProgress(0.45 + (out.length / total).clamp(0.0, 1.0) * 0.53);
      }
    }
    final result = out.takeBytes();
    if (result.length < 1024 ||
        result[0] != 0xFF ||
        (result[1] & 0xF6) != 0xF0) {
      throw StateError('File tải về từ server không đúng định dạng AAC.');
    }
    return result;
  }

  Future<Uint8List?> _tryDownloadViaIosHls(
    String videoId, {
    required void Function(double progress) onProgress,
    required void Function() checkCancelled,
  }) async {
    String? hlsUrl;
    for (var attempt = 0; attempt < 4; attempt++) {
      checkCancelled();
      try {
        final resp = await _client
            .post(
              Uri.parse('https://www.youtube.com/youtubei/v1/player?prettyPrint=false'),
              headers: const {
                'Content-Type': 'application/json',
                'User-Agent': _iosUa,
              },
              body: jsonEncode({
                'videoId': videoId,
                'context': {
                  'client': {
                    'clientName': 'IOS',
                    'clientVersion': '21.26.4',
                    'deviceMake': 'Apple',
                    'deviceModel': 'iPhone16,2',
                    'osName': 'iPhone',
                    'osVersion': '18.3.2.22D82',
                    'hl': 'en',
                  },
                },
                'contentCheckOk': true,
                'racyCheckOk': true,
              }),
            )
            .timeout(const Duration(seconds: 10));

        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          continue;
        }
        final json = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
        final playStatus = json['playabilityStatus'] as Map<String, dynamic>? ?? const {};
        if (playStatus['status'] != 'OK') {
          continue;
        }
        final candidate =
            (json['streamingData'] as Map<String, dynamic>?)?['hlsManifestUrl']
                ?.toString();
        if (candidate != null && candidate.isNotEmpty) {
          hlsUrl = candidate;
          break;
        }
      } catch (e) {
        if (e is StateError && e.message.contains('Đã hủy')) rethrow;
      }
    }

    if (hlsUrl == null) return null;

    onProgress(0.08);
    checkCancelled();

    try {
      final masterResp = await _client
          .get(Uri.parse(hlsUrl), headers: const {'User-Agent': _iosUa})
          .timeout(const Duration(seconds: 12));
      if (masterResp.statusCode < 200 || masterResp.statusCode >= 300) {
        return null;
      }
      final masterText = utf8.decode(masterResp.bodyBytes, allowMalformed: true);
      final audioLines = masterText
          .split('\n')
          .where((l) => l.contains('TYPE=AUDIO') && l.contains('URI="'))
          .toList();
      if (audioLines.isEmpty) return null;

      final preferred = audioLines.where((l) => l.contains('GROUP-ID="234"')).toList();
      final chosenLine = preferred.isNotEmpty ? preferred.last : audioLines.last;
      final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(chosenLine);
      if (uriMatch == null) return null;

      final mediaResp = await _client
          .get(Uri.parse(uriMatch.group(1)!), headers: const {'User-Agent': _iosUa})
          .timeout(const Duration(seconds: 12));
      if (mediaResp.statusCode < 200 || mediaResp.statusCode >= 300) {
        return null;
      }

      final segUrls = utf8
          .decode(mediaResp.bodyBytes, allowMalformed: true)
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && !l.startsWith('#'))
          .toList();
      if (segUrls.isEmpty) return null;

      onProgress(0.14);
      final out = BytesBuilder(copy: false);
      const batchSize = 4;
      var completed = 0;

      for (var start = 0; start < segUrls.length; start += batchSize) {
        checkCancelled();
        final end = (start + batchSize < segUrls.length)
            ? start + batchSize
            : segUrls.length;
        final batch = segUrls.sublist(start, end);
        final parts = await Future.wait(
          batch.map((url) async {
            final segResp = await _client
                .get(Uri.parse(url), headers: const {'User-Agent': _iosUa})
                .timeout(const Duration(seconds: 15));
            if (segResp.statusCode != 200 && segResp.statusCode != 206) {
              throw StateError('HLS HTTP ${segResp.statusCode}');
            }
            return _stripId3ToAdts(segResp.bodyBytes);
          }),
        );

        for (final part in parts) {
          if (part.isEmpty) return null;
          out.add(part);
        }
        completed += parts.length;
        onProgress(0.14 + (completed / segUrls.length) * 0.84);
      }

      final result = out.takeBytes();
      if (result.length < 1024 ||
          result[0] != 0xFF ||
          (result[1] & 0xF6) != 0xF0) {
        return null;
      }
      return result;
    } catch (e) {
      if (e is StateError && e.message.contains('Đã hủy')) rethrow;
      return null;
    }
  }

  Future<Uint8List?> _tryDownloadViaAndroidVr(
    String videoId, {
    required void Function(double progress) onProgress,
    required void Function() checkCancelled,
  }) async {
    try {
      final resp = await _client
          .post(
            Uri.parse(
              'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
            ),
            headers: const {
              'Content-Type': 'application/json',
              'User-Agent': _androidVrUa,
            },
            body: jsonEncode({
              'videoId': videoId,
              'context': {
                'client': {
                  'clientName': 'ANDROID_VR',
                  'clientVersion': '1.60.19',
                  'deviceMake': 'Oculus',
                  'deviceModel': 'Quest 3',
                  'androidSdkVersion': 32,
                  'osName': 'Android',
                  'osVersion': '12L',
                  'hl': 'en',
                },
              },
              'contentCheckOk': true,
              'racyCheckOk': true,
            }),
          )
          .timeout(const Duration(seconds: 10));

      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final json = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      final playStatus =
          json['playabilityStatus'] as Map<String, dynamic>? ?? const {};
      if (playStatus['status'] != 'OK') return null;

      final streaming =
          json['streamingData'] as Map<String, dynamic>? ?? const {};
      final formats = (streaming['adaptiveFormats'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .where((f) {
            final mime = (f['mimeType'] as String? ?? '').toLowerCase();
            final url = f['url'] as String? ?? '';
            return mime.contains('audio/mp4') && url.isNotEmpty;
          })
          .toList();
      if (formats.isEmpty) return null;

      formats.sort((a, b) {
        final ia = (a['itag'] as num?)?.toInt() ?? 0;
        final ib = (b['itag'] as num?)?.toInt() ?? 0;
        if (ia == 140) return -1;
        if (ib == 140) return 1;
        return ib.compareTo(ia);
      });

      final chosen = formats.first;
      final url = chosen['url'] as String;
      final totalBytes =
          int.tryParse((chosen['contentLength'] ?? '').toString()) ?? 0;

      onProgress(0.10);
      final builder = BytesBuilder(copy: false);
      if (totalBytes > 0) {
        const chunkSize = 512 * 1024;
        var received = 0;
        while (received < totalBytes) {
          checkCancelled();
          final end = (received + chunkSize - 1 < totalBytes)
              ? received + chunkSize - 1
              : totalBytes - 1;
          final req = http.Request('GET', Uri.parse(url))
            ..headers['User-Agent'] = _androidVrUa
            ..headers['Range'] = 'bytes=$received-$end';
          final res =
              await _client.send(req).timeout(const Duration(seconds: 20));
          if (res.statusCode != 200 && res.statusCode != 206) {
            return null;
          }
          await for (final chunk in res.stream) {
            checkCancelled();
            builder.add(chunk);
          }
          received = builder.length;
          onProgress(0.10 + (received / totalBytes).clamp(0.0, 1.0) * 0.82);
        }
      } else {
        final req = http.Request('GET', Uri.parse(url))
          ..headers['User-Agent'] = _androidVrUa;
        final res =
            await _client.send(req).timeout(const Duration(seconds: 25));
        if (res.statusCode != 200 && res.statusCode != 206) return null;
        await for (final chunk in res.stream) {
          checkCancelled();
          builder.add(chunk);
        }
      }

      onProgress(0.95);
      checkCancelled();
      final aacBytes = Mp4ToAdtsExtractor.extract(builder.takeBytes());
      if (aacBytes.length < 1024) return null;
      return aacBytes;
    } catch (e) {
      if (e is StateError && e.message.contains('Đã hủy')) rethrow;
      return null;
    }
  }

  static Uint8List _stripId3ToAdts(Uint8List bytes) {
    var offset = 0;
    if (bytes.length >= 10 &&
        bytes[0] == 0x49 &&
        bytes[1] == 0x44 &&
        bytes[2] == 0x33) {
      final tagSize = ((bytes[6] & 0x7F) << 21) |
          ((bytes[7] & 0x7F) << 14) |
          ((bytes[8] & 0x7F) << 7) |
          (bytes[9] & 0x7F);
      offset = 10 + tagSize;
    }
    if (offset >= bytes.length) return Uint8List(0);
    final sliced = offset == 0 ? bytes : bytes.sublist(offset);
    if (sliced.length < 7 || sliced[0] != 0xFF || (sliced[1] & 0xF6) != 0xF0) {
      return Uint8List(0);
    }
    return sliced;
  }

  Future<Uint8List> _downloadViaTvEjs(
    String videoId, {
    required void Function(double progress) onProgress,
    required void Function() checkCancelled,
  }) async {
    final solver = _solver;
    if (solver == null) {
      throw StateError('Chưa cấu hình trình giải mã YouTube EJS.');
    }

    onProgress(0.05);
    checkCancelled();

    for (var attempt = 0; attempt < 2; attempt++) {
      String? poToken;
      String? poUa;
      if (attempt == 1) {
        onProgress(0.06);
        final poRes = await solver.getPoToken(videoId);
        poToken = poRes?['pot'];
        poUa = poRes?['ua'];
      }
      final useWebWithPot = poToken != null && poToken.isNotEmpty;
      final reqUa = useWebWithPot && (poUa?.isNotEmpty ?? false)
          ? poUa!
          : (useWebWithPot ? _chromeUa : _tvUa);

      // Stage 1: Watch page metadata (STS, visitorData, player jsUrl)
      final http.Response watchResp;
      try {
        watchResp = await _client
            .get(
              Uri.parse('https://www.youtube.com/watch?v=$videoId'),
              headers: const {
                'User-Agent': _chromeUa,
                'Accept-Language': 'en-US,en;q=0.9',
              },
            )
            .timeout(const Duration(seconds: 15));
      } on TimeoutException {
        throw StateError(
          'Hết thời gian kết nối YouTube (bước đọc trang video).',
        );
      }

      if (watchResp.statusCode < 200 || watchResp.statusCode >= 300) {
        throw StateError('Không mở được video YouTube (HTTP ${watchResp.statusCode}).');
      }

      final watchHtml = utf8.decode(watchResp.bodyBytes, allowMalformed: true);
      final stsMatch = _stsRegex.firstMatch(watchHtml);
      final vdMatch = _vdRegex.firstMatch(watchHtml);
      final jsMatch = _jsUrlRegex.firstMatch(watchHtml);
      if (stsMatch == null || jsMatch == null) {
        throw StateError('Không lấy được thông số phát nhạc từ YouTube.');
      }
      final sts = int.parse(stsMatch.group(1)!);
      final visitorData = vdMatch?.group(1) ?? '';
      final jsRel = jsMatch.group(1)!;
      final playerUrl = jsRel.startsWith('http')
          ? jsRel
          : 'https://www.youtube.com$jsRel';

      onProgress(0.08);
      checkCancelled();

      // Stage 2: TVHTML5 (attempt 0) or WEB + PO Token (attempt 1) Innertube player request
      final http.Response playerResp;
      try {
        playerResp = await _client
            .post(
              Uri.parse('https://www.youtube.com/youtubei/v1/player?prettyPrint=false'),
              headers: {
                'Content-Type': 'application/json',
                'User-Agent': reqUa,
                'X-YouTube-Client-Name': useWebWithPot ? '1' : '7',
                'X-YouTube-Client-Version':
                    useWebWithPot ? '2.20250312.04.00' : _tvClientVersion,
                if (visitorData.isNotEmpty) 'X-Goog-Visitor-Id': visitorData,
              },
              body: jsonEncode({
                'videoId': videoId,
                'context': {
                  'client': {
                    'clientName': useWebWithPot ? 'WEB' : 'TVHTML5',
                    'clientVersion':
                        useWebWithPot ? '2.20250312.04.00' : _tvClientVersion,
                    'hl': 'en',
                    if (visitorData.isNotEmpty) 'visitorData': visitorData,
                  },
                },
                'playbackContext': {
                  'contentPlaybackContext': {'signatureTimestamp': sts},
                },
                if (useWebWithPot)
                  'serviceIntegrityDimensions': {
                    'poToken': poToken,
                  },
                'contentCheckOk': true,
                'racyCheckOk': true,
              }),
            )
            .timeout(const Duration(seconds: 15));
      } on TimeoutException {
        throw StateError('Hết thời gian lấy link âm thanh từ YouTube.');
      }

      if (playerResp.statusCode < 200 || playerResp.statusCode >= 300) {
        throw StateError(
          'Lấy link YouTube thất bại (HTTP ${playerResp.statusCode}).',
        );
      }

      final playerJson =
          jsonDecode(utf8.decode(playerResp.bodyBytes)) as Map<String, dynamic>;
      final playStatus =
          playerJson['playabilityStatus'] as Map<String, dynamic>? ?? const {};
      if (playStatus['status'] != 'OK') {
        final reason = playStatus['reason']?.toString().trim();
        throw StateError(
          (reason != null && reason.isNotEmpty)
              ? reason
              : 'Video này không khả dụng để tải về.',
        );
      }

      final streamingData =
          playerJson['streamingData'] as Map<String, dynamic>? ?? const {};
      final candidates = _orderedAudioMp4Formats(streamingData);
      if (candidates.isEmpty) {
        throw StateError('Video này không có luồng MP4 chứa âm thanh AAC.');
      }

      var retryFreshSession = false;
      for (var candIdx = 0; candIdx < candidates.length; candIdx++) {
        final chosenFormat = candidates[candIdx];
        final formatTotalBytes =
            int.tryParse(chosenFormat['contentLength']?.toString() ?? '') ?? 0;

        late String rawUrl;
        String? sig;
        var sp = 'sig';

        if (chosenFormat['url'] is String &&
            (chosenFormat['url'] as String).isNotEmpty) {
          rawUrl = chosenFormat['url'] as String;
        } else if (chosenFormat['signatureCipher'] is String) {
          final cipherParams =
              Uri.splitQueryString(chosenFormat['signatureCipher'] as String);
          rawUrl = cipherParams['url'] ?? '';
          sig = cipherParams['s'];
          sp = (cipherParams['sp']?.isNotEmpty ?? false)
              ? cipherParams['sp']!
              : 'sig';
        } else {
          continue;
        }

        if (rawUrl.isEmpty) continue;

        onProgress(0.12);
        checkCancelled();

        // Stage 3: Solve n / sig challenges via EJS solver
        var finalUri = Uri.parse(rawUrl);
        final queryParams = Map<String, String>.from(finalUri.queryParameters);
        final nVal = queryParams['n'];

        final challenges = <Map<String, dynamic>>[];
        if (nVal != null && nVal.isNotEmpty) {
          challenges.add(<String, dynamic>{
            'type': 'n',
            'challenges': <String>[nVal],
          });
        }
        if (sig != null && sig.isNotEmpty) {
          challenges.add(<String, dynamic>{
            'type': 'sig',
            'challenges': <String>[sig],
          });
        }

        if (challenges.isNotEmpty) {
          final solved = await solver.solve(
            playerUrl: playerUrl,
            loadPlayerJs: () => _loadPlayerJs(playerUrl),
            requests: challenges,
          );
          if (nVal != null && solved.containsKey(nVal)) {
            queryParams['n'] = solved[nVal]!;
          }
          if (sig != null) {
            final decodedSig = solved[sig];
            if (decodedSig == null || decodedSig.isEmpty) {
              throw StateError('Không giải mã được chữ ký video YouTube.');
            }
            queryParams[sp] = decodedSig;
          }
          if (useWebWithPot) {
            queryParams['pot'] = poToken;
          }
          finalUri = finalUri.replace(queryParameters: queryParams);
        } else if (useWebWithPot) {
          queryParams['pot'] = poToken;
          finalUri = finalUri.replace(queryParameters: queryParams);
        }

        onProgress(0.15);
        checkCancelled();

        // Stage 4: Download MP4 via 512 KB ranged GETs (avoids YouTube single-stream
        // 30 KB/s throttling) or fall back to single GET if size unknown.
        final builder = BytesBuilder(copy: false);
        var got403OnStart = false;

        if (formatTotalBytes > 0) {
          const chunkSize = 512 * 1024;
          var received = 0;
          while (received < formatTotalBytes) {
            checkCancelled();
            final end = (received + chunkSize - 1 < formatTotalBytes)
                ? received + chunkSize - 1
                : formatTotalBytes - 1;
            final http.Response chunkResp;
            try {
              chunkResp = await _client
                  .get(
                    finalUri,
                    headers: {
                      'User-Agent': reqUa,
                      'Range': 'bytes=$received-$end',
                    },
                  )
                  .timeout(const Duration(seconds: 20));
            } on TimeoutException {
              throw StateError(
                'Hết thời gian tải âm thanh từ YouTube (mạng chậm hoặc bị ngắt).',
              );
            }

            if (chunkResp.statusCode == 403 && received == 0) {
              got403OnStart = true;
              break;
            }
            if (chunkResp.statusCode != 200 && chunkResp.statusCode != 206) {
              throw StateError(
                'Máy chủ YouTube từ chối tải xuống (HTTP ${chunkResp.statusCode}).',
              );
            }
            if (chunkResp.bodyBytes.isEmpty) {
              break;
            }
            builder.add(chunkResp.bodyBytes);
            received += chunkResp.bodyBytes.length;
            final frac = (received / formatTotalBytes).clamp(0.0, 1.0);
            onProgress(0.15 + frac * 0.77);
          }
        } else {
          final http.StreamedResponse mediaResp;
          try {
            final req = http.Request('GET', finalUri);
            req.headers['User-Agent'] = reqUa;
            mediaResp =
                await _client.send(req).timeout(const Duration(seconds: 20));
          } on TimeoutException {
            throw StateError('Hết thời gian bắt đầu tải âm thanh từ YouTube.');
          }

          if (mediaResp.statusCode == 403) {
            got403OnStart = true;
          } else {
            if (mediaResp.statusCode != 200 && mediaResp.statusCode != 206) {
              throw StateError(
                'Máy chủ YouTube từ chối tải xuống (HTTP ${mediaResp.statusCode}).',
              );
            }

            final totalBytes = mediaResp.contentLength ?? 0;
            var received = 0;

            try {
              await for (final chunk
                  in mediaResp.stream.timeout(const Duration(seconds: 25))) {
                checkCancelled();
                builder.add(chunk);
                received += chunk.length;
                if (totalBytes > 0) {
                  final frac = (received / totalBytes).clamp(0.0, 1.0);
                  onProgress(0.15 + frac * 0.77);
                }
              }
            } on TimeoutException {
              throw StateError(
                'Hết thời gian tải âm thanh từ YouTube (mạng chậm hoặc bị ngắt).',
              );
            }
          }
        }

        if (got403OnStart) {
          if (candIdx + 1 < candidates.length) {
            continue; // Fall back from adaptive itag=140 to progressive itag=18
          }
          if (attempt == 0) {
            retryFreshSession = true;
            break;
          }
          throw StateError('Máy chủ YouTube từ chối tải xuống (HTTP 403).');
        }

        onProgress(0.95);
        checkCancelled();

        final mp4Bytes = builder.takeBytes();
        final aacBytes = Mp4ToAdtsExtractor.extract(mp4Bytes);
        onProgress(1.0);
        return aacBytes;
      }

      if (retryFreshSession) {
        onProgress(0.05);
        continue;
      }
      throw StateError('Video này không có luồng MP4 chứa âm thanh AAC.');
    }

    throw StateError('Máy chủ YouTube từ chối tải xuống (HTTP 403).');
  }

  Future<String> _loadPlayerJs(String playerUrl) async {
    final cached = _playerJsCache[playerUrl];
    if (cached != null) return cached;

    final http.Response resp;
    try {
      resp = await _client
          .get(
            Uri.parse(playerUrl),
            headers: const {'User-Agent': _chromeUa},
          )
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw StateError('Hết thời gian tải trình giải mã YouTube (base.js).');
    }

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw StateError('Không tải được base.js YouTube (HTTP ${resp.statusCode}).');
    }
    final js = utf8.decode(resp.bodyBytes, allowMalformed: true);
    _playerJsCache[playerUrl] = js;
    return js;
  }

  static List<Map<String, dynamic>> _orderedAudioMp4Formats(
    Map<String, dynamic> streamingData,
  ) {
    final result = <Map<String, dynamic>>[];

    final adaptive = (streamingData['adaptiveFormats'] as List<dynamic>? ??
            const [])
        .whereType<Map<String, dynamic>>()
        .where((f) {
          final mime = (f['mimeType'] ?? '').toString().toLowerCase();
          return mime.contains('audio/mp4') &&
              (f['url'] != null || f['signatureCipher'] != null);
        })
        .toList();

    if (adaptive.isNotEmpty) {
      final aacLc = adaptive
          .where((f) =>
              f['itag'] == 140 ||
              (f['mimeType'] ?? '').toString().toLowerCase().contains('mp4a.40.2'))
          .toList();
      final pool = aacLc.isNotEmpty ? aacLc : adaptive;
      pool.sort((a, b) => ((a['bitrate'] as num?)?.toInt() ?? 0)
          .compareTo((b['bitrate'] as num?)?.toInt() ?? 0));
      result.add(pool.last);
    }

    final formats =
        (streamingData['formats'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .where((f) {
              final mime = (f['mimeType'] ?? '').toString().toLowerCase();
              return mime.contains('mp4a') &&
                  (f['url'] != null || f['signatureCipher'] != null);
            })
            .toList();

    if (formats.isNotEmpty) {
      final itag18 = formats.where((f) => f['itag'] == 18).toList();
      result.add(itag18.isNotEmpty ? itag18.first : formats.first);
    }

    return result;
  }

  static String _joinRuns(dynamic runs) {
    if (runs is! List) return '';
    final buf = StringBuffer();
    for (final r in runs) {
      if (r is Map && r['text'] != null) {
        buf.write(r['text'].toString());
      }
    }
    return buf.toString().trim();
  }

  static Duration? _parseDuration(String text) {
    if (text.isEmpty || text == 'LIVE' || text == 'SHORTS') return null;
    final parts = text.split(':');
    if (parts.isEmpty || parts.length > 3) return null;
    final nums = <int>[];
    for (final p in parts) {
      final v = int.tryParse(p.trim());
      if (v == null || v < 0) return null;
      nums.add(v);
    }
    if (nums.length == 1) return Duration(seconds: nums[0]);
    if (nums.length == 2) return Duration(minutes: nums[0], seconds: nums[1]);
    return Duration(hours: nums[0], minutes: nums[1], seconds: nums[2]);
  }

  static String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (duration.inHours > 0) {
      return '${duration.inHours}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }
}
