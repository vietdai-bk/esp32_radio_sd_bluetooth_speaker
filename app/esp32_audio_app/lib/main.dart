import 'package:esp32_audio_app/screens/main_shell_screen.dart';
import 'package:esp32_audio_app/services/media_notification_service.dart';
import 'package:esp32_audio_app/state/speaker_controller.dart';
import 'package:esp32_audio_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final mediaHandler = await initMediaServiceSafely();

  runApp(
    Esp32AudioApp(mediaHandler: mediaHandler),
  );
}

class Esp32AudioApp extends StatelessWidget {
  const Esp32AudioApp({
    super.key,
    required this.mediaHandler,
    this.controller,
  });

  final SpeakerMediaHandler mediaHandler;
  final SpeakerController? controller;

  @override
  Widget build(BuildContext context) {
    final app = MaterialApp(
      title: 'Hydros Speaker',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: const MainShellScreen(),
    );

    if (controller != null) {
      return ChangeNotifierProvider<SpeakerController>.value(
        value: controller!,
        child: app,
      );
    }

    return ChangeNotifierProvider<SpeakerController>(
      create: (_) => SpeakerController(mediaHandler: mediaHandler)..initialize(),
      child: app,
    );
  }
}
