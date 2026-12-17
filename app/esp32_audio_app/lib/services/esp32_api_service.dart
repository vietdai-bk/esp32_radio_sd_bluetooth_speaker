import 'dart:async';
import 'dart:convert';

import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:esp32_audio_app/services/raw_uploader_stub.dart'
    if (dart.library.io) 'package:esp32_audio_app/services/raw_uploader_io.dart';
import 'package:esp32_audio_app/utils/filename_normalizer.dart';
import 'package:http/http.dart' as http;

class Esp32ApiException implements Exception {
  const Esp32ApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => message;
}

class Esp32StatusPayload {
  const Esp32StatusPayload({
    required this.mode,
    required this.state,
    required this.name,
    required this.title,
    required this.error,
    required this.codec,
    required this.kbps,
    required this.rate,
    required this.elapsed,
    required this.total,
    required this.index,
    required this.count,
    required this.volume,
    required this.batMv,
    required this.bat,
    required this.batWarn,
    required this.batLow,
    required this.sd,
    required this.pcf,
    required this.online,
    required this.ip,
    required this.ssid,
    required this.freeHeapKb,
    required this.minFreeHeapKb,
  });

  final AudioSourceMode mode;
  final PlaybackStatus state;
  final String name;
  final String title;
  final String error;
  final String codec;
  final int kbps;
  final int rate;
  final int elapsed;
  final int total;
  final int index; // 1-based index from firmware
  final int count;
  final int volume;
  final int batMv;
  final int bat; // -1 if external power
  final int batWarn;
  final bool batLow;
  final bool sd;
  final bool pcf;
  final bool online;
  final String ip;
  final String ssid;
  final int freeHeapKb;
  final int minFreeHeapKb;

