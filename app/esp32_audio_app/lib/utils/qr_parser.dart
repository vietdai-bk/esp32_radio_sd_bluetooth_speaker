import 'dart:convert';

import 'package:esp32_audio_app/models/speaker_models.dart';

class QrConnectionParser {
  const QrConnectionParser._();

  /// Parses standard WiFi QR (`WIFI:T:WPA;S:...;P:...;;`),
  /// Bluetooth QR (`BT:NAME=...;MAC=...;PIN=...`),
  /// Combined ESP32 Speaker QR (`ESP32AUDIO:...` or JSON).
  static QrConnectionPayload parse(String rawInput) {
    final raw = rawInput.trim();
    if (raw.isEmpty) {
      return QrConnectionPayload(type: QrPayloadType.unknown, raw: raw);
    }

    // 0. Direct HTTP URL or bare IPv4 host (e.g. "http://192.168.1.105" or "192.168.4.1:8090")
    final hostMatch = RegExp(
      r'^(?:https?://)?(\d{1,3}(?:\.\d{1,3}){3}(?::\d{1,5})?|localhost(?::\d{1,5})?)/?$',
      caseSensitive: false,
    ).firstMatch(raw);
    if (hostMatch != null) {
      return QrConnectionPayload(
        type: QrPayloadType.hostUrl,
        raw: raw,
        espHost: hostMatch.group(1),
      );
    }

    // 1. JSON format (supports WiFi + BT + ESP host in one payload)
    if (raw.startsWith('{') && raw.endsWith('}')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final ssid = _readStr(decoded, ['wifi_ssid', 'ssid', 'S']);
          final pass = _readStr(decoded, ['wifi_pass', 'password', 'P']);
          final sec = _readStr(decoded, ['security', 'T']) ?? 'WPA';
          final host = _readStr(decoded, ['host', 'esp_ip', 'ip']);
          final btName = _readStr(decoded, ['bt_name', 'bluetooth_name']);
          final btMac = _readStr(decoded, ['bt_mac', 'mac']);
          final btPin = _readStr(decoded, ['bt_pin', 'pin']);

          final hasWifi = (ssid ?? '').isNotEmpty;
          final hasBt = (btName ?? '').isNotEmpty || (btMac ?? '').isNotEmpty;

          final type = (hasWifi && hasBt)
              ? QrPayloadType.combined
              : hasWifi
                  ? QrPayloadType.wifi
                  : hasBt
                      ? QrPayloadType.bluetooth
                      : (host ?? '').isNotEmpty
                          ? QrPayloadType.hostUrl
                          : QrPayloadType.unknown;

          return QrConnectionPayload(
            type: type,
            raw: raw,
            wifiSsid: ssid,
            wifiPassword: pass,
            wifiSecurity: sec,
            espHost: host,
            btName: btName,
            btMac: btMac,
            btPin: btPin,
          );
        }
      } catch (_) {
        // Fall through to structured string parsers
      }
    }

    // 2. Standard WiFi QR: WIFI:T:WPA;S:MyNetwork;P:MyPassword;;
    if (raw.toUpperCase().startsWith('WIFI:')) {
      final body = raw.substring(5);
      final map = _parseKeyValueTokens(body, separator: ';', kvDelimiter: ':');
      final ssid = _unescapeWifiField(map['S']);
      final pass = _unescapeWifiField(map['P']);
      final sec = _unescapeWifiField(map['T']) ?? 'WPA';
      final host = _unescapeWifiField(map['H']);
      final btName = _unescapeWifiField(map['BT']);
      final btMac = _unescapeWifiField(map['MAC']);

      final hasBt = (btName ?? '').isNotEmpty || (btMac ?? '').isNotEmpty;
      return QrConnectionPayload(
        type: hasBt ? QrPayloadType.combined : QrPayloadType.wifi,
        raw: raw,
        wifiSsid: ssid,
        wifiPassword: pass,
        wifiSecurity: sec,
        espHost: host,
        btName: btName,
        btMac: btMac,
      );
    }

    // 3. Combined ESP32AUDIO QR: ESP32AUDIO:SSID=...;PASS=...;HOST=...;BT_NAME=...;BT_MAC=...
    if (raw.toUpperCase().startsWith('ESP32AUDIO:')) {
      final body = raw.substring('ESP32AUDIO:'.length);
      final map = _parseKeyValueTokens(body, separator: ';', kvDelimiter: '=');
      final ssid = map['SSID'] ?? map['S'];
      final pass = map['PASS'] ?? map['P'];
      final sec = map['SEC'] ?? map['T'] ?? 'WPA';
      final host = map['HOST'] ?? map['IP'];
      final btName = map['BT_NAME'] ?? map['BT'];
      final btMac = map['BT_MAC'] ?? map['MAC'];
      final btPin = map['BT_PIN'] ?? map['PIN'];

      final hasWifi = (ssid ?? '').isNotEmpty;
      final hasBt = (btName ?? '').isNotEmpty || (btMac ?? '').isNotEmpty;

      return QrConnectionPayload(
        type: (hasWifi && hasBt)
            ? QrPayloadType.combined
            : hasWifi
                ? QrPayloadType.wifi
                : hasBt
                    ? QrPayloadType.bluetooth
                    : QrPayloadType.unknown,
        raw: raw,
        wifiSsid: ssid,
        wifiPassword: pass,
        wifiSecurity: sec,
        espHost: host,
        btName: btName,
        btMac: btMac,
        btPin: btPin,
      );
    }

    // 4. Bluetooth QR: BT:NAME=...;MAC=...;PIN=... or bluetooth://NAME?mac=...
    if (raw.toUpperCase().startsWith('BT:')) {
      final body = raw.substring(3);
      final map = _parseKeyValueTokens(body, separator: ';', kvDelimiter: '=');
      return QrConnectionPayload(
        type: QrPayloadType.bluetooth,
        raw: raw,
        btName: map['NAME'] ?? map['N'] ?? 'ESP32-C3-BT-Audio',
        btMac: map['MAC'] ?? map['M'],
        btPin: map['PIN'] ?? '0000',
      );
    }

    if (raw.toLowerCase().startsWith('bluetooth://')) {
      final uri = Uri.tryParse(raw);
      return QrConnectionPayload(
        type: QrPayloadType.bluetooth,
        raw: raw,
        btName: uri?.host.isNotEmpty == true ? uri!.host : 'ESP32-C3-BT-Audio',
        btMac: uri?.queryParameters['mac'],
        btPin: uri?.queryParameters['pin'] ?? '0000',
      );
    }

    return QrConnectionPayload(type: QrPayloadType.unknown, raw: raw);
  }

  static String buildCombinedQr({
    required String wifiSsid,
    required String wifiPassword,
    required String espHost,
    required String btName,
    String btMac = 'AA:BB:CC:11:22:33',
  }) {
    return 'ESP32AUDIO:SSID=$wifiSsid;PASS=$wifiPassword;HOST=$espHost;BT_NAME=$btName;BT_MAC=$btMac';
  }

  static String buildStandardWifiQr({
    required String ssid,
    required String password,
    String security = 'WPA',
  }) {
    return 'WIFI:T:$security;S:$ssid;P:$password;;';
  }

  static String? _readStr(Map<String, dynamic> map, List<String> keys) {
    for (final k in keys) {
      final val = map[k];
      if (val != null && val.toString().trim().isNotEmpty) {
        return val.toString().trim();
      }
    }
    return null;
  }

  static Map<String, String> _parseKeyValueTokens(
    String body, {
    required String separator,
    required String kvDelimiter,
  }) {
    final result = <String, String>{};
    final parts = body.split(separator);
    for (final part in parts) {
      if (part.trim().isEmpty) continue;
      final idx = part.indexOf(kvDelimiter);
      if (idx <= 0) continue;
      final key = part.substring(0, idx).trim().toUpperCase();
      final value = part.substring(idx + kvDelimiter.length).trim();
      result[key] = value;
    }
    return result;
  }

  static String? _unescapeWifiField(String? value) {
    if (value == null) return null;
    return value
        .replaceAll(r'\;', ';')
        .replaceAll(r'\:', ':')
        .replaceAll(r'\\', r'\');
  }
}
