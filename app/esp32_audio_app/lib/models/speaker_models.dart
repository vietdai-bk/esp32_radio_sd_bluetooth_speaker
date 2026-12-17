enum AudioSourceMode {
  sd,
  radio,
  bluetooth,
}

extension AudioSourceModeX on AudioSourceMode {
  String get label {
    switch (this) {
      case AudioSourceMode.sd:
        return 'Thẻ SD';
      case AudioSourceMode.radio:
        return 'Radio';
      case AudioSourceMode.bluetooth:
        return 'Bluetooth';
    }
  }

  String get shortBadge {
    switch (this) {
      case AudioSourceMode.sd:
        return 'SD';
      case AudioSourceMode.radio:
        return 'RADIO';
      case AudioSourceMode.bluetooth:
        return 'BT';
    }
  }

  String get apiValue {
    switch (this) {
      case AudioSourceMode.sd:
        return 'sd';
      case AudioSourceMode.radio:
        return 'radio';
      case AudioSourceMode.bluetooth:
        return 'bt';
    }
  }

  static AudioSourceMode fromApi(String? raw) {
    switch ((raw ?? '').toLowerCase()) {
      case 'radio':
        return AudioSourceMode.radio;
      case 'bt':
      case 'bluetooth':
        return AudioSourceMode.bluetooth;
      default:
        return AudioSourceMode.sd;
    }
  }
}

enum PlaybackStatus {
  playing,
  paused,
  stopped,
  connecting,
  buffering,
  uploading,
}

extension PlaybackStatusX on PlaybackStatus {
  bool get isActive =>
      this == PlaybackStatus.playing ||
      this == PlaybackStatus.connecting ||
      this == PlaybackStatus.buffering;

  String get displayLabel {
    switch (this) {
      case PlaybackStatus.playing:
        return 'Đang phát';
      case PlaybackStatus.paused:
        return 'Tạm dừng';
      case PlaybackStatus.stopped:
        return 'Đã dừng';
      case PlaybackStatus.connecting:
        return 'Đang kết nối...';
      case PlaybackStatus.buffering:
        return 'Đang tải luồng...';
      case PlaybackStatus.uploading:
        return 'Đang ghi thẻ SD...';
    }
  }

  static PlaybackStatus fromApi(String? raw) {
    switch ((raw ?? '').toLowerCase()) {
      case 'playing':
        return PlaybackStatus.playing;
      case 'paused':
        return PlaybackStatus.paused;
      case 'connecting':
        return PlaybackStatus.connecting;
      case 'buffering':
        return PlaybackStatus.buffering;
      case 'uploading':
        return PlaybackStatus.uploading;
      default:
        return PlaybackStatus.stopped;
    }
  }
}

enum UploadStage {
  idle,
  downloadingYoutube,
  convertingAac,
  uploadingToEsp,
  completed,
  failed,
}

extension UploadStageX on UploadStage {
  String get label {
    switch (this) {
      case UploadStage.idle:
        return 'Chờ xử lý';
      case UploadStage.downloadingYoutube:
        return 'Đang tải từ YouTube...';
      case UploadStage.convertingAac:
        return 'Đang đóng gói AAC...';
      case UploadStage.uploadingToEsp:
        return 'Đang ghi thẻ SD loa...';
      case UploadStage.completed:
        return 'Đã lưu vào thẻ SD';
      case UploadStage.failed:
        return 'Tải lên thất bại';
    }
  }
}

class YoutubeTrackResult {
  const YoutubeTrackResult({
    required this.videoId,
    required this.title,
    required this.author,
    required this.durationLabel,
    required this.thumbnailUrl,
    required this.estimatedSizeMb,
  });

  final String videoId;
  final String title;
  final String author;
  final String durationLabel;
  final String thumbnailUrl;
  final double estimatedSizeMb;
}

