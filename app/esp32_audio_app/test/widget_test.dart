import 'dart:convert';
import 'dart:typed_data';

import 'package:esp32_audio_app/main.dart';
import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:esp32_audio_app/services/esp32_api_service.dart';
import 'package:esp32_audio_app/services/media_notification_service.dart';
import 'package:esp32_audio_app/state/speaker_controller.dart';
import 'package:esp32_audio_app/utils/filename_normalizer.dart';
import 'package:esp32_audio_app/utils/mp4_to_adts.dart';
import 'package:esp32_audio_app/utils/qr_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _box(String type, List<int> payload) {
  final out = BytesBuilder();
  final len = 8 + payload.length;
  final bd = ByteData(8)..setUint32(0, len);
  out.add(bd.buffer.asUint8List(0, 4));
  out.add(ascii.encode(type));
  out.add(payload);
  return out.takeBytes();
}

Uint8List _fullBox(String type, int version, int flags, List<int> payload) {
  final hdr = ByteData(4)..setUint32(0, (version << 24) | (flags & 0xFFFFFF));
  return _box(type, [...hdr.buffer.asUint8List(), ...payload]);
}

Uint8List _u16(int v) =>
    (ByteData(2)..setUint16(0, v)).buffer.asUint8List();

Uint8List _u32(int v) =>
    (ByteData(4)..setUint32(0, v)).buffer.asUint8List();

Uint8List _buildStsdMp4a() {
  // AudioSpecificConfig: AAC-LC (2), 44100 Hz (index 4), stereo (2)
  // b0 = (2 << 3) | (4 >> 1) = 0x12, b1 = ((4 & 1) << 7) | (2 << 3) = 0x10
  final esds = _fullBox('esds', 0, 0, [
    0x03, 0x19, 0x00, 0x01, 0x00, // ES_Descriptor
    0x04, 0x11, 0x40, 0x15, 0x00, 0x00, 0x00, 0x00, 0x01, 0xF4, 0x00, 0x00,
    0x01, 0xF4, 0x00, // DecoderConfig
    0x05, 0x02, 0x12, 0x10, // DecoderSpecificInfo
  ]);
  final mp4aBody = BytesBuilder()
    ..add(List<int>.filled(6, 0))
    ..add(_u16(1))
    ..add(List<int>.filled(8, 0))
    ..add(_u16(2)) // channelCount
    ..add(_u16(16)) // sampleSize
    ..add(_u32(0))
    ..add(_u32(44100 << 16))
    ..add(esds);
  final mp4a = _box('mp4a', mp4aBody.takeBytes());
  return _fullBox('stsd', 0, 0, [..._u32(1), ...mp4a]);
}

