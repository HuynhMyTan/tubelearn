import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../data/models/video_item.dart';
import '../player/player_screen.dart';

/// Plays a single standalone video/song with NO auto-populated queue, so
/// playback continues naturally via YouTube-style Autoplay from Recommended
/// videos/songs unless the user explicitly taps `+ Queue`.
void playSingleVideo(
  BuildContext context,
  WidgetRef ref,
  VideoItem video, {
  bool? audioOnly,
}) {
  final handler = ref.read(audioHandlerProvider);
  final navigator = Navigator.of(context);
  final sameVideo = !handler.hasError &&
      handler.activePlaylistName == null &&
      handler.mediaItem.value?.id == video.id;

  if (!sameVideo) {
    unawaited(handler.playSingle(video, audioOnly: audioOnly));
  } else if (audioOnly != null) {
    unawaited(handler.setAudioOnly(audioOnly));
  }
  unawaited(navigator.push(_buildPlayerRoute()));
}

/// Starts playing `items[index]` (with the whole list as the queue) and opens
/// the player. When [playlistName] is provided, the player locks strictly to
/// that playlist's items.
void playFromList(
  BuildContext context,
  WidgetRef ref,
  List<VideoItem> items,
  int index, {
  bool shuffle = false,
  bool? audioOnly,
  String? playlistName,
}) {
  if (items.isEmpty) return;
  final handler = ref.read(audioHandlerProvider);
  final navigator = Navigator.of(context);
  final safeIndex = index.clamp(0, items.length - 1);
  final sameVideo = !shuffle &&
      !handler.hasError &&
      playlistName == handler.activePlaylistName &&
      handler.mediaItem.value?.id == items[safeIndex].id;

  if (!sameVideo) {
    unawaited(
      handler.playVideos(
        items,
        safeIndex,
        shuffle: shuffle,
        audioOnly: audioOnly,
        playlistName: playlistName,
      ),
    );
  } else if (audioOnly != null) {
    unawaited(handler.setAudioOnly(audioOnly));
  }
  unawaited(navigator.push(_buildPlayerRoute()));
}

void openPlayer(BuildContext context) {
  unawaited(Navigator.of(context).push(_buildPlayerRoute()));
}

PageRoute<void> _buildPlayerRoute() {
  return PageRouteBuilder<void>(
    transitionDuration: const Duration(milliseconds: 240),
    reverseTransitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (context, animation, secondaryAnimation) => const PlayerScreen(),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 1),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}

void playNextVideo(BuildContext context, WidgetRef ref, VideoItem video) {
  unawaited(ref.read(audioHandlerProvider).playNext(video));
  _showSnack(context, 'Playing next: ${video.title}');
}

void enqueueVideo(BuildContext context, WidgetRef ref, VideoItem video) {
  unawaited(ref.read(audioHandlerProvider).enqueue(video));
  _showSnack(context, 'Added to queue: ${video.title}');
}

Future<void> toggleLikeVideo(
  BuildContext context,
  WidgetRef ref,
  VideoItem video,
) async {
  final saved = await ref.read(likedVideosProvider.notifier).toggle(video);
  if (!context.mounted) return;
  _showSnack(context, saved ? 'Saved to Liked' : 'Removed from Liked');
}

void _showSnack(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message, maxLines: 1, overflow: TextOverflow.ellipsis),
        duration: const Duration(seconds: 2),
      ),
    );
}