class TrackItem {
  const TrackItem({
    required this.id,
    required this.title,
    required this.fileName,
    required this.sizeBytes,
    required this.format,
    required this.durationLabel,
  });

  final String id;
  final String title;
  final String fileName;
  final int sizeBytes;
  final String format;
  final String durationLabel;

  factory TrackItem.fromJson(Map<String, dynamic> json) {
    final name =
        (json['n'] ?? json['fileName'] ?? json['name'] ?? 'unknown.mp3')
            .toString();
    final lower = name.toLowerCase();
    final detectedFormat = lower.endsWith('.wav')
        ? 'WAV'
        : lower.endsWith('.aac')
            ? 'AAC'
            : 'MP3';
    final stripped = name.replaceAll(
      RegExp(r'\.(mp3|aac|wav)$', caseSensitive: false),
      '',
    );
    final cleanTitle = (json['title'] ??
            (stripped.contains(' ') ? stripped : stripped.replaceAll('_', ' ')))
        .toString();
    final rawSize = json['s'] ?? json['sizeBytes'] ?? json['size'] ?? 0;
    return TrackItem(
      id: (json['id'] ?? name).toString(),
      title: cleanTitle.isEmpty ? name : cleanTitle,
      fileName: name,
      sizeBytes: rawSize is num ? rawSize.toInt() : 0,
      format: (json['format'] ?? detectedFormat).toString().toUpperCase(),
      durationLabel: (json['duration'] ?? '--:--').toString(),
    );
  }
}

class RadioStation {
  const RadioStation({
    required this.id,
    required this.name,
    required this.url,
    this.genre = '',
    this.isCustom = false,
  });

  final String id;
  final String name;
  final String url;
  final String genre;
  final bool isCustom;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'genre': genre,
        'isCustom': isCustom,
      };

  Map<String, dynamic> toFirmwareJson() => {
        'name': name,
        'url': url,
      };

  factory RadioStation.fromJson(Map<String, dynamic> json) {
    final name = (json['name'] ?? 'Radio').toString();
    final url = (json['url'] ?? '').toString();
    return RadioStation(
      id: (json['id'] ?? url).toString(),
      name: name,
      url: url,
      genre: (json['genre'] ?? '').toString(),
      isCustom: json['isCustom'] == true,
    );
  }
}

class UploadTaskState {
  const UploadTaskState({
    this.originalName = '',
    this.normalizedName = '',
    this.stage = UploadStage.idle,
    this.progress = 0.0,
    this.speedKbps = 0.0,
    this.activeYoutubeId,
    this.errorMessage,
    this.isActive = false,
  });

  final String originalName;
  final String normalizedName;
  final UploadStage stage;
  final double progress;
  final double speedKbps;
  final String? activeYoutubeId;
  final String? errorMessage;
  final bool isActive;

  UploadTaskState copyWith({
    String? originalName,
    String? normalizedName,
    UploadStage? stage,
    double? progress,
    double? speedKbps,
    String? activeYoutubeId,
    bool clearYoutubeId = false,
    String? errorMessage,
    bool? isActive,
  }) {
    return UploadTaskState(
      originalName: originalName ?? this.originalName,
      normalizedName: normalizedName ?? this.normalizedName,
      stage: stage ?? this.stage,
      progress: progress ?? this.progress,
      speedKbps: speedKbps ?? this.speedKbps,
      activeYoutubeId:
          clearYoutubeId ? null : (activeYoutubeId ?? this.activeYoutubeId),
      errorMessage: errorMessage,
      isActive: isActive ?? this.isActive,
    );
  }
}

class WifiScanResult {
  const WifiScanResult({
    required this.ssid,
    required this.rssi,
    required this.isOpen,
  });

  final String ssid;
  final int rssi;
  final bool isOpen;

  factory WifiScanResult.fromJson(Map<String, dynamic> json) {
    return WifiScanResult(
      ssid: (json['ssid'] ?? '').toString(),
      rssi: (json['rssi'] as num?)?.toInt() ?? -90,
      isOpen: json['open'] == true,
    );
  }
}

