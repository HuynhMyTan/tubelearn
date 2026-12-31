import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'app.dart';
import 'core/constants.dart';
import 'core/providers.dart';
import 'data/prefs_repository.dart';
import 'data/youtube_service.dart';
import 'player/tube_audio_handler.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Loads libmpv; must be called before any Player is created.
  MediaKit.ensureInitialized();

  final prefs = await PrefsRepository.open();
  final youtube = YoutubeService();

  // audio_service wires the handler to the Android foreground service /
  // media session and the iOS remote command center + Now Playing info.
  final handler = await AudioService.init<TubeAudioHandler>(
    builder: () => TubeAudioHandler(youtube: youtube, prefs: prefs),
    config: const AudioServiceConfig(
      androidNotificationChannelId: AppConstants.notificationChannelId,
      androidNotificationChannelName: AppConstants.notificationChannelName,
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
    ),
  );

  runApp(
    ProviderScope(
      // Don't auto-retry failed providers: errors are shown with a manual Retry button.
      retry: (retryCount, error) => null,
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        youtubeServiceProvider.overrideWithValue(youtube),
        audioHandlerProvider.overrideWithValue(handler),
      ],
      child: const App(),
    ),
  );
}