  factory Esp32StatusPayload.fromJson(Map<String, dynamic> json) {
    final heapBytes = (json['heap'] as num?)?.toInt() ?? 0;
    final heapMinBytes = (json['heap_min'] as num?)?.toInt() ?? 0;
    return Esp32StatusPayload(
      mode: AudioSourceModeX.fromApi(json['mode']?.toString()),
      state: PlaybackStatusX.fromApi(json['state']?.toString()),
      name: (json['name'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      error: (json['error'] ?? '').toString(),
      codec: (json['codec'] ?? '').toString(),
      kbps: (json['kbps'] as num?)?.toInt() ?? 0,
      rate: (json['rate'] as num?)?.toInt() ?? 0,
      elapsed: (json['elapsed'] as num?)?.toInt() ?? 0,
      total: (json['total'] as num?)?.toInt() ?? 0,
      index: (json['index'] as num?)?.toInt() ?? 0,
      count: (json['count'] as num?)?.toInt() ?? 0,
      volume: (json['volume'] as num?)?.toInt().clamp(0, 100) ?? 60,
      batMv: (json['bat_mv'] as num?)?.toInt() ?? 0,
      bat: (json['bat'] as num?)?.toInt() ?? -1,
      batWarn: (json['bat_warn'] as num?)?.toInt() ?? 0,
      batLow: json['bat_low'] == true,
      sd: json['sd'] == true,
      pcf: json['pcf'] != false,
      online: json['online'] == true,
      ip: (json['ip'] ?? '192.168.4.1').toString(),
      ssid: (json['ssid'] ?? '').toString(),
      freeHeapKb: (heapBytes / 1024).round(),
      minFreeHeapKb: (heapMinBytes / 1024).round(),
    );
  }
}

class Esp32ApiService {
  Esp32ApiService({http.Client? client})
      : _useDefaultClient = client == null,
        _client = client ?? http.Client();

  final bool _useDefaultClient;
  final http.Client _client;
  static const Duration _timeout = Duration(seconds: 4);
  static const Map<String, String> _postJsonHeaders = {
    'X-Loa': '1',
    'Content-Type': 'application/json',
  };
  static const Map<String, String> _loaHeader = {'X-Loa': '1'};

  Uri _uri(String host, String path, [Map<String, String>? query]) {
    var raw = host.trim();
    while (raw.endsWith('/')) {
      raw = raw.substring(0, raw.length - 1);
    }
    if (raw.isEmpty) {
      throw const Esp32ApiException(0, 'Chưa nhập địa chỉ IP loa');
    }
    if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
      raw = 'http://$raw';
    }
    final parsed = Uri.parse(raw);
    if (parsed.host.isEmpty) {
      throw const Esp32ApiException(0, 'Địa chỉ IP loa không hợp lệ');
    }
    return Uri(
      scheme: parsed.scheme.isNotEmpty ? parsed.scheme : 'http',
      host: parsed.host,
      port: parsed.hasPort ? parsed.port : null,
      path: path,
      queryParameters: query,
    );
  }

  Future<Esp32StatusPayload> fetchStatus(String host) async {
    final response =
        await _client.get(_uri(host, '/api/status')).timeout(_timeout);
    _ensureSuccess(response, 'GET /api/status');
    final json = jsonDecode(utf8.decode(response.bodyBytes))
        as Map<String, dynamic>;
    return Esp32StatusPayload.fromJson(json);
  }

  Future<int> sendCommand(
    String host,
    String cmd, [
    dynamic value,
  ]) async {
    final sw = Stopwatch()..start();
    final body = <String, dynamic>{'cmd': cmd};
    if (value != null) {
      body['value'] = value;
    }
    final response = await _client
        .post(
          _uri(host, '/api/cmd'),
          headers: _postJsonHeaders,
          body: jsonEncode(body),
        )
        .timeout(_timeout);
    sw.stop();
    _ensureSuccess(response, 'POST /api/cmd');
    return sw.elapsedMilliseconds;
  }

  Future<List<TrackItem>> fetchTracks(String host) async {
    final response =
        await _client.get(_uri(host, '/api/files')).timeout(_timeout);
    _ensureSuccess(response, 'GET /api/files');
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    final list = decoded is List ? decoded : const <dynamic>[];
    final tracks = list
        .whereType<Map<String, dynamic>>()
        .map(TrackItem.fromJson)
        .toList();
    tracks.sort(
      (a, b) => FilenameNormalizer.naturalCompare(a.fileName, b.fileName),
    );
    return tracks;
  }

  Future<void> deleteTrack(String host, String fileName) async {
    final response = await _client
        .post(
          _uri(host, '/api/delete'),
          headers: _postJsonHeaders,
          body: jsonEncode({'name': fileName}),
        )
        .timeout(_timeout);
    _ensureSuccess(response, 'POST /api/delete');
  }

  /// Streams raw audio file bytes to `POST /api/upload?name=<fileName>`
  /// with mandatory `X-Loa: 1` header and explicit `contentLength`.
  Future<void> uploadFileStream({
    required String host,
    required String fileName,
    required Stream<List<int>> byteStream,
    required int totalBytes,
    required void Function(double progress, double speedKbps) onProgress,
    bool Function()? isCancelled,
  }) async {
    if (totalBytes <= 0) {
      throw const Esp32ApiException(400, 'File rỗng hoặc không đọc được kích thước');
    }

    final targetUri = _uri(host, '/api/upload', {'name': fileName});
    const uploadHeaders = {
      'X-Loa': '1',
      'Content-Type': 'application/octet-stream',
    };
    final responseTimeout = Duration(
      seconds: (120 + (totalBytes ~/ (32 * 1024))).clamp(120, 360),
    );

    try {
      if (_useDefaultClient) {
        final ioResult = await uploadRawBytesPlatform(
          uri: targetUri,
          headers: uploadHeaders,
          byteStream: byteStream,
          totalBytes: totalBytes,
          responseTimeout: responseTimeout,
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
        if (ioResult != null) {
          if (ioResult.statusCode < 200 || ioResult.statusCode >= 300) {
            throw Esp32ApiException(
              ioResult.statusCode,
              ioResult.body.isNotEmpty
                  ? ioResult.body
                  : 'Tải lên lỗi HTTP ${ioResult.statusCode}',
            );
          }
          return;
        }
      }

      final request = http.StreamedRequest('POST', targetUri);
      request.contentLength = totalBytes;
      request.headers.addAll(uploadHeaders);

      final startTime = DateTime.now();
      var sentBytes = 0;
      var bytesSinceYield = 0;

      final responseFuture = _client.send(request);

      try {
        await for (final chunk in byteStream) {
          if (isCancelled != null && isCancelled()) {
            throw StateError('Đã hủy tải tệp lên loa.');
          }

          // Match firmware 8 KB SD write block (web.c:254)
          const packetSize = 8192;
          for (var offset = 0; offset < chunk.length; offset += packetSize) {
            if (isCancelled != null && isCancelled()) {
              throw StateError('Đã hủy tải tệp lên loa.');
            }
            final end = (offset + packetSize < chunk.length)
                ? offset + packetSize
                : chunk.length;
            request.sink.add(chunk.sublist(offset, end));
            final delta = end - offset;
            sentBytes += delta;
            bytesSinceYield += delta;

            final elapsedMs = DateTime.now()
                .difference(startTime)
                .inMilliseconds
                .clamp(1, 3600000);
            final speedKbps = (sentBytes / 1024.0) / (elapsedMs / 1000.0);
            final progress = (sentBytes / totalBytes).clamp(0.0, 1.0);
            onProgress(progress, speedKbps);

            if (bytesSinceYield >= 65536) {
              bytesSinceYield = 0;
              await Future<void>.delayed(Duration.zero);
            }
          }
        }
      } finally {
        await request.sink.close();
      }

      final streamedResp = await responseFuture.timeout(responseTimeout);
      final bodyBytes = await streamedResp.stream.toBytes();
      if (streamedResp.statusCode < 200 || streamedResp.statusCode >= 300) {
        final msg = utf8.decode(bodyBytes, allowMalformed: true).trim();
        throw Esp32ApiException(
          streamedResp.statusCode,
          msg.isNotEmpty ? msg : 'Tải lên lỗi HTTP ${streamedResp.statusCode}',
        );
      }
    } on TimeoutException {
      throw const Esp32ApiException(
        408,
        'Hết thời gian gửi file lên thẻ SD loa (kiểm tra Wi-Fi kết nối tới loa).',
      );
    }
  }

  Future<List<RadioStation>> fetchRadioStations(String host) async {
    final response =
        await _client.get(_uri(host, '/api/stations')).timeout(_timeout);
    _ensureSuccess(response, 'GET /api/stations');
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    final list = decoded is List ? decoded : const <dynamic>[];
    return list
        .whereType<Map<String, dynamic>>()
        .map(RadioStation.fromJson)
        .toList();
  }

  Future<void> saveRadioStations(
    String host,
    List<RadioStation> stations,
  ) async {
    final payload = stations.map((s) => s.toFirmwareJson()).toList();
    final response = await _client
        .post(
          _uri(host, '/api/stations'),
          headers: _postJsonHeaders,
          body: jsonEncode(payload),
        )
        .timeout(_timeout);
    _ensureSuccess(response, 'POST /api/stations');
  }

  Future<List<String>> fetchSavedWifis(String host) async {
    final response =
        await _client.get(_uri(host, '/api/wifi')).timeout(_timeout);
    _ensureSuccess(response, 'GET /api/wifi');
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! List) return const [];
    return decoded.map((e) => e.toString()).toList();
  }

  Future<List<WifiScanResult>> scanWifis(String host) async {
    final response = await _client
        .get(_uri(host, '/api/wifi_scan'))
        .timeout(const Duration(seconds: 10));
    _ensureSuccess(response, 'GET /api/wifi_scan');
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(WifiScanResult.fromJson)
        .where((w) => w.ssid.isNotEmpty)
        .toList();
  }

  Future<void> configureWifi({
    required String host,
    required String ssid,
    required String password,
  }) async {
    final response = await _client
        .post(
          _uri(host, '/api/wifi'),
          headers: _postJsonHeaders,
          body: jsonEncode({'ssid': ssid, 'pass': password}),
        )
        .timeout(_timeout);
    _ensureSuccess(response, 'POST /api/wifi');
  }

  Future<void> useSavedWifi(String host, String ssid) async {
    final response = await _client
        .post(
          _uri(host, '/api/wifi_use'),
          headers: _postJsonHeaders,
          body: jsonEncode({'ssid': ssid}),
        )
        .timeout(_timeout);
    _ensureSuccess(response, 'POST /api/wifi_use');
  }

  Future<void> deleteSavedWifi(String host, String ssid) async {
    final response = await _client
        .post(
          _uri(host, '/api/wifi_del'),
          headers: _postJsonHeaders,
          body: jsonEncode({'ssid': ssid}),
        )
        .timeout(_timeout);
    _ensureSuccess(response, 'POST /api/wifi_del');
  }

  Future<OtaInfo> fetchOtaInfo(String host) async {
    final response =
        await _client.get(_uri(host, '/api/ota')).timeout(_timeout);
    _ensureSuccess(response, 'GET /api/ota');
    final json = jsonDecode(utf8.decode(response.bodyBytes))
        as Map<String, dynamic>;
    return OtaInfo.fromJson(json);
  }

  Future<void> requestOta(String host, int sizeBytes) async {
    final response = await _client
        .post(
          _uri(host, '/api/ota/request'),
          headers: _postJsonHeaders,
          body: jsonEncode({'size': sizeBytes}),
        )
        .timeout(_timeout);
    _ensureSuccess(response, 'POST /api/ota/request');
  }

  Future<void> uploadOtaFirmware({
    required String host,
    required Stream<List<int>> byteStream,
    required int totalBytes,
    required void Function(double progress) onProgress,
    bool Function()? isCancelled,
  }) async {
    if (totalBytes <= 0) {
      throw const Esp32ApiException(400, 'File firmware rỗng');
    }
    final request = http.StreamedRequest('POST', _uri(host, '/api/ota'));
    request.contentLength = totalBytes;
    request.headers.addAll(_loaHeader);
    request.headers['Content-Type'] = 'application/octet-stream';

    var sentBytes = 0;
    final responseFuture = _client.send(request);

    try {
      await for (final chunk in byteStream) {
        if (isCancelled != null && isCancelled()) {
          throw StateError('Đã hủy nạp OTA.');
        }
        const packetSize = 4096;
        for (var offset = 0; offset < chunk.length; offset += packetSize) {
          if (isCancelled != null && isCancelled()) {
            throw StateError('Đã hủy nạp OTA.');
          }
          final end = (offset + packetSize < chunk.length)
              ? offset + packetSize
              : chunk.length;
          request.sink.add(chunk.sublist(offset, end));
          sentBytes += (end - offset);
          onProgress((sentBytes / totalBytes).clamp(0.0, 1.0));
        }
      }
    } finally {
      await request.sink.close();
    }

    final streamedResp =
        await responseFuture.timeout(const Duration(seconds: 120));
    final bodyBytes = await streamedResp.stream.toBytes();
    if (streamedResp.statusCode < 200 || streamedResp.statusCode >= 300) {
      final msg = utf8.decode(bodyBytes, allowMalformed: true).trim();
      throw Esp32ApiException(
        streamedResp.statusCode,
        msg.isNotEmpty ? msg : 'OTA lỗi HTTP ${streamedResp.statusCode}',
      );
    }
  }

  Future<void> confirmOta(String host) async {
    final response = await _client
        .post(
          _uri(host, '/api/ota/confirm'),
          headers: _postJsonHeaders,
          body: '{}',
        )
        .timeout(_timeout);
    _ensureSuccess(response, 'POST /api/ota/confirm');
  }

  Future<void> rollbackOta(String host, {String? file}) async {
    final response = await _client
        .post(
          _uri(host, '/api/ota/rollback'),
          headers: _postJsonHeaders,
          body: file != null && file.isNotEmpty
              ? jsonEncode({'file': file})
              : '{}',
        )
        .timeout(
          file != null && file.isNotEmpty
              ? const Duration(seconds: 30)
              : _timeout,
        );
    _ensureSuccess(response, 'POST /api/ota/rollback');
  }

  Future<String> fetchLog(String host) async {
    final response =
        await _client.get(_uri(host, '/api/log')).timeout(_timeout);
    _ensureSuccess(response, 'GET /api/log');
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  void _ensureSuccess(http.Response response, String label) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = utf8.decode(response.bodyBytes, allowMalformed: true).trim();
      throw Esp32ApiException(
        response.statusCode,
        body.isNotEmpty ? body : '$label trả về mã ${response.statusCode}',
      );
    }
  }
}