class OtaSdBackup {
  const OtaSdBackup({
    required this.file,
    required this.version,
    required this.built,
    required this.size,
  });

  final String file;
  final String version;
  final String built;
  final int size;

  factory OtaSdBackup.fromJson(Map<String, dynamic> json) {
    return OtaSdBackup(
      file: (json['file'] ?? '').toString(),
      version: (json['version'] ?? '').toString(),
      built: (json['built'] ?? '').toString(),
      size: (json['size'] as num?)?.toInt() ?? 0,
    );
  }
}

class OtaInfo {
  const OtaInfo({
    required this.supported,
    required this.pending,
    required this.rolledBack,
    required this.hasBackup,
    required this.slot,
    required this.version,
    required this.built,
    required this.backupSlot,
    required this.backupVersion,
    required this.backupBuilt,
    required this.maxSize,
    required this.confirm,
    required this.confirmLeft,
    this.sdBackups = const [],
  });

  final bool supported;
  final bool pending;
  final bool rolledBack;
  final bool hasBackup;
  final String slot;
  final String version;
  final String built;
  final String backupSlot;
  final String backupVersion;
  final String backupBuilt;
  final int maxSize;
  final String confirm;
  final int confirmLeft;
  final List<OtaSdBackup> sdBackups;

  factory OtaInfo.fromJson(Map<String, dynamic> json) {
    final rawSd = json['sd_backups'];
    final sdList = rawSd is List
        ? rawSd
            .whereType<Map>()
            .map((e) => OtaSdBackup.fromJson(Map<String, dynamic>.from(e)))
            .where((e) => e.file.isNotEmpty)
            .toList()
        : const <OtaSdBackup>[];
    return OtaInfo(
      supported: json['supported'] == true,
      pending: json['pending'] == true,
      rolledBack: json['rolled_back'] == true,
      hasBackup: json['has_backup'] == true,
      slot: (json['slot'] ?? '').toString(),
      version: (json['version'] ?? '').toString(),
      built: (json['built'] ?? '').toString(),
      backupSlot: (json['backup_slot'] ?? '').toString(),
      backupVersion: (json['backup_version'] ?? '').toString(),
      backupBuilt: (json['backup_built'] ?? '').toString(),
      maxSize: (json['max_size'] as num?)?.toInt() ?? 0,
      confirm: (json['confirm'] ?? 'idle').toString(),
      confirmLeft: (json['confirm_left'] as num?)?.toInt() ?? 0,
      sdBackups: sdList,
    );
  }
}

enum OtaStage {
  idle,
  downloading,
  waitingConfirm,
  uploading,
  rebooting,
  completed,
  failed,
}

class GithubFirmwareUpdate {
  const GithubFirmwareUpdate({
    required this.tagName,
    required this.assetName,
    required this.downloadUrl,
    required this.sizeBytes,
    required this.hasNewerVersion,
  });

  final String tagName;
  final String assetName;
  final String downloadUrl;
  final int sizeBytes;
  final bool hasNewerVersion;
}

class OtaTaskState {
  const OtaTaskState({
    this.stage = OtaStage.idle,
    this.fileName = '',
    this.progress = 0.0,
    this.confirmLeft = 0,
    this.message,
    this.isActive = false,
  });

  final OtaStage stage;
  final String fileName;
  final double progress;
  final int confirmLeft;
  final String? message;
  final bool isActive;

  OtaTaskState copyWith({
    OtaStage? stage,
    String? fileName,
    double? progress,
    int? confirmLeft,
    String? message,
    bool? isActive,
  }) {
    return OtaTaskState(
      stage: stage ?? this.stage,
      fileName: fileName ?? this.fileName,
      progress: progress ?? this.progress,
      confirmLeft: confirmLeft ?? this.confirmLeft,
      message: message,
      isActive: isActive ?? this.isActive,
    );
  }
}