void main() {
  test('FilenameNormalizer handles mp3/aac/wav, naturalCompare, and duration',
      () {
    expect(
      FilenameNormalizer.normalizeForSd(
        'Em Của Ngày Hôm Qua (Acoustic Cover).mp3',
      ),
      'Em_Cua_Ngay_Hom_Qua_Acoustic_Cover.mp3',
    );
    expect(FilenameNormalizer.isSupportedAudioExtension('nhac.aac'), true);
    expect(FilenameNormalizer.isSupportedAudioExtension('nhac.wav'), true);
    expect(FilenameNormalizer.isSupportedAudioExtension('nhac.flac'), false);

    final list = ['10.mp3', '2.mp3', '1.aac']
      ..sort(FilenameNormalizer.naturalCompare);
    expect(list, ['1.aac', '2.mp3', '10.mp3']);

    expect(FilenameNormalizer.formatDurationSeconds(65), '1:05');
    expect(FilenameNormalizer.formatDurationSeconds(3661), '1:01:01');
  });

  test('QrConnectionParser handles speaker AP QR, home WiFi QR, and URL QR',
      () {
    final apQr = QrConnectionParser.parse('WIFI:T:WPA;S:LOA-A1B2;P:12345678;;');
    expect(apQr.type, QrPayloadType.wifi);
    expect(apQr.isSpeakerApWifi, true);
    expect(apQr.wifiSsid, 'LOA-A1B2');
    expect(apQr.wifiPassword, '12345678');

    final homeQr =
        QrConnectionParser.parse('WIFI:T:WPA;S:Lab_VXL;P:matkhau123;;');
    expect(homeQr.type, QrPayloadType.wifi);
    expect(homeQr.isSpeakerApWifi, false);
    expect(homeQr.wifiSsid, 'Lab_VXL');

    final urlQr = QrConnectionParser.parse('http://192.168.1.105');
    expect(urlQr.type, QrPayloadType.hostUrl);
    expect(urlQr.espHost, '192.168.1.105');

    final portQr = QrConnectionParser.parse('localhost:8090');
    expect(portQr.type, QrPayloadType.hostUrl);
    expect(portQr.espHost, 'localhost:8090');
  });

  test('Mp4ToAdtsExtractor extracts ADTS AAC from standard and fragmented MP4',
      () {
    final frame1 = [0x21, 0x10, 0x04, 0x60];
    final frame2 = [0x21, 0x20, 0x08, 0x70, 0x80];
    final stsd = _buildStsdMp4a();
    final tkhd = _fullBox('tkhd', 0, 1, [
      ..._u32(0),
      ..._u32(0),
      ..._u32(1), // trackId = 1
      ...List<int>.filled(8, 0),
    ]);

    // 1. Standard MP4
    final mdatPayload = [...frame1, ...frame2];
    final mdat = _box('mdat', mdatPayload);
    final stsz = _fullBox('stsz', 0, 0, [
      ..._u32(0),
      ..._u32(2),
      ..._u32(frame1.length),
      ..._u32(frame2.length),
    ]);
    final stsc = _fullBox('stsc', 0, 0, [
      ..._u32(1),
      ..._u32(1),
      ..._u32(2),
      ..._u32(1),
    ]);
    // Placeholder stco fixed after knowing moov size
    Uint8List buildStdMp4(int chunkOffset) {
      final stco = _fullBox('stco', 0, 0, [..._u32(1), ..._u32(chunkOffset)]);
      final stbl = _box('stbl', [...stsd, ...stsz, ...stsc, ...stco]);
      final minf = _box('minf', stbl);
      final mdia = _box('mdia', minf);
      final trak = _box('trak', [...tkhd, ...mdia]);
      final moov = _box('moov', trak);
      return Uint8List.fromList([...moov, ...mdat]);
    }

    final probe = buildStdMp4(0);
    final chunkOff = probe.length - mdat.length + 8;
    final stdAdts = Mp4ToAdtsExtractor.extract(buildStdMp4(chunkOff));
    // Expected: (7 + 4) + (7 + 5) = 23 bytes
    expect(stdAdts.length, 23);
    expect(stdAdts[0], 0xFF);
    expect(stdAdts[1], 0xF1);
    expect(stdAdts.sublist(7, 11), frame1);
    expect(stdAdts[11], 0xFF);
    expect(stdAdts[12], 0xF1);
    expect(stdAdts.sublist(18, 23), frame2);

    // 2. Fragmented DASH MP4 (`moov` with empty stsz + `moof` + `mdat`)
    final emptyStsz = _fullBox('stsz', 0, 0, [..._u32(0), ..._u32(0)]);
    final fragMoov = _box(
      'moov',
      _box('trak', [
        ...tkhd,
        ..._box('mdia', _box('minf', _box('stbl', [...stsd, ...emptyStsz]))),
      ]),
    );
    final tfhd = _fullBox('tfhd', 0, 0, _u32(1)); // trackId = 1
    Uint8List buildMoof(int dataOffset) {
      final trun = _fullBox('trun', 0, 0x000201, [
        ..._u32(2), // sampleCount
        ..._u32(dataOffset),
        ..._u32(frame1.length),
        ..._u32(frame2.length),
      ]);
      return _box('moof', _box('traf', [...tfhd, ...trun]));
    }

    final moofProbe = buildMoof(0);
    final moof = buildMoof(moofProbe.length + 8);
    final fragMp4 = Uint8List.fromList([...fragMoov, ...moof, ...mdat]);
    final fragAdts = Mp4ToAdtsExtractor.extract(fragMp4);
    expect(fragAdts, stdAdts);
  });

  test('Esp32ApiService matches firmware endpoints, X-Loa header, and payloads',
      () async {
    final recorded = <String, http.Request>{};
    final mockClient = MockClient((request) async {
      recorded['${request.method} ${request.url.path}'] = request;

      if (request.url.path == '/api/status') {
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'mode': 'radio',
            'state': 'playing',
            'name': 'VOV1 Thời sự',
            'title': 'Bản tin 22h',
            'error': '',
            'codec': 'aac',
            'kbps': 64,
            'rate': 44100,
            'elapsed': 15,
            'total': 0,
            'index': 1,
            'count': 9,
            'volume': 75,
            'bat_mv': 3920,
            'bat': 80,
            'bat_warn': 0,
            'bat_low': false,
            'sd': true,
            'pcf': true,
            'online': true,
            'ip': '192.168.1.105',
            'ssid': 'HomeWiFi',
            'heap': 102400,
            'heap_min': 81920,
          })),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/api/files') {
        return http.Response.bytes(
          utf8.encode(jsonEncode([
            {'n': '10.mp3', 's': 2048},
            {'n': '2.aac', 's': 1024},
          ])),
          200,
        );
      }
      if (request.url.path == '/api/stations' && request.method == 'GET') {
        return http.Response.bytes(
          utf8.encode(jsonEncode([
            {
              'name': 'VOV1 Thời sự',
              'url': 'http://audio-lss.vov.vn/live/vov1.m3u8'
            },
          ])),
          200,
        );
      }
      if (request.url.path == '/api/wifi' && request.method == 'GET') {
        return http.Response(jsonEncode(['HomeWiFi', 'Lab']), 200);
      }
      if (request.url.path == '/api/wifi_scan' && request.method == 'GET') {
        return http.Response.bytes(
          utf8.encode(jsonEncode([
            {'ssid': 'HomeWiFi', 'rssi': -45, 'open': false},
            {'ssid': 'CafeOpen', 'rssi': -72, 'open': true},
          ])),
          200,
        );
      }
      if (request.url.path == '/api/ota' && request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'supported': true,
            'pending': false,
            'rolled_back': false,
            'has_backup': true,
            'slot': 'ota_0',
            'version': 'v1.0.5',
            'built': 'Dec 16 2026',
            'backup_slot': 'ota_1',
            'backup_version': 'v1.0.4',
            'backup_built': 'Dec 10 2026',
            'max_size': 2031616,
            'confirm': 'idle',
            'confirm_left': 0,
          }),
          200,
        );
      }
      if (request.url.path == '/api/delete') {
        return http.Response.bytes(
          utf8.encode('Bài này đang phát, hãy chuyển bài khác rồi xoá'),
          409,
        );
      }
      return http.Response('ok', 200);
    });

    final api = Esp32ApiService(client: mockClient);

    final status = await api.fetchStatus('192.168.1.105');
    expect(status.mode, AudioSourceMode.radio);
    expect(status.state, PlaybackStatus.playing);
    expect(status.name, 'VOV1 Thời sự');
    expect(status.title, 'Bản tin 22h');
    expect(status.index, 1);
    expect(status.count, 9);
    expect(status.freeHeapKb, 100);
    expect(status.minFreeHeapKb, 80);

    await api.sendCommand('192.168.1.105', 'station', 0);
    final cmdReq = recorded['POST /api/cmd']!;
    expect(cmdReq.headers['X-Loa'], '1');
    expect(jsonDecode(cmdReq.body), {'cmd': 'station', 'value': 0});

    await api.sendCommand('192.168.1.105', 'mode', 'radio');
    final modeReq = recorded['POST /api/cmd']!;
    expect(modeReq.headers['X-Loa'], '1');
    expect(jsonDecode(modeReq.body), {'cmd': 'mode', 'value': 'radio'});

    final scanned = await api.scanWifis('192.168.1.105');
    expect(scanned.length, 2);
    expect(scanned.first.ssid, 'HomeWiFi');
    expect(scanned.last.isOpen, true);

    final files = await api.fetchTracks('192.168.1.105');
    expect(files.map((e) => e.fileName).toList(), ['2.aac', '10.mp3']);
    expect(files.first.format, 'AAC');

    await api.saveRadioStations('192.168.1.105', const [
      RadioStation(id: '1', name: 'VOV1', url: 'http://example.com/vov1.m3u8'),
    ]);
    final stReq = recorded['POST /api/stations']!;
    expect(stReq.headers['X-Loa'], '1');
    expect(jsonDecode(stReq.body), [
      {'name': 'VOV1', 'url': 'http://example.com/vov1.m3u8'},
    ]);

    await api.configureWifi(
      host: '192.168.1.105',
      ssid: 'MyNet',
      password: 'password123',
    );
    final wfReq = recorded['POST /api/wifi']!;
    expect(wfReq.headers['X-Loa'], '1');
    expect(jsonDecode(wfReq.body), {'ssid': 'MyNet', 'pass': 'password123'});

    await api.useSavedWifi('192.168.1.105', 'MyNet');
    expect(recorded['POST /api/wifi_use']!.headers['X-Loa'], '1');

    await api.deleteSavedWifi('192.168.1.105', 'MyNet');
    expect(recorded['POST /api/wifi_del']!.headers['X-Loa'], '1');

    final ota = await api.fetchOtaInfo('192.168.1.105');
    expect(ota.supported, true);
    expect(ota.slot, 'ota_0');
    expect(ota.hasBackup, true);

    await api.requestOta('192.168.1.105', 500000);
    expect(recorded['POST /api/ota/request']!.headers['X-Loa'], '1');
    await api.confirmOta('192.168.1.105');
    expect(recorded['POST /api/ota/confirm']!.headers['X-Loa'], '1');
    await api.rollbackOta('192.168.1.105');
    expect(recorded['POST /api/ota/rollback']!.headers['X-Loa'], '1');

    expect(
      () => api.deleteTrack('192.168.1.105', '2.aac'),
      throwsA(
        isA<Esp32ApiException>().having(
          (e) => e.message,
          'message',
          'Bài này đang phát, hãy chuyển bài khác rồi xoá',
        ),
      ),
    );
  });

  testWidgets('Esp32AudioApp renders all 5 tabs including YouTube',
      (tester) async {
    SharedPreferences.setMockInitialValues({'demo_mode': true});
    final controller = SpeakerController(
      mediaHandler: SpeakerMediaHandler(),
      autoPoll: false,
    );
    await controller.initialize();

    await tester.pumpWidget(
      Esp32AudioApp(
        mediaHandler: SpeakerMediaHandler(),
        controller: controller,
      ),
    );

    expect(find.text('Phát nhạc'), findsOneWidget);
    expect(find.text('Thẻ SD'), findsWidgets);
    expect(find.text('Radio'), findsWidgets);
    expect(find.text('YouTube'), findsWidgets);
    expect(find.text('Kết nối'), findsWidgets);

    controller.dispose();
  });
}
