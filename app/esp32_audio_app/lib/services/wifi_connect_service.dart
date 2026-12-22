import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class WifiConnectService {
  static const MethodChannel _channel = MethodChannel('esp32_audio_app/wifi');

  /// Tự động kết nối vào Wi-Fi AP phát ra từ loa (ví dụ LOA-XXXX).
  /// Trên Android 10+ dùng WifiNetworkSpecifier + bindProcessToNetwork để gọi 192.168.4.1 ngay cả khi AP không có Internet.
  static Future<bool> connectToAp({
    required String ssid,
    required String password,
  }) async {
    final cleanSsid = ssid.trim();
    if (cleanSsid.isEmpty || kIsWeb) return false;

    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        final ok = await _channel.invokeMethod<bool>('connectToAp', {
          'ssid': cleanSsid,
          'password': password,
        });
        return ok == true;
      } catch (_) {
        return false;
      }
    }

    if (Platform.isLinux) {
      try {
        final args = <String>['dev', 'wifi', 'connect', cleanSsid];
        if (password.isNotEmpty) {
          args.addAll(['password', password]);
        }
        final res = await Process.run('nmcli', args)
            .timeout(const Duration(seconds: 25));
        return res.exitCode == 0;
      } catch (_) {
        return false;
      }
    }

    return false;
  }

  /// Hủy ràng buộc mạng AP tạm thời để điện thoại tự quay lại Wi-Fi/4G bình thường.
  static Future<void> disconnectFromAp() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('disconnectFromAp');
    } catch (_) {}
  }
}