enum QrPayloadType {
  wifi,
  bluetooth,
  combined,
  hostUrl,
  unknown,
}

class QrConnectionPayload {
  const QrConnectionPayload({
    required this.type,
    required this.raw,
    this.wifiSsid,
    this.wifiPassword,
    this.wifiSecurity,
    this.espHost,
    this.btName,
    this.btMac,
    this.btPin,
  });

  final QrPayloadType type;
  final String raw;
  final String? wifiSsid;
  final String? wifiPassword;
  final String? wifiSecurity;
  final String? espHost;
  final String? btName;
  final String? btMac;
  final String? btPin;

  bool get hasWifi => (wifiSsid ?? '').trim().isNotEmpty;
  bool get hasBluetooth =>
      (btName ?? '').trim().isNotEmpty || (btMac ?? '').trim().isNotEmpty;
  bool get isSpeakerApWifi =>
      (wifiSsid ?? '').trim().toUpperCase().startsWith('LOA-');
}

class SpeakerState {
  const SpeakerState({
    required this.source,
    required this.status,
    required this.currentTrackId,
    required this.currentStationId,
    required this.currentName,
    required this.streamTitle,
    required this.deviceError,
    required this.codec,
    required this.kbps,
    required this.sampleRate,
    required this.elapsedSec,
    required this.totalSec,
    required this.trackIndex,
    required this.trackCount,
    required this.volume,
    required this.isMuted,
    required this.batteryPct,
    required this.batteryMv,
    required this.batteryWarn,
    required this.batteryLow,
    required this.sdOk,
    required this.pcfOk,
    required this.wifiConnected,
    required this.deviceReachable,
    required this.wifiSsid,
    required this.deviceIp,
    required this.espIp,
    required this.isDemoMode,
    required this.freeHeapKb,
    required this.minFreeHeapKb,
    required this.lastCmdLatencyMs,
    required this.lastUploadKbps,
    required this.btDeviceName,
    required this.lockScreenPopupEnabled,
    required this.savedWifis,
    this.otaInfo,
    this.lastSyncError,
  });

  final AudioSourceMode source;
  final PlaybackStatus status;
  final String? currentTrackId;
  final String? currentStationId;
  final String currentName;
  final String streamTitle;
  final String deviceError;
  final String codec;
  final int kbps;
  final int sampleRate;
  final int elapsedSec;
  final int totalSec;
  final int trackIndex;
  final int trackCount;
  final int volume;
  final bool isMuted;
  final int batteryPct;
  final int batteryMv;
  final int batteryWarn;
  final bool batteryLow;
  final bool sdOk;
  final bool pcfOk;
  final bool wifiConnected;
  final bool deviceReachable;
  final String wifiSsid;
  final String deviceIp;
  final String espIp;
  final bool isDemoMode;
  final int freeHeapKb;
  final int minFreeHeapKb;
  final int lastCmdLatencyMs;
  final int lastUploadKbps;
  final String btDeviceName;
  final bool lockScreenPopupEnabled;
  final List<String> savedWifis;
  final OtaInfo? otaInfo;
  final String? lastSyncError;

  factory SpeakerState.initial() {
    return const SpeakerState(
      source: AudioSourceMode.sd,
      status: PlaybackStatus.stopped,
      currentTrackId: null,
      currentStationId: null,
      currentName: '',
      streamTitle: '',
      deviceError: '',
      codec: '',
      kbps: 0,
      sampleRate: 0,
      elapsedSec: 0,
      totalSec: 0,
      trackIndex: 0,
      trackCount: 0,
      volume: 60,
      isMuted: false,
      batteryPct: -1,
      batteryMv: 0,
      batteryWarn: 0,
      batteryLow: false,
      sdOk: true,
      pcfOk: true,
      wifiConnected: false,
      deviceReachable: false,
      wifiSsid: '',
      deviceIp: '192.168.4.1',
      espIp: '192.168.4.1',
      isDemoMode: false,
      freeHeapKb: 0,
      minFreeHeapKb: 0,
      lastCmdLatencyMs: 0,
      lastUploadKbps: 0,
      btDeviceName: 'MH-M28',
      lockScreenPopupEnabled: true,
      savedWifis: [],
      otaInfo: null,
      lastSyncError: null,
    );
  }

