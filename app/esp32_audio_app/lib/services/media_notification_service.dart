import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:flutter/foundation.dart';

/// Handles the OS Lock-Screen / Notification-Shade Media Pop-up
/// so users can control Play/Pause/Prev/Next on the ESP32-C3 speaker
/// even when the phone screen is turned off.
class SpeakerMediaHandler extends BaseAudioHandler {
  VoidCallback? onPlayRequested;
  VoidCallback? onPauseRequested;
  VoidCallback? onNextRequested;
  VoidCallback? onPreviousRequested;
  VoidCallback? onStopRequested;

  bool _isAttachedToSystem = false;

  void markAttached() {
    _isAttachedToSystem = true;
  }

  @override
  Future<void> play() async {
    onPlayRequested?.call();
  }

  @override
  Future<void> pause() async {
    onPauseRequested?.call();
  }

  @override
  Future<void> skipToNext() async {
    onNextRequested?.call();
  }

  @override
  Future<void> skipToPrevious() async {
    onPreviousRequested?.call();
  }

  @override
  Future<void> stop() async {
    onStopRequested?.call();
    await super.stop();
  }

  void syncFromSpeaker(
    SpeakerState state, {
    required String title,
    required String subtitle,
  }) {
    if (!_isAttachedToSystem) return;

    final shouldShow = state.lockScreenPopupEnabled &&
        state.source != AudioSourceMode.bluetooth &&
        state.status != PlaybackStatus.stopped &&
        state.status != PlaybackStatus.uploading;

    if (!shouldShow) {
      playbackState.add(
        PlaybackState(
          controls: const [],
          processingState: AudioProcessingState.idle,
          playing: false,
        ),
      );
      return;
    }

    final isPlaying = state.status == PlaybackStatus.playing;
    final isBuffering = state.status == PlaybackStatus.buffering ||
        state.status == PlaybackStatus.connecting;

    mediaItem.add(
      MediaItem(
        id: '${state.source.apiValue}:${state.currentTrackId ?? state.currentStationId ?? state.currentName}',
        album: 'Hydros Speaker • ${state.source.label}',
        title: title,
        artist: '$subtitle • Âm lượng ${state.isMuted ? 0 : state.volume}%',
        displayTitle: title,
        displaySubtitle: subtitle,
        duration: state.totalSec > 0 ? Duration(seconds: state.totalSec) : null,
        extras: {
          'source': state.source.shortBadge,
          'volume': state.volume,
          'espIp': state.espIp,
        },
      ),
    );

    final controls = <MediaControl>[
      MediaControl.skipToPrevious,
      isPlaying ? MediaControl.pause : MediaControl.play,
      MediaControl.skipToNext,
      MediaControl.stop,
    ];

    playbackState.add(
      PlaybackState(
        controls: controls,
        systemActions: const {
          MediaAction.playPause,
          MediaAction.skipToNext,
          MediaAction.skipToPrevious,
          MediaAction.stop,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: isBuffering
            ? AudioProcessingState.buffering
            : AudioProcessingState.ready,
        playing: isPlaying,
        updatePosition: Duration(seconds: state.elapsedSec),
        speed: isPlaying ? 1.0 : 0.0,
      ),
    );
  }
}

Future<SpeakerMediaHandler> initMediaServiceSafely() async {
  final fallback = SpeakerMediaHandler();
  try {
    final handler = await AudioService.init<SpeakerMediaHandler>(
      builder: () => SpeakerMediaHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.esp32audio.speaker.channel',
        androidNotificationChannelName: 'Điều khiển Hydros Speaker',
        androidNotificationChannelDescription:
            'Hiển thị pop-up điều khiển phát nhạc trên màn hình khóa khi loa đang phát.',
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: false,
      ),
    );
    handler.markAttached();
    return handler;
  } catch (e) {
    debugPrint('AudioService init skipped/unavailable on this target: $e');
    return fallback;
  }
}
