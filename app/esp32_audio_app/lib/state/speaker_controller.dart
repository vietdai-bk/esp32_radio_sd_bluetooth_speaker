import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:esp32_audio_app/services/ejs_solver.dart';
import 'package:esp32_audio_app/services/esp32_api_service.dart';
import 'package:esp32_audio_app/services/media_notification_service.dart';
import 'package:esp32_audio_app/services/wifi_connect_service.dart';
import 'package:esp32_audio_app/services/youtube_service.dart';
import 'package:esp32_audio_app/utils/filename_normalizer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class SpeakerController extends ChangeNotifier {
  SpeakerController({
    required SpeakerMediaHandler mediaHandler,
    Esp32ApiService? apiService,
    YoutubeService? youtubeService,
    this.autoPoll = true,
  })  : _mediaHandler = mediaHandler,
        _api = apiService ?? Esp32ApiService(),
        _youtube = youtubeService ?? YoutubeService(solver: MethodChannelEjsSolver()) {
    _wireMediaHandlerCallbacks();
    _wireVolumeKeyChannel();
    _syncMediaPopup();
  }

  final SpeakerMediaHandler _mediaHandler;
  final Esp32ApiService _api;
  final YoutubeService _youtube;
  final bool autoPoll;

  SpeakerState _state = SpeakerState.initial();
  SpeakerState get state => _state;

  final List<TrackItem> _tracks = [];
  List<TrackItem> get tracks => List.unmodifiable(_tracks);

  final List<RadioStation> _stations = [];
  List<RadioStation> get stations => List.unmodifiable(_stations);

  UploadTaskState _uploadTask = const UploadTaskState();
  UploadTaskState get uploadTask => _uploadTask;

  OtaTaskState _otaTask = const OtaTaskState();
  OtaTaskState get otaTask => _otaTask;

  List<WifiScanResult> _scannedWifis = [];
  List<WifiScanResult> get scannedWifis => List.unmodifiable(_scannedWifis);

  bool _isScanningWifi = false;
  bool get isScanningWifi => _isScanningWifi;

  List<YoutubeTrackResult> _youtubeResults = [];
  List<YoutubeTrackResult> get youtubeResults =>
      List.unmodifiable(_youtubeResults);

  bool _isSearchingYoutube = false;
  bool get isSearchingYoutube => _isSearchingYoutube;

  String? _youtubeError;
  String? get youtubeError => _youtubeError;

  String? _lastUploadedFileName;
  String? get lastUploadedFileName => _lastUploadedFileName;

  bool _cancelUploadFlag = false;
  bool _cancelOtaFlag = false;
  bool _isBusy = false;

  GithubFirmwareUpdate? _githubUpdate;
  GithubFirmwareUpdate? get githubUpdate => _githubUpdate;

  static const String defaultYoutubeServerUrl = 'http://103.211.206.246:8000';

  String _youtubeServerUrl = defaultYoutubeServerUrl;
  String get youtubeServerUrl => _youtubeServerUrl;

  bool _checkingGithubUpdate = false;
  bool get checkingGithubUpdate => _checkingGithubUpdate;
  bool _hasAutoCheckedGithub = false;
  bool _isPollInFlight = false;
  bool _wasReachable = false;
  bool? _lastSdOk;
  String? _lastWifiKey;
  DateTime _lastVolumeDragAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastSeekAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _volumeBeforeMute = 60;

  Timer? _pollingTimer;
  Timer? _volumeDebounceTimer;
  Timer? _delayedRefreshTimer;
  Timer? _otaRebootTimer;

  static const int maxStations = 24;
  static const String _prefEspIp = 'esp_ip';
  static const String _prefDemoMode = 'demo_mode';
  static const String _prefPopupEnabled = 'lockscreen_popup';
  static const String _prefYoutubeServerUrl = 'yt_server_url';
  static const String _prefWifiIpMap = 'wifi_ip_map';

  final Map<String, String> _wifiIpMap = {};
  Map<String, String> get wifiIpMap => Map.unmodifiable(_wifiIpMap);

  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedIp = prefs.getString(_prefEspIp);
      final savedDemo = prefs.getBool(_prefDemoMode);
      final savedPopup = prefs.getBool(_prefPopupEnabled);
      final savedYtServer =
          (prefs.getString(_prefYoutubeServerUrl) ?? '').trim();
      _youtubeServerUrl =
          savedYtServer.isNotEmpty ? savedYtServer : defaultYoutubeServerUrl;

      final rawWifiIps = prefs.getString(_prefWifiIpMap);
      if (rawWifiIps != null && rawWifiIps.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawWifiIps);
          if (decoded is Map) {
            _wifiIpMap.clear();
            decoded.forEach((k, v) {
              final ssid = k.toString().trim();
              final ip = v.toString().trim();
              if (ssid.isNotEmpty && ip.isNotEmpty && ip != '192.168.4.1') {
                _wifiIpMap[ssid] = ip;
              }
            });
          }
        } catch (_) {}
      }

      _state = _state.copyWith(
        espIp: (savedIp != null && savedIp.trim().isNotEmpty)
            ? savedIp.trim()
            : _state.espIp,
        isDemoMode: savedDemo ?? false,
        lockScreenPopupEnabled: savedPopup ?? _state.lockScreenPopupEnabled,
      );
    } catch (e) {
      debugPrint('SharedPreferences init warning: $e');
    }

    if (_state.isDemoMode) {
      _seedDemoData();
    } else {
      if (autoPoll) {
        _startPolling();
      }
      await connectAndSync();
    }

    _syncMediaPopup();
    notifyListeners();
  }

  static const MethodChannel _volumeKeysChannel =
      MethodChannel('esp32_audio_app/volume_keys');
  bool? _lastVolumeIntercept;

  void _wireVolumeKeyChannel() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _volumeKeysChannel.setMethodCallHandler((call) async {
      if (call.method == 'volumeKey') {
        final delta = (call.arguments as num?)?.toInt() ?? 0;
        if (delta != 0 && (_state.deviceReachable || _state.isDemoMode)) {
          stepVolume(delta);
        }
      }
    });
  }

  void _syncVolumeKeyIntercept() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final shouldIntercept = _state.deviceReachable || _state.isDemoMode;
    if (_lastVolumeIntercept == shouldIntercept) return;
    _lastVolumeIntercept = shouldIntercept;
    _volumeKeysChannel
        .invokeMethod<void>('setIntercept', {'enabled': shouldIntercept})
        .catchError((_) {});
  }

  @override
  void notifyListeners() {
    _syncVolumeKeyIntercept();
    super.notifyListeners();
  }

  void _wireMediaHandlerCallbacks() {
    _mediaHandler.onPlayRequested = () {
      if (!_state.status.isActive) {
        togglePlayPause();
      }
    };
    _mediaHandler.onPauseRequested = () {
      if (_state.status.isActive) {
        togglePlayPause();
      }
    };
    _mediaHandler.onNextRequested = nextItem;
    _mediaHandler.onPreviousRequested = previousItem;
    _mediaHandler.onStopRequested = stopPlayback;
  }

  void _seedDemoData() {
    _tracks
      ..clear()
      ..addAll(const [
        TrackItem(
          id: 'Lofi_Dem_Mua.mp3',
          title: 'Lofi Dem Mua',
          fileName: 'Lofi_Dem_Mua.mp3',
          sizeBytes: 3840120,
          format: 'MP3',
          durationLabel: '3:45',
        ),
        TrackItem(
          id: 'Acoustic_Ca_Phe_Sang.mp3',
          title: 'Acoustic Ca Phe Sang',
          fileName: 'Acoustic_Ca_Phe_Sang.mp3',
          sizeBytes: 4412900,
          format: 'MP3',
          durationLabel: '4:12',
        ),
        TrackItem(
          id: 'Test_Stereo_44kHz_PCM.wav',
          title: 'Test Stereo 44kHz PCM',
          fileName: 'Test_Stereo_44kHz_PCM.wav',
          sizeBytes: 8920440,
          format: 'WAV',
          durationLabel: '0:50',
        ),
      ]);

    _stations
      ..clear()
      ..addAll(const [
        RadioStation(
          id: 'VOV1',
          name: 'VOV1 Thời sự',
          url: 'http://audio-lss.vov.vn/live/vov1.m3u8',
        ),
        RadioStation(
          id: 'VOV3',
          name: 'VOV3 Âm nhạc',
          url: 'http://audio-lss.vov.vn/live/vov3.m3u8',
        ),
        RadioStation(
          id: 'RadioParadise',
          name: 'Radio Paradise',
          url: 'http://stream.radioparadise.com/mp3-128',
        ),
        RadioStation(
          id: 'ClassicFM',
          name: 'Classic FM',
          url: 'http://media-ice.musicradio.com/ClassicFMMP3',
        ),
      ]);

    _state = _state.copyWith(
      source: AudioSourceMode.sd,
      status: PlaybackStatus.playing,
      currentTrackId: _tracks.first.fileName,
      currentStationId: _stations.first.name,
      currentName: _tracks.first.fileName,
      codec: 'MP3',
      kbps: 128,
      elapsedSec: 45,
      totalSec: 225,
      trackIndex: 1,
      trackCount: _tracks.length,
      volume: 65,
      batteryPct: 84,
      batteryMv: 3960,
      sdOk: true,
      pcfOk: true,
      wifiConnected: true,
      deviceReachable: true,
      wifiSsid: 'Demo_WiFi',
      deviceIp: _state.espIp,
      freeHeapKb: 142,
      minFreeHeapKb: 118,
      savedWifis: const ['Demo_WiFi', 'Lab_VXL'],
      clearSyncError: true,
    );
  }

  TrackItem? get currentTrack {
    if (_tracks.isEmpty) return null;
    if (_state.currentName.isNotEmpty) {
      final lower = _state.currentName.toLowerCase();
      for (final t in _tracks) {
        if (t.fileName.toLowerCase() == lower) return t;
      }
    }
    return null;
  }

  RadioStation? get currentStation {
    if (_stations.isEmpty) return null;
    final idx = _state.trackIndex - 1;
    if (_state.source == AudioSourceMode.radio &&
        idx >= 0 &&
        idx < _stations.length) {
      return _stations[idx];
    }
    return null;
  }

  String get currentDisplayTitle {
    switch (_state.source) {
      case AudioSourceMode.bluetooth:
        return 'Điều khiển trên điện thoại';
      case AudioSourceMode.sd:
        if (_state.currentName.isEmpty) return 'Chưa có bài nhạc';
        return _state.currentName.replaceAll(
          RegExp(r'\.(mp3|aac|wav)$', caseSensitive: false),
          '',
        );
      case AudioSourceMode.radio:
        return _state.currentName.isEmpty
            ? 'Chưa có kênh radio'
            : _state.currentName;
    }
  }

  String get currentDisplaySubtitle {
    switch (_state.source) {
      case AudioSourceMode.bluetooth:
        return 'Ghép đôi điện thoại với module MH-M28';
      case AudioSourceMode.radio:
        if (_state.status == PlaybackStatus.connecting ||
            _state.status == PlaybackStatus.buffering) {
          return _state.status.displayLabel;
        }
        if (_state.streamTitle.isNotEmpty) return _state.streamTitle;
        final parts = <String>[];
        if (_state.codec.isNotEmpty) parts.add(_state.codec.toUpperCase());
        if (_state.kbps > 0) parts.add('${_state.kbps} kbps');
        if (_state.trackCount > 0 && _state.trackIndex > 0) {
          parts.add('Kênh ${_state.trackIndex}/${_state.trackCount}');
        }
        return parts.isEmpty ? 'Internet Radio' : parts.join(' · ');
      case AudioSourceMode.sd:
        final parts = <String>[];
        if (_state.codec.isNotEmpty) parts.add(_state.codec.toUpperCase());
        if (_state.kbps > 0) parts.add('${_state.kbps} kbps');
        if (_state.trackCount > 0 && _state.trackIndex > 0) {
          parts.add('Bài ${_state.trackIndex}/${_state.trackCount}');
        }
        return parts.isEmpty ? 'Thẻ nhớ MicroSD' : parts.join(' · ');
    }
  }

  void _syncMediaPopup() {
    _mediaHandler.syncFromSpeaker(
      _state,
      title: currentDisplayTitle,
      subtitle: currentDisplaySubtitle,
    );
  }

  Future<void> setDemoMode(bool demo) async {
    _state = _state.copyWith(isDemoMode: demo, clearSyncError: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefDemoMode, demo);
    } catch (_) {}

    if (demo) {
      _stopPolling();
      _seedDemoData();
    } else {
      _tracks.clear();
      _stations.clear();
      _wasReachable = false;
      _lastSdOk = null;
      _lastWifiKey = null;
      _state = _state.copyWith(
        deviceReachable: false,
        clearOtaInfo: true,
        savedWifis: const [],
      );
      if (autoPoll) {
        _startPolling();
      }
      await connectAndSync();
    }
    _syncMediaPopup();
    notifyListeners();
  }

  Future<void> connectToApSetupMode() async {
    await updateEspIp('192.168.4.1');
    if (_state.isDemoMode) {
      await setDemoMode(false);
    }
  }

  Future<void> updateEspIp(String ip) async {
    final clean = ip.trim().replaceAll(RegExp(r'^https?://'), '').replaceAll(RegExp(r'/$'), '');
    if (clean.isEmpty) return;
    _wasReachable = false;
    _lastSdOk = null;
    _lastWifiKey = null;
    _state = _state.copyWith(
      espIp: clean,
      deviceReachable: false,
      clearSyncError: true,
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefEspIp, clean);
    } catch (_) {}
    notifyListeners();
    if (!_state.isDemoMode) {
      await connectAndSync();
    }
  }

  Future<void> connectAndSync() async {
    if (_state.isDemoMode) return;
    await refreshFromEsp(silent: false);
    if (_state.deviceReachable) {
      await Future.wait([
        rescanSd(),
        refreshRadiosFromEsp(),
        refreshSavedWifis(),
        refreshOtaInfo(),
      ]);
    }
  }

  void _startPolling() {
    _stopPolling();
    _pollingTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => refreshFromEsp(silent: true),
    );
  }

  void _stopPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
  }

  void _scheduleShortRefresh() {
    _delayedRefreshTimer?.cancel();
    _delayedRefreshTimer = Timer(
      const Duration(milliseconds: 250),
      () => refreshFromEsp(silent: true),
    );
  }

  Future<void> refreshFromEsp({bool silent = false}) async {
    if (_state.isDemoMode || _isBusy || _isPollInFlight) return;
    _isPollInFlight = true;
    try {
      final p = await _api.fetchStatus(_state.espIp);
      final recentlyDraggedVol =
          DateTime.now().difference(_lastVolumeDragAt).inMilliseconds < 1500;
      final effectiveVol = recentlyDraggedVol ? _state.volume : p.volume;
      if (effectiveVol > 0) _volumeBeforeMute = effectiveVol;

      final recentlySeeked =
          DateTime.now().difference(_lastSeekAt).inMilliseconds < 1500;
      final effectiveElapsed = recentlySeeked ? _state.elapsedSec : p.elapsed;

      final justConnected = !_wasReachable;
      _wasReachable = true;

      _state = _state.copyWith(
        source: p.mode,
        status: p.state,
        currentName: p.name,
        currentTrackId: p.mode == AudioSourceMode.sd ? p.name : _state.currentTrackId,
        currentStationId: p.mode == AudioSourceMode.radio ? p.name : _state.currentStationId,
        streamTitle: p.title,
        deviceError: p.error,
        codec: p.codec,
        kbps: p.kbps,
        sampleRate: p.rate,
        elapsedSec: effectiveElapsed,
        totalSec: p.total,
        trackIndex: p.index,
        trackCount: p.count,
        volume: effectiveVol,
        isMuted: effectiveVol == 0,
        batteryPct: p.bat,
        batteryMv: p.batMv,
        batteryWarn: p.batWarn,
        batteryLow: p.batLow,
        sdOk: p.sd,
        pcfOk: p.pcf,
        wifiConnected: p.online,
        deviceReachable: true,
        wifiSsid: p.ssid,
        deviceIp: p.ip,
        freeHeapKb: p.freeHeapKb,
        minFreeHeapKb: p.minFreeHeapKb,
        clearSyncError: true,
      );
      _syncMediaPopup();
      notifyListeners();

      if (p.online &&
          p.ssid.trim().isNotEmpty &&
          p.ip.trim().isNotEmpty &&
          p.ip.trim() != '192.168.4.1' &&
          _wifiIpMap[p.ssid.trim()] != p.ip.trim()) {
        unawaited(saveWifiIp(p.ssid.trim(), p.ip.trim()));
      }

      final wifiKey = '${p.online}|${p.ssid}';
      if (justConnected) {
        unawaited(rescanSd());
        unawaited(refreshRadiosFromEsp());
        unawaited(refreshSavedWifis());
        unawaited(refreshOtaInfo());
      } else {
        if (_lastSdOk != p.sd) {
          unawaited(rescanSd());
        }
        if (_lastWifiKey != wifiKey) {
          unawaited(refreshSavedWifis());
        }
      }
      _lastSdOk = p.sd;
      _lastWifiKey = wifiKey;
    } catch (e) {
      _wasReachable = false;
      _state = _state.copyWith(
        deviceReachable: false,
        lastSyncError: silent && _state.lastSyncError == null
            ? 'Mất liên lạc với loa tại ${_state.espIp}'
            : (!silent ? 'Không kết nối được tới ${_state.espIp}: $e' : null),
      );
      notifyListeners();
    } finally {
      _isPollInFlight = false;
    }
  }

  Future<void> rescanSd() async {
    if (_state.isDemoMode) {
      _state = _state.copyWith(
        freeHeapKb: 140 + Random().nextInt(14),
      );
      notifyListeners();
      return;
    }
    try {
      final fetched = await _api.fetchTracks(_state.espIp);
      _tracks
        ..clear()
        ..addAll(fetched);
      _state = _state.copyWith(sdOk: true, clearSyncError: true);
      notifyListeners();
    } on Esp32ApiException catch (e) {
      if (e.statusCode == 404) {
        _tracks.clear();
        _state = _state.copyWith(sdOk: false);
        notifyListeners();
      } else {
        _state = _state.copyWith(lastSyncError: e.message);
        notifyListeners();
      }
    } catch (e) {
      _state = _state.copyWith(lastSyncError: 'Lỗi đọc thẻ SD: $e');
      notifyListeners();
    }
  }

  Future<void> refreshRadiosFromEsp() async {
    if (_state.isDemoMode) return;
    try {
      final fetched = await _api.fetchRadioStations(_state.espIp);
      _stations
        ..clear()
        ..addAll(fetched);
      notifyListeners();
    } catch (_) {}
  }

  Future<void> refreshSavedWifis() async {
    if (_state.isDemoMode) return;
    try {
      final list = await _api.fetchSavedWifis(_state.espIp);
      _state = _state.copyWith(savedWifis: list);
      notifyListeners();
    } catch (_) {}
  }

  Future<void> refreshOtaInfo() async {
    if (_state.isDemoMode) return;
    try {
      final info = await _api.fetchOtaInfo(_state.espIp);
      _state = _state.copyWith(otaInfo: info);
      notifyListeners();
      if (!_hasAutoCheckedGithub && info.supported && !info.pending) {
        _hasAutoCheckedGithub = true;
        unawaited(checkGithubFirmwareUpdate());
      }
    } catch (_) {}
  }

  /// Switches between SD and Radio over HTTP when the physical RS25 knob is not on Bluetooth.
  /// Turning the physical RS25 knob on the speaker always takes precedence.
  Future<String?> setSourceMode(AudioSourceMode mode) async {
    if (!_state.isDemoMode) {
      if (mode == AudioSourceMode.bluetooth) {
        return 'Chế độ Bluetooth phải xoay núm vật lý RS25 trên loa (chuyển mạch âm thanh phần cứng).';
      }
      if (_state.source == AudioSourceMode.bluetooth) {
        return 'Loa đang ở Bluetooth, hãy xoay núm RS25 trên loa sang Thẻ SD hoặc Radio trước.';
      }
      if (_state.source == mode) return null;
      return _dispatchCmd('mode', mode.apiValue);
    }
    if (_state.source == mode) return null;
    final nextName = mode == AudioSourceMode.sd
        ? (_tracks.isNotEmpty ? _tracks.first.fileName : '')
        : mode == AudioSourceMode.radio
            ? (_stations.isNotEmpty ? _stations.first.name : '')
            : '';
    _state = _state.copyWith(
      source: mode,
      status: mode == AudioSourceMode.bluetooth
          ? PlaybackStatus.stopped
          : PlaybackStatus.playing,
      currentName: nextName,
      trackIndex: 1,
      trackCount: mode == AudioSourceMode.sd
          ? _tracks.length
          : mode == AudioSourceMode.radio
              ? _stations.length
              : 0,
      clearSyncError: true,
    );
    _syncMediaPopup();
    notifyListeners();
    return null;
  }

  Future<String?> togglePlayPause() async {
    if (_state.status == PlaybackStatus.uploading) return null;
    if (_state.isDemoMode) {
      final next = _state.status.isActive
          ? (_state.source == AudioSourceMode.radio
              ? PlaybackStatus.stopped
              : PlaybackStatus.paused)
          : PlaybackStatus.playing;
      _state = _state.copyWith(status: next);
      _syncMediaPopup();
      notifyListeners();
      return null;
    }
    return _dispatchCmd('toggle');
  }

  Future<void> stopPlayback() async {
    if (_state.isDemoMode) {
      _state = _state.copyWith(status: PlaybackStatus.stopped);
      _syncMediaPopup();
      notifyListeners();
      return;
    }
    if (_state.status.isActive) {
      await _dispatchCmd('toggle');
    }
  }

  Future<String?> nextItem() async {
    if (_state.isDemoMode) {
      if (_state.source == AudioSourceMode.sd && _tracks.isNotEmpty) {
        final nextIdx = (_state.trackIndex) % _tracks.length;
        return selectTrack(_tracks[nextIdx]);
      }
      if (_state.source == AudioSourceMode.radio && _stations.isNotEmpty) {
        final nextIdx = (_state.trackIndex) % _stations.length;
        return selectStationAt(nextIdx);
      }
      return null;
    }
    return _dispatchCmd('next');
  }

  Future<String?> previousItem() async {
    if (_state.isDemoMode) {
      if (_state.source == AudioSourceMode.sd && _tracks.isNotEmpty) {
        final cur = _state.trackIndex <= 0 ? 0 : _state.trackIndex - 1;
        final prevIdx = (cur - 1 + _tracks.length) % _tracks.length;
        return selectTrack(_tracks[prevIdx]);
      }
      if (_state.source == AudioSourceMode.radio && _stations.isNotEmpty) {
        final cur = _state.trackIndex <= 0 ? 0 : _state.trackIndex - 1;
        final prevIdx = (cur - 1 + _stations.length) % _stations.length;
        return selectStationAt(prevIdx);
      }
      return null;
    }
    return _dispatchCmd('prev');
  }

  Future<String?> selectTrack(TrackItem track) async {
    if (_state.isDemoMode) {
      final idx = _tracks.indexWhere((t) => t.fileName == track.fileName);
      _state = _state.copyWith(
        source: AudioSourceMode.sd,
        currentTrackId: track.fileName,
        currentName: track.fileName,
        trackIndex: idx >= 0 ? idx + 1 : 1,
        trackCount: _tracks.length,
        status: PlaybackStatus.playing,
        clearSyncError: true,
      );
      _syncMediaPopup();
      notifyListeners();
      return null;
    }
    if (_state.source == AudioSourceMode.bluetooth) {
      return 'Loa đang ở Bluetooth, hãy xoay núm RS25 sang Thẻ SD hoặc Radio trước.';
    }
    if (_state.source == AudioSourceMode.radio) {
      final modeErr = await _dispatchCmd('mode', 'sd');
      if (modeErr != null) return modeErr;
    }
    return _dispatchCmd('file', track.fileName);
  }

  Future<String?> selectStationAt(int index) async {
    if (index < 0 || index >= _stations.length) return 'Kênh không hợp lệ';
    if (_state.isDemoMode) {
      final st = _stations[index];
      _state = _state.copyWith(
        source: AudioSourceMode.radio,
        currentStationId: st.name,
        currentName: st.name,
        trackIndex: index + 1,
        trackCount: _stations.length,
        status: PlaybackStatus.playing,
        clearSyncError: true,
      );
      _syncMediaPopup();
      notifyListeners();
      return null;
    }
    if (_state.source == AudioSourceMode.bluetooth) {
      return 'Loa đang ở Bluetooth, hãy xoay núm RS25 sang Radio hoặc Thẻ SD trước.';
    }
    if (_state.source == AudioSourceMode.sd) {
      final modeErr = await _dispatchCmd('mode', 'radio');
      if (modeErr != null) return modeErr;
    }
    return _dispatchCmd('station', index);
  }

  Future<String?> deleteTrack(TrackItem track) async {
    if (!_state.isDemoMode) {
      try {
        await _api.deleteTrack(_state.espIp, track.fileName);
        await rescanSd();
        return null;
      } catch (e) {
        return e.toString();
      }
    }
    _tracks.removeWhere((t) => t.fileName == track.fileName);
    notifyListeners();
    return null;
  }

  Future<String?> addRadioStation({
    required String name,
    required String url,
  }) async {
    final cleanName = name.trim();
    final cleanUrl = url.trim();
    if (cleanName.isEmpty || cleanName.contains('\n')) {
      return 'Tên kênh không hợp lệ';
    }
    if ((!cleanUrl.startsWith('http://') && !cleanUrl.startsWith('https://')) ||
        RegExp(r'[\s\r\n\t]').hasMatch(cleanUrl)) {
      return 'Địa chỉ kênh phải bắt đầu bằng http:// hoặc https:// và không chứa khoảng trắng';
    }
    if (_stations.length >= maxStations) {
      return 'Tối đa $maxStations kênh radio';
    }

    final nextList = [
      ..._stations,
      RadioStation(id: cleanUrl, name: cleanName, url: cleanUrl),
    ];

    if (!_state.isDemoMode) {
      try {
        await _api.saveRadioStations(_state.espIp, nextList);
        _stations
          ..clear()
          ..addAll(nextList);
        notifyListeners();
        return null;
      } catch (e) {
        return e.toString();
      }
    }

    _stations
      ..clear()
      ..addAll(nextList);
    notifyListeners();
    return null;
  }

  Future<String?> deleteRadioStationAt(int index) async {
    if (index < 0 || index >= _stations.length) return 'Kênh không hợp lệ';
    final nextList = List<RadioStation>.from(_stations)..removeAt(index);

    if (!_state.isDemoMode) {
      try {
        await _api.saveRadioStations(_state.espIp, nextList);
        _stations
          ..clear()
          ..addAll(nextList);
        notifyListeners();
        return null;
      } catch (e) {
        return e.toString();
      }
    }

    _stations
      ..clear()
      ..addAll(nextList);
    notifyListeners();
    return null;
  }

  void setVolume(int value) {
    final clamped = value.clamp(0, 100);
    if (clamped > 0) _volumeBeforeMute = clamped;
    _lastVolumeDragAt = DateTime.now();
    _state = _state.copyWith(volume: clamped, isMuted: clamped == 0);
    _syncMediaPopup();
    notifyListeners();

    _volumeDebounceTimer?.cancel();
    _volumeDebounceTimer = Timer(const Duration(milliseconds: 120), () {
      _dispatchCmd('volume', clamped);
    });
  }

  void stepVolume(int delta) {
    setVolume(_state.volume + delta);
  }

  void seekTo(int seconds) {
    if (_state.source != AudioSourceMode.sd || _state.totalSec <= 0) return;
    final clamped = seconds.clamp(0, _state.totalSec);
    _lastSeekAt = DateTime.now();
    _state = _state.copyWith(elapsedSec: clamped);
    notifyListeners();
    if (!_state.isDemoMode) {
      unawaited(_dispatchCmd('seek', clamped));
    }
  }

  void toggleMute() {
    if (_state.isMuted || _state.volume == 0) {
      setVolume(_volumeBeforeMute > 0 ? _volumeBeforeMute : 60);
    } else {
      _volumeBeforeMute = _state.volume;
      setVolume(0);
    }
  }

  Future<void> setYoutubeServerUrl(String url) async {
    final cleaned = url.trim();
    _youtubeServerUrl = cleaned.isNotEmpty ? cleaned : defaultYoutubeServerUrl;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefYoutubeServerUrl, _youtubeServerUrl);
    } catch (_) {}
  }

  Future<void> setLockScreenPopupEnabled(bool enabled) async {
    _state = _state.copyWith(lockScreenPopupEnabled: enabled);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefPopupEnabled, enabled);
    } catch (_) {}
    _syncMediaPopup();
    notifyListeners();
  }

  void cancelUpload() {
    _cancelUploadFlag = true;
  }

  void clearUploadBanner() {
    if (_uploadTask.isActive) return;
    _uploadTask = const UploadTaskState();
    notifyListeners();
  }

  Future<bool> uploadLocalFile({
    required String originalName,
    required int sizeBytes,
    Stream<List<int>>? byteStream,
    bool keepOriginalName = false,
  }) async {
    if (!FilenameNormalizer.isSupportedAudioExtension(originalName)) {
      _uploadTask = UploadTaskState(
        originalName: originalName,
        stage: UploadStage.failed,
        errorMessage: 'Chỉ hỗ trợ tệp .mp3, .aac hoặc .wav.',
      );
      notifyListeners();
      return false;
    }

    final targetName = keepOriginalName
        ? originalName.trim()
        : FilenameNormalizer.normalizeForSd(originalName);

    if (_state.source == AudioSourceMode.sd &&
        _state.currentName.toLowerCase() == targetName.toLowerCase() &&
        _state.status != PlaybackStatus.stopped) {
      _uploadTask = UploadTaskState(
        originalName: originalName,
        normalizedName: targetName,
        stage: UploadStage.failed,
        errorMessage:
            '$targetName đang phát, hãy chuyển bài khác rồi tải lại.',
      );
      notifyListeners();
      return false;
    }

    _cancelUploadFlag = false;
    _isBusy = true;
    _uploadTask = UploadTaskState(
      originalName: originalName,
      normalizedName: targetName,
      stage: UploadStage.uploadingToEsp,
      progress: 0.0,
      speedKbps: 0.0,
      isActive: true,
    );
    notifyListeners();

    try {
      if (_state.isDemoMode || byteStream == null) {
        await _runSimulatedUpload(targetName);
      } else {
        await _api.uploadFileStream(
          host: _state.espIp,
          fileName: targetName,
          byteStream: byteStream,
          totalBytes: sizeBytes,
          isCancelled: () => _cancelUploadFlag,
          onProgress: (progress, speedKbps) {
            _uploadTask = _uploadTask.copyWith(
              progress: progress,
              speedKbps: speedKbps,
            );
            notifyListeners();
          },
        );
      }

      if (_state.isDemoMode) {
        _tracks.removeWhere((t) => t.fileName == targetName);
        _tracks.add(
          TrackItem(
            id: targetName,
            title: targetName.replaceAll(
              RegExp(r'\.(mp3|aac|wav)$', caseSensitive: false),
              '',
            ),
            fileName: targetName,
            sizeBytes: sizeBytes,
            format: targetName.toLowerCase().endsWith('.wav')
                ? 'WAV'
                : targetName.toLowerCase().endsWith('.aac')
                    ? 'AAC'
                    : 'MP3',
            durationLabel: '--:--',
          ),
        );
      }

      _uploadTask = _uploadTask.copyWith(
        stage: UploadStage.completed,
        progress: 1.0,
        isActive: false,
      );
      _state = _state.copyWith(
        lastUploadKbps: _uploadTask.speedKbps > 0
            ? _uploadTask.speedKbps.round()
            : _state.lastUploadKbps,
      );
      notifyListeners();
      return true;
    } catch (e) {
      _uploadTask = _uploadTask.copyWith(
        stage: UploadStage.failed,
        errorMessage: e.toString(),
        isActive: false,
      );
      notifyListeners();
      return false;
    } finally {
      _isBusy = false;
      if (!_state.isDemoMode) {
        await rescanSd();
      }
    }
  }

  Future<List<String>> fetchYoutubeSuggestions(String query) {
    return _youtube.fetchSuggestions(query);
  }

  Future<void> searchYoutube(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _isSearchingYoutube = true;
    _youtubeError = null;
    notifyListeners();
    try {
      _youtubeResults = await _youtube.searchVideos(trimmed);
      if (_youtubeResults.isEmpty) {
        _youtubeError = 'Không tìm thấy bài hát phù hợp.';
      }
    } catch (e) {
      _youtubeError = 'Không tìm được trên YouTube: $e';
    } finally {
      _isSearchingYoutube = false;
      notifyListeners();
    }
  }

  /// Downloads M4A from YouTube, extracts ADTS `.aac`, and streams to speaker SD.
  Future<String?> downloadYoutubeToSd(YoutubeTrackResult track) async {
    if (!_state.isDemoMode && !_state.sdOk) {
      return 'Chưa gắn thẻ SD trên loa.';
    }
    final targetName = FilenameNormalizer.normalizeForSd(
      track.title,
      defaultExtension: '.aac',
    );
    if (_state.source == AudioSourceMode.sd &&
        _state.currentName.toLowerCase() == targetName.toLowerCase() &&
        _state.status != PlaybackStatus.stopped) {
      return '$targetName đang phát, hãy chuyển bài khác trước.';
    }

    _cancelUploadFlag = false;
    _lastUploadedFileName = null;
    _uploadTask = UploadTaskState(
      originalName: track.title,
      normalizedName: targetName,
      stage: UploadStage.downloadingYoutube,
      progress: 0.0,
      activeYoutubeId: track.videoId,
      isActive: true,
    );
    notifyListeners();

    var uploadStarted = false;
    try {
      if (_state.isDemoMode) {
        await _runSimulatedUpload(targetName);
      } else {
        final aacBytes = await _youtube.downloadAdtsAac(
          track.videoId,
          serverUrl: _youtubeServerUrl,
          isCancelled: () => _cancelUploadFlag,
          onProgress: (p) {
            _uploadTask = _uploadTask.copyWith(
              stage: UploadStage.downloadingYoutube,
              progress: (p * 0.50).clamp(0.0, 0.50),
            );
            notifyListeners();
          },
        );

        if (_cancelUploadFlag) {
          throw StateError('Đã hủy tác vụ YouTube.');
        }

        _uploadTask = _uploadTask.copyWith(
          stage: UploadStage.uploadingToEsp,
          progress: 0.52,
        );
        notifyListeners();

        _isBusy = true;
        uploadStarted = true;
        await _api.uploadFileStream(
          host: _state.espIp,
          fileName: targetName,
          byteStream: Stream<List<int>>.value(aacBytes),
          totalBytes: aacBytes.length,
          isCancelled: () => _cancelUploadFlag,
          onProgress: (p, speedKbps) {
            _uploadTask = _uploadTask.copyWith(
              stage: UploadStage.uploadingToEsp,
              progress: (0.52 + p * 0.48).clamp(0.0, 1.0),
              speedKbps: speedKbps,
            );
            notifyListeners();
          },
        );
      }

      _lastUploadedFileName = targetName;
      _uploadTask = _uploadTask.copyWith(
        stage: UploadStage.completed,
        progress: 1.0,
        clearYoutubeId: true,
        isActive: false,
      );
      notifyListeners();
      return null;
    } catch (e) {
      final msg = e.toString().replaceFirst(RegExp(r'^Bad state:\s*'), '');
      _uploadTask = _uploadTask.copyWith(
        stage: UploadStage.failed,
        errorMessage: msg,
        clearYoutubeId: true,
        isActive: false,
      );
      notifyListeners();
      return msg;
    } finally {
      _isBusy = false;
      if (!_state.isDemoMode && uploadStarted) {
        await rescanSd();
      }
    }
  }

  Future<void> _runSimulatedUpload(String targetName) async {
    const steps = 16;
    for (var i = 1; i <= steps; i++) {
      if (_cancelUploadFlag) {
        throw StateError('Đã hủy tải lên loa.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 90));
      _uploadTask = _uploadTask.copyWith(
        normalizedName: targetName,
        progress: i / steps,
        speedKbps: 185.0 + (i % 5) * 14.5,
      );
      notifyListeners();
    }
  }

  Future<String?> scanNearbyWifis() async {
    if (_state.isDemoMode) {
      _scannedWifis = const [
        WifiScanResult(ssid: 'Demo_WiFi', rssi: -48, isOpen: false),
        WifiScanResult(ssid: 'Lab_VXL_2.4G', rssi: -63, isOpen: false),
      ];
      notifyListeners();
      return null;
    }
    _isScanningWifi = true;
    _isBusy = true;
    notifyListeners();
    try {
      _scannedWifis = await _api.scanWifis(_state.espIp);
      return null;
    } catch (e) {
      return 'Lỗi quét Wi-Fi: $e';
    } finally {
      _isScanningWifi = false;
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<String> applyWifiConfig({
    required String ssid,
    required String password,
  }) async {
    final cleanSsid = ssid.trim();
    if (cleanSsid.isEmpty || cleanSsid.length > 32) {
      return 'Tên Wi-Fi phải dài 1–32 ký tự.';
    }
    if (password.isNotEmpty && (password.length < 8 || password.length > 63)) {
      return 'Mật khẩu Wi-Fi phải dài 8–63 ký tự (hoặc để trống nếu mạng mở).';
    }
    if (_state.isDemoMode) {
      _state = _state.copyWith(wifiConnected: true, wifiSsid: cleanSsid);
      notifyListeners();
      return 'Demo: Đã lưu Wi-Fi "$cleanSsid".';
    }
    try {
      await _api.configureWifi(
        host: _state.espIp,
        ssid: cleanSsid,
        password: password,
      );
      return 'Đã gửi Wi-Fi "$cleanSsid" cho loa. Xem IP mới trên màn hình LCD của loa.';
    } catch (e) {
      return 'Lỗi gửi Wi-Fi: $e';
    }
  }

  Future<void> saveWifiIp(String ssid, String ip) async {
    final cleanSsid = ssid.trim();
    final cleanIp = ip.trim();
    if (cleanSsid.isEmpty || cleanIp.isEmpty || cleanIp == '192.168.4.1') {
      return;
    }
    if (_wifiIpMap[cleanSsid] == cleanIp) return;
    _wifiIpMap[cleanSsid] = cleanIp;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefWifiIpMap, jsonEncode(_wifiIpMap));
    } catch (_) {}
  }

  Future<void> removeSavedWifiIp(String ssid) async {
    final cleanSsid = ssid.trim();
    if (!_wifiIpMap.containsKey(cleanSsid)) return;
    _wifiIpMap.remove(cleanSsid);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefWifiIpMap, jsonEncode(_wifiIpMap));
    } catch (_) {}
  }

  Future<({String? newIp, String message})> provisionWifiAndCaptureIp({
    required String ssid,
    required String password,
  }) async {
    final cleanSsid = ssid.trim();
    if (cleanSsid.isEmpty || cleanSsid.length > 32) {
      return (newIp: null, message: 'Tên Wi-Fi phải dài 1–32 ký tự.');
    }
    if (password.isNotEmpty && (password.length < 8 || password.length > 63)) {
      return (
        newIp: null,
        message: 'Mật khẩu Wi-Fi phải dài 8–63 ký tự (hoặc để trống nếu mạng mở).'
      );
    }
    if (_state.isDemoMode) {
      await saveWifiIp(cleanSsid, '192.168.1.105');
      return (
        newIp: '192.168.1.105',
        message: 'Demo: Đã gửi Wi-Fi "$cleanSsid" (192.168.1.105).'
      );
    }

    final host = _state.espIp;
    try {
      await _api.configureWifi(
        host: host,
        ssid: cleanSsid,
        password: password,
      );
    } catch (e) {
      return (newIp: null, message: 'Lỗi gửi Wi-Fi: $e');
    }

    // Thử chờ loa lấy IP mới trên mạng vừa cấu hình để tự lưu SSID -> IP
    String? capturedIp;
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      try {
        final st = await _api.fetchStatus(host);
        if (st.online &&
            st.ssid.trim() == cleanSsid &&
            st.ip.trim().isNotEmpty &&
            st.ip.trim() != '192.168.4.1') {
          capturedIp = st.ip.trim();
          break;
        }
      } catch (_) {
        // Nếu loa đã tắt AP giữa chừng thì dừng poll
        if (host == '192.168.4.1' && i >= 2) break;
      }
    }

    if (capturedIp != null) {
      await saveWifiIp(cleanSsid, capturedIp);
      await WifiConnectService.disconnectFromAp();
      await updateEspIp(capturedIp);
      return (
        newIp: capturedIp,
        message: 'Đã kết nối "$cleanSsid" và lưu IP $capturedIp.'
      );
    }

    final knownIp = _wifiIpMap[cleanSsid];
    await WifiConnectService.disconnectFromAp();
    if (knownIp != null && knownIp.isNotEmpty) {
      await updateEspIp(knownIp);
      return (
        newIp: knownIp,
        message:
            'Đã gửi Wi-Fi "$cleanSsid". App chuyển sang IP đã lưu $knownIp.'
      );
    }
    return (
      newIp: null,
      message:
          'Đã gửi Wi-Fi "$cleanSsid" cho loa. Xem IP mới trên màn hình LCD của loa.'
    );
  }

  Future<String> useSavedWifi(String ssid) async {
    if (_state.isDemoMode) {
      _state = _state.copyWith(wifiSsid: ssid, wifiConnected: true);
      notifyListeners();
      return 'Demo: Đang kết nối $ssid';
    }
    try {
      await _api.useSavedWifi(_state.espIp, ssid);
      final savedIp = _wifiIpMap[ssid];
      if (savedIp != null && savedIp.isNotEmpty) {
        return 'Loa đang kết nối $ssid (IP đã lưu: $savedIp).';
      }
      return 'Loa đang kết nối $ssid. Xem địa chỉ IP mới trên màn hình loa.';
    } catch (e) {
      return 'Lỗi chuyển Wi-Fi: $e';
    }
  }

  Future<String> deleteSavedWifi(String ssid) async {
    if (_state.isDemoMode) {
      final list = List<String>.from(_state.savedWifis)..remove(ssid);
      _state = _state.copyWith(savedWifis: list);
      notifyListeners();
      return 'Đã xóa $ssid';
    }
    try {
      await _api.deleteSavedWifi(_state.espIp, ssid);
      await refreshSavedWifis();
      return 'Đã xóa Wi-Fi $ssid khỏi loa.';
    } catch (e) {
      return 'Lỗi xóa Wi-Fi: $e';
    }
  }

  void cancelOtaUpdate() {
    _cancelOtaFlag = true;
  }

  void clearOtaTask() {
    if (_otaTask.isActive) return;
    _otaTask = const OtaTaskState();
    notifyListeners();
  }

  Future<String?> startOtaUpdate({
    required String fileName,
    required int sizeBytes,
    required Stream<List<int>> byteStream,
  }) async {
    if (!fileName.toLowerCase().endsWith('.bin')) {
      return 'Chỉ nhận file firmware .bin';
    }
    final maxSz = _state.otaInfo?.maxSize ?? 0;
    if (maxSz > 0 && sizeBytes > maxSz) {
      return 'File lớn hơn dung lượng phân vùng OTA ($maxSz bytes).';
    }
    if (_state.isDemoMode) {
      return 'Hãy tắt chế độ Demo để nạp OTA lên loa thật.';
    }

    _cancelOtaFlag = false;
    _isBusy = true;
    _otaTask = OtaTaskState(
      stage: OtaStage.waitingConfirm,
      fileName: fileName,
      confirmLeft: 30,
      message: 'Đang gửi yêu cầu OTA...',
      isActive: true,
    );
    notifyListeners();

    try {
      await _api.requestOta(_state.espIp, sizeBytes);

      var confirmState = 'waiting';
      while (confirmState == 'waiting') {
        if (_cancelOtaFlag) {
          throw StateError('Đã hủy thao tác OTA trên app.');
        }
        final info = await _api.fetchOtaInfo(_state.espIp);
        confirmState = info.confirm;
        if (confirmState == 'waiting') {
          _otaTask = _otaTask.copyWith(
            stage: OtaStage.waitingConfirm,
            confirmLeft: info.confirmLeft,
            message:
                'Nhấn nút NEXT trên loa để xác nhận (còn ${info.confirmLeft}s), PREV để hủy',
          );
          notifyListeners();
          await Future<void>.delayed(const Duration(milliseconds: 400));
        }
      }

      if (confirmState == 'cancelled') {
        throw StateError('Đã hủy cập nhật OTA trên loa.');
      }
      if (confirmState != 'approved') {
        throw StateError('Hết 30 giây chờ xác nhận trên loa.');
      }

      _otaTask = _otaTask.copyWith(
        stage: OtaStage.uploading,
        progress: 0.0,
        message: 'Đang nạp firmware 0%',
      );
      notifyListeners();

      await _api.uploadOtaFirmware(
        host: _state.espIp,
        byteStream: byteStream,
        totalBytes: sizeBytes,
        isCancelled: () => _cancelOtaFlag,
        onProgress: (p) {
          _otaTask = _otaTask.copyWith(
            stage: OtaStage.uploading,
            progress: p,
            message: 'Đang nạp firmware ${(p * 100).round()}%',
          );
          notifyListeners();
        },
      );

      _otaTask = _otaTask.copyWith(
        stage: OtaStage.rebooting,
        progress: 1.0,
        message: 'Đã nạp xong, loa đang khởi động lại...',
        isActive: false,
      );
      notifyListeners();

      _otaRebootTimer?.cancel();
      _otaRebootTimer = Timer(const Duration(seconds: 4), () {
        refreshOtaInfo();
        refreshFromEsp(silent: true);
      });
      return null;
    } catch (e) {
      _otaTask = _otaTask.copyWith(
        stage: OtaStage.failed,
        message: e.toString(),
        isActive: false,
      );
      notifyListeners();
      return e.toString();
    } finally {
      _isBusy = false;
      unawaited(refreshOtaInfo());
    }
  }

  static const String _githubLatestReleaseUrl =
      'https://api.github.com/repos/vietdai-bk/esp32_radio_sd_bluetooth_speaker/releases/latest';

  static List<int> _parseSemver(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final core = cleaned.split(RegExp(r'[-+]')).first;
    final parts = core.split('.');
    return List<int>.generate(
      3,
      (i) => i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0,
    );
  }

  static int _compareSemver(String a, String b) {
    final pa = _parseSemver(a);
    final pb = _parseSemver(b);
    for (var i = 0; i < 3; i++) {
      if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
    }
    return 0;
  }

  Future<String?> checkGithubFirmwareUpdate() async {
    if (_checkingGithubUpdate) return null;
    _checkingGithubUpdate = true;
    notifyListeners();
    try {
      final resp = await http.get(
        Uri.parse(_githubLatestReleaseUrl),
        headers: const {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'HydrosSpeakerApp/1.0',
        },
      ).timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) {
        return 'Không kiểm tra được GitHub (HTTP ${resp.statusCode}).';
      }
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final tagName = (data['tag_name'] as String? ?? '').trim();
      final assets = (data['assets'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
      Map<String, dynamic>? binAsset;
      for (final a in assets) {
        final name = (a['name'] as String? ?? '').toLowerCase();
        if (name == 'loa.bin') {
          binAsset = a;
          break;
        }
        if (name.endsWith('.bin') && binAsset == null) {
          binAsset = a;
        }
      }
      if (binAsset == null) {
        return 'Bản phát hành $tagName trên GitHub chưa có file firmware .bin.';
      }
      final assetName = binAsset['name'] as String? ?? 'loa.bin';
      final downloadUrl = binAsset['browser_download_url'] as String? ?? '';
      final sizeBytes = (binAsset['size'] as num?)?.toInt() ?? 0;
      if (downloadUrl.isEmpty) {
        return 'Không tìm thấy link tải file .bin trên GitHub.';
      }
      final currentVer = _state.otaInfo?.version ?? '';
      final newer = tagName.isNotEmpty &&
          (currentVer.isEmpty || _compareSemver(tagName, currentVer) > 0);
      _githubUpdate = GithubFirmwareUpdate(
        tagName: tagName,
        assetName: assetName,
        downloadUrl: downloadUrl,
        sizeBytes: sizeBytes,
        hasNewerVersion: newer,
      );
      return null;
    } catch (e) {
      return 'Lỗi kiểm tra GitHub: $e';
    } finally {
      _checkingGithubUpdate = false;
      notifyListeners();
    }
  }

  Future<String?> downloadAndStartGithubOta() async {
    final update = _githubUpdate;
    if (update == null) {
      return 'Hãy kiểm tra bản cập nhật từ GitHub trước.';
    }
    if (_state.isDemoMode) {
      return 'Hãy tắt chế độ Demo để nạp OTA lên loa thật.';
    }
    final maxSz = _state.otaInfo?.maxSize ?? 0;
    if (maxSz > 0 && update.sizeBytes > maxSz) {
      return 'File firmware (${update.sizeBytes} B) vượt quá phân vùng OTA ($maxSz B).';
    }

    _cancelOtaFlag = false;
    _isBusy = true;
    _otaTask = OtaTaskState(
      stage: OtaStage.downloading,
      fileName: update.assetName,
      progress: 0.0,
      message: 'Đang tải ${update.assetName} (${update.tagName}) từ GitHub...',
      isActive: true,
    );
    notifyListeners();

    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(update.downloadUrl))
        ..headers['User-Agent'] = 'HydrosSpeakerApp/1.0';
      final resp = await client.send(req).timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        throw StateError('Tải firmware thất bại (HTTP ${resp.statusCode}).');
      }
      final total = resp.contentLength ?? update.sizeBytes;
      final bytes = <int>[];
      await for (final chunk in resp.stream) {
        if (_cancelOtaFlag) {
          throw StateError('Đã hủy tải firmware.');
        }
        bytes.addAll(chunk);
        if (total > 0) {
          final p = (bytes.length / total).clamp(0.0, 1.0);
          _otaTask = _otaTask.copyWith(
            stage: OtaStage.downloading,
            progress: p,
            message: 'Đang tải từ GitHub ${(p * 100).round()}%',
          );
          notifyListeners();
        }
      }
      if (bytes.isEmpty) {
        throw StateError('File firmware tải về bị rỗng.');
      }
      client.close();
      return await startOtaUpdate(
        fileName: update.assetName,
        sizeBytes: bytes.length,
        byteStream: Stream<List<int>>.value(bytes),
      );
    } catch (e) {
      client.close();
      _isBusy = false;
      _otaTask = _otaTask.copyWith(
        stage: OtaStage.failed,
        message: e.toString(),
        isActive: false,
      );
      notifyListeners();
      return e.toString();
    }
  }

  Future<String> confirmOta() async {
    if (_state.isDemoMode) return 'Chế độ Demo';
    try {
      await _api.confirmOta(_state.espIp);
      await refreshOtaInfo();
      return 'Đã xác nhận bản firmware mới.';
    } catch (e) {
      return 'Lỗi xác nhận OTA: $e';
    }
  }

  Future<String> rollbackOta({String? file}) async {
    if (_state.isDemoMode) return 'Chế độ Demo';
    try {
      await _api.rollbackOta(_state.espIp, file: file);
      _otaRebootTimer?.cancel();
      _otaRebootTimer = Timer(const Duration(seconds: 4), () {
        refreshOtaInfo();
        refreshFromEsp(silent: true);
      });
      return 'Đang khôi phục bản backup và khởi động lại loa...';
    } catch (e) {
      return 'Lỗi khôi phục backup: $e';
    }
  }

  Future<String> fetchSystemLog() async {
    if (_state.isDemoMode) {
      return '[Demo] Chế độ giả lập không có nhật ký phần cứng.';
    }
    return _api.fetchLog(_state.espIp);
  }

  Future<String> applyQrPayload(QrConnectionPayload payload) async {
    if (payload.isSpeakerApWifi) {
      await connectToApSetupMode();
      return 'Đây là Wi-Fi cài đặt của loa (${payload.wifiSsid}, mật khẩu: ${payload.wifiPassword ?? ''}). Hãy kết nối điện thoại vào Wi-Fi này — app đã chuyển IP về 192.168.4.1.';
    }

    final actions = <String>[];

    if ((payload.espHost ?? '').isNotEmpty) {
      await updateEspIp(payload.espHost!);
      if (_state.isDemoMode) {
        await setDemoMode(false);
      }
      actions.add('IP loa: ${payload.espHost}');
    }

    if (payload.hasWifi) {
      final msg = await applyWifiConfig(
        ssid: payload.wifiSsid!,
        password: payload.wifiPassword ?? '',
      );
      actions.add(msg);
    }

    if (actions.isEmpty) {
      return 'Mã QR không chứa thông tin kết nối phù hợp.';
    }
    return actions.join(' • ');
  }

  Future<String?> _dispatchCmd(String cmd, [dynamic value]) async {
    if (_state.isDemoMode) return null;
    try {
      final latencyMs = await _api.sendCommand(_state.espIp, cmd, value);
      _state = _state.copyWith(
        lastCmdLatencyMs: latencyMs,
        clearSyncError: true,
      );
      notifyListeners();
      _scheduleShortRefresh();
      return null;
    } catch (e) {
      final msg = e.toString();
      _state = _state.copyWith(lastSyncError: msg);
      notifyListeners();
      return msg;
    }
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    _volumeDebounceTimer?.cancel();
    _delayedRefreshTimer?.cancel();
    _otaRebootTimer?.cancel();
    super.dispose();
  }
}
