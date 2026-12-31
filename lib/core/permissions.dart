import 'dart:io' show Platform;

import 'package:permission_handler/permission_handler.dart';

/// Android 13+ needs the POST_NOTIFICATIONS runtime permission for the media
/// notification. Other platforms need nothing here (iOS shows lock-screen
/// controls without a permission prompt).
Future<void> ensureNotificationPermission() async {
  if (!Platform.isAndroid) return;
  try {
    final status = await Permission.notification.status;
    if (status.isDenied) {
      await Permission.notification.request();
    }
  } catch (_) {
    // Not fatal: playback works, only the notification may be hidden.
  }
}