  SpeakerState copyWith({
    AudioSourceMode? source,
    PlaybackStatus? status,
    String? currentTrackId,
    String? currentStationId,
    String? currentName,
    String? streamTitle,
    String? deviceError,
    String? codec,
    int? kbps,
    int? sampleRate,
    int? elapsedSec,
    int? totalSec,
    int? trackIndex,
    int? trackCount,
    int? volume,
    bool? isMuted,
    int? batteryPct,
    int? batteryMv,
    int? batteryWarn,
    bool? batteryLow,
    bool? sdOk,
    bool? pcfOk,
    bool? wifiConnected,
    bool? deviceReachable,
    String? wifiSsid,
    String? deviceIp,
    String? espIp,
    bool? isDemoMode,
    int? freeHeapKb,
    int? minFreeHeapKb,
    int? lastCmdLatencyMs,
    int? lastUploadKbps,
    String? btDeviceName,
    bool? lockScreenPopupEnabled,
    List<String>? savedWifis,
    OtaInfo? otaInfo,
    bool clearOtaInfo = false,
    String? lastSyncError,
    bool clearSyncError = false,
  }) {
    return SpeakerState(
      source: source ?? this.source,
      status: status ?? this.status,
      currentTrackId: currentTrackId ?? this.currentTrackId,
      currentStationId: currentStationId ?? this.currentStationId,
      currentName: currentName ?? this.currentName,
      streamTitle: streamTitle ?? this.streamTitle,
      deviceError: deviceError ?? this.deviceError,
      codec: codec ?? this.codec,
      kbps: kbps ?? this.kbps,
      sampleRate: sampleRate ?? this.sampleRate,
      elapsedSec: elapsedSec ?? this.elapsedSec,
      totalSec: totalSec ?? this.totalSec,
      trackIndex: trackIndex ?? this.trackIndex,
      trackCount: trackCount ?? this.trackCount,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
      batteryPct: batteryPct ?? this.batteryPct,
      batteryMv: batteryMv ?? this.batteryMv,
      batteryWarn: batteryWarn ?? this.batteryWarn,
      batteryLow: batteryLow ?? this.batteryLow,
      sdOk: sdOk ?? this.sdOk,
      pcfOk: pcfOk ?? this.pcfOk,
      wifiConnected: wifiConnected ?? this.wifiConnected,
      deviceReachable: deviceReachable ?? this.deviceReachable,
      wifiSsid: wifiSsid ?? this.wifiSsid,
      deviceIp: deviceIp ?? this.deviceIp,
      espIp: espIp ?? this.espIp,
      isDemoMode: isDemoMode ?? this.isDemoMode,
      freeHeapKb: freeHeapKb ?? this.freeHeapKb,
      minFreeHeapKb: minFreeHeapKb ?? this.minFreeHeapKb,
      lastCmdLatencyMs: lastCmdLatencyMs ?? this.lastCmdLatencyMs,
      lastUploadKbps: lastUploadKbps ?? this.lastUploadKbps,
      btDeviceName: btDeviceName ?? this.btDeviceName,
      lockScreenPopupEnabled:
          lockScreenPopupEnabled ?? this.lockScreenPopupEnabled,
      savedWifis: savedWifis ?? this.savedWifis,
      otaInfo: clearOtaInfo ? null : (otaInfo ?? this.otaInfo),
      lastSyncError:
          clearSyncError ? null : (lastSyncError ?? this.lastSyncError),
    );
  }
}
