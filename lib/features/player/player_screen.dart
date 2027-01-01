import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/constants.dart';
import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../data/models/stream_models.dart';
import '../../data/models/video_item.dart';
import '../../player/tube_audio_handler.dart';
import '../../widgets/hmt_logo.dart';
import 'open_player.dart';

/// Dual-mode YouTube Watch + YouTube Music player screen.
///
/// Users can switch smoothly between **Video** (16:9 YouTube player with custom
/// tap/double-tap controls & landscape fullscreen) and **Audio** (YouTube Music
/// album-art view with video track disabled to save battery).
class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  bool _controlsVisible = true;
  bool _fullscreen = false;
  String? _seekFeedback;
  bool _seekFeedbackRight = true;
  Timer? _hideControlsTimer;
  Timer? _seekFeedbackTimer;

  @override
  void initState() {
    super.initState();
    _scheduleControlsHide();
  }

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    _seekFeedbackTimer?.cancel();
    if (_fullscreen) {
      unawaited(_restoreSystemChrome());
    }
    super.dispose();
  }

  void _scheduleControlsHide() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _controlsVisible) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleControlsHide();
  }

  void _handleDoubleTapSeek(bool forward) {
    final handler = ref.read(audioHandlerProvider);
    unawaited(
      handler.seekBy(
        forward ? const Duration(seconds: 10) : const Duration(seconds: -10),
      ),
    );
    _seekFeedbackTimer?.cancel();
    setState(() {
      _seekFeedbackRight = forward;
      _seekFeedback = forward ? '+10s' : '-10s';
    });
    _seekFeedbackTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _seekFeedback = null);
    });
  }

  Future<void> _setFullscreen(bool enter) async {
    if (_fullscreen == enter) return;
    setState(() {
      _fullscreen = enter;
      _controlsVisible = true;
    });
    if (enter) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      _scheduleControlsHide();
    } else {
      await _restoreSystemChrome();
    }
  }

  Future<void> _restoreSystemChrome() async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final handler = ref.watch(audioHandlerProvider);
    final item = ref.watch(mediaItemProvider).value;
    final state = ref.watch(playbackStateProvider).value;
    final queue = ref.watch(queueProvider).value ?? const <MediaItem>[];
    final quality = ref.watch(qualityProvider).value ?? QualityInfo.empty;
    final audioOnly = ref.watch(audioOnlyProvider).value ?? false;
    final repeatMode = ref.watch(repeatModeProvider).value ?? PlaybackRepeatMode.off;
    final speed = ref.watch(speedProvider).value ?? 1.0;
    final likedList = ref.watch(likedVideosProvider);
    final isLiked = item != null && likedList.any((v) => v.id == item.id);

    final processing = state?.processingState;
    final busy = processing == AudioProcessingState.loading ||
        processing == AudioProcessingState.buffering;
    final error =
        processing == AudioProcessingState.error ? state?.errorMessage : null;
    final playing = state?.playing ?? false;
    final currentIndex = state?.queueIndex;

    if (_fullscreen && !audioOnly) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) unawaited(_setFullscreen(false));
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: _buildVideoSurface(
              handler: handler,
              playing: playing,
              busy: busy,
              error: error,
              quality: quality,
              isFullscreen: true,
            ),
          ),
        ),
      );
    }

    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Minimize',
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        centerTitle: true,
        title: _ModeTogglePill(
          audioOnly: audioOnly,
          onChanged: (toAudio) => unawaited(handler.setAudioOnly(toAudio)),
        ),
        actions: [
          if (quality.heights.isNotEmpty)
            IconButton(
              tooltip: 'Video quality',
              icon: const Icon(Icons.tune_rounded),
              onPressed: () => _showQualitySheet(context, handler, quality),
            ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          if (audioOnly)
            SliverToBoxAdapter(
              child: _MusicNowPlayingSection(
                item: item,
                handler: handler,
                playing: playing,
                busy: busy,
                error: error,
                isLiked: isLiked,
                repeatMode: repeatMode,
                onToggleLike: item == null
                    ? null
                    : () => unawaited(
                          toggleLikeVideo(
                            context,
                            ref,
                            VideoItem.fromMediaItem(item),
                          ),
                        ),
              ),
            )
          else ...[
            SliverToBoxAdapter(
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: _buildVideoSurface(
                  handler: handler,
                  playing: playing,
                  busy: busy,
                  error: error,
                  quality: quality,
                  isFullscreen: false,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item?.title ?? '',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        ChannelAvatar(channel: item?.artist ?? '', radius: 16),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            item?.artist ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (quality.selected != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${quality.selected}p',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],

          // --- Scrollable YouTube-style Action Pills ---
          SliverToBoxAdapter(
            child: _ActionPillRow(
              isLiked: isLiked,
              audioOnly: audioOnly,
              quality: quality,
              speed: speed,
              repeatMode: repeatMode,
              onToggleLike: item == null
                  ? null
                  : () => unawaited(
                        toggleLikeVideo(
                          context,
                          ref,
                          VideoItem.fromMediaItem(item),
                        ),
                      ),
              onToggleAudioOnly: () =>
                  unawaited(handler.setAudioOnly(!audioOnly)),
              onPickQuality: quality.heights.isEmpty
                  ? null
                  : () => _showQualitySheet(context, handler, quality),
              onPickSpeed: () => _showSpeedSheet(context, handler, speed),
              onCycleRepeat: handler.cyclePlaybackRepeatMode,
              onShuffle: queue.length > 2 ? handler.shuffleUpcoming : null,
            ),
          ),

          // --- Up Next / Queue ---
          if (queue.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
                child: Row(
                  children: [
                    Text(
                      'Up next',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '(${queue.length})',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Repeat mode',
                      icon: Icon(
                        repeatMode == PlaybackRepeatMode.one
                            ? Icons.repeat_one_rounded
                            : Icons.repeat_rounded,
                        size: 20,
                        color: repeatMode == PlaybackRepeatMode.off
                            ? theme.colorScheme.onSurfaceVariant
                            : YtColors.red,
                      ),
                      onPressed: handler.cyclePlaybackRepeatMode,
                    ),
                    IconButton(
                      tooltip: 'Shuffle queue',
                      icon: Icon(
                        Icons.shuffle_rounded,
                        size: 20,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      onPressed: queue.length > 2 ? handler.shuffleUpcoming : null,
                    ),
                  ],
                ),
              ),
            ),
            SliverReorderableList(
              itemCount: queue.length,
              onReorderItem: handler.moveQueueItem,
              itemBuilder: (context, i) {
                final q = queue[i];
                final isCurrent = i == currentIndex;
                return Material(
                  key: ObjectKey(q),
                  color: isCurrent
                      ? theme.colorScheme.surfaceContainerHigh
                      : Colors.transparent,
                  child: ListTile(
                    contentPadding: const EdgeInsets.fromLTRB(14, 2, 6, 2),
                    leading: SizedBox(
                      width: 84,
                      height: 47,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (q.artUri == null)
                              ColoredBox(
                                color: theme.colorScheme.surfaceContainerHighest,
                              )
                            else
                              CachedNetworkImage(
                                imageUrl: q.artUri.toString(),
                                fit: BoxFit.cover,
                                errorWidget: (context, url, error) => ColoredBox(
                                  color: theme.colorScheme.surfaceContainerHighest,
                                ),
                              ),
                            if (isCurrent)
                              const ColoredBox(
                                color: Color(0x99000000),
                                child: Center(
                                  child: Icon(
                                    Icons.equalizer_rounded,
                                    color: YtColors.red,
                                    size: 22,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    title: Text(
                      q.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                    subtitle: Text(
                      q.artist ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Remove from queue',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => handler.removeQueueItemAt(i),
                        ),
                        ReorderableDragStartListener(
                          index: i,
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.drag_handle_rounded, size: 20),
                          ),
                        ),
                      ],
                    ),
                    onTap: () => handler.skipToQueueItem(i),
                  ),
                );
              },
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 28)),
        ],
      ),
    );
  }

  Widget _buildVideoSurface({
    required TubeAudioHandler handler,
    required bool playing,
    required bool busy,
    required String? error,
    required QualityInfo quality,
    required bool isFullscreen,
  }) {
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Video(
            controller: handler.videoController,
            controls: NoVideoControls,
            // Audio must keep going when the app is backgrounded.
            pauseUponEnteringBackgroundMode: false,
          ),
          // Gesture layer: single tap toggles controls, double-tap left/right seeks ±10s.
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _toggleControls,
                  onDoubleTap: () => _handleDoubleTapSeek(false),
                ),
              ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _toggleControls,
                  onDoubleTap: () => _handleDoubleTapSeek(true),
                ),
              ),
            ],
          ),
          if (_seekFeedback != null)
            Align(
              alignment:
                  _seekFeedbackRight ? Alignment.centerRight : Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xAA000000),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _seekFeedbackRight
                            ? Icons.fast_forward_rounded
                            : Icons.fast_rewind_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _seekFeedback!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_controlsVisible && error == null)
            _VideoOverlayControls(
              handler: handler,
              playing: playing,
              busy: busy,
              quality: quality,
              isFullscreen: isFullscreen,
              onInteraction: _scheduleControlsHide,
              onToggleFullscreen: () => unawaited(_setFullscreen(!isFullscreen)),
              onPickQuality: quality.heights.isEmpty
                  ? null
                  : () => _showQualitySheet(context, handler, quality),
            ),
          if (busy && !_controlsVisible && error == null)
            const Center(
              child: CircularProgressIndicator(color: YtColors.red),
            ),
          if (error != null)
            _PlaybackError(message: error, onRetry: () => handler.play()),
        ],
      ),
    );
  }

  void _showQualitySheet(
    BuildContext context,
    TubeAudioHandler handler,
    QualityInfo quality,
  ) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text(
                  'Video quality',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              for (final height in quality.heights)
                ListTile(
                  title: Text('${height}p'),
                  trailing: height == quality.selected
                      ? const Icon(Icons.check, color: YtColors.red)
                      : null,
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(handler.setQuality(height));
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  void _showSpeedSheet(
    BuildContext context,
    TubeAudioHandler handler,
    double currentSpeed,
  ) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text(
                  'Playback speed',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              for (final s in AppConstants.playbackSpeeds)
                ListTile(
                  title: Text(s == 1.0 ? 'Normal (1x)' : '${s}x'),
                  trailing: (currentSpeed - s).abs() < 0.01
                      ? const Icon(Icons.check, color: YtColors.red)
                      : null,
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(handler.setSpeed(s));
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Top pill switcher mimicking YouTube Music's "Video | Audio" toggle.
class _ModeTogglePill extends StatelessWidget {
  const _ModeTogglePill({required this.audioOnly, required this.onChanged});

  final bool audioOnly;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final containerBg = isDark ? YtColors.darkChip : YtColors.lightChip;
    final activeBg = isDark ? const Color(0xFF3F3F3F) : Colors.white;

    Widget segment(String label, IconData icon, bool selected, VoidCallback onTap) {
      return GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? activeBg : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? theme.colorScheme.onSurface
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: containerBg,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          segment('Video', Icons.smart_display_rounded, !audioOnly, () {
            if (audioOnly) onChanged(false);
          }),
          segment('Audio', Icons.headphones_rounded, audioOnly, () {
            if (!audioOnly) onChanged(true);
          }),
        ],
      ),
    );
  }
}

/// Custom YouTube-style overlay rendered over the 16:9 video surface.
class _VideoOverlayControls extends StatelessWidget {
  const _VideoOverlayControls({
    required this.handler,
    required this.playing,
    required this.busy,
    required this.quality,
    required this.isFullscreen,
    required this.onInteraction,
    required this.onToggleFullscreen,
    this.onPickQuality,
  });

  final TubeAudioHandler handler;
  final bool playing;
  final bool busy;
  final QualityInfo quality;
  final bool isFullscreen;
  final VoidCallback onInteraction;
  final VoidCallback onToggleFullscreen;
  final VoidCallback? onPickQuality;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0x99000000),
            Color(0x44000000),
            Color(0xB3000000),
          ],
        ),
      ),
      child: Stack(
        children: [
          if (isFullscreen)
            Positioned(
              top: 8,
              left: 8,
              child: IconButton(
                tooltip: 'Exit fullscreen',
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: onToggleFullscreen,
              ),
            ),
          if (onPickQuality != null)
            Positioned(
              top: 8,
              right: 8,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: const Color(0x66000000),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  minimumSize: Size.zero,
                ),
                icon: const Icon(Icons.hd_outlined, size: 16),
                label: Text(
                  quality.selected == null ? 'Auto' : '${quality.selected}p',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                onPressed: () {
                  onInteraction();
                  onPickQuality?.call();
                },
              ),
            ),
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  iconSize: 34,
                  color: Colors.white,
                  icon: const Icon(Icons.skip_previous_rounded),
                  onPressed: () {
                    onInteraction();
                    unawaited(handler.skipToPrevious());
                  },
                ),
                const SizedBox(width: 20),
                if (busy)
                  const SizedBox(
                    width: 48,
                    height: 48,
                    child: CircularProgressIndicator(color: Colors.white),
                  )
                else
                  Container(
                    decoration: const BoxDecoration(
                      color: Color(0x88000000),
                      shape: BoxShape.circle,
                    ),
                    child: IconButton(
                      iconSize: 44,
                      color: Colors.white,
                      icon: Icon(
                        playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      ),
                      onPressed: () {
                        onInteraction();
                        unawaited(playing ? handler.pause() : handler.play());
                      },
                    ),
                  ),
                const SizedBox(width: 20),
                IconButton(
                  iconSize: 34,
                  color: Colors.white,
                  icon: const Icon(Icons.skip_next_rounded),
                  onPressed: () {
                    onInteraction();
                    unawaited(handler.skipToNext());
                  },
                ),
              ],
            ),
          ),
          Positioned(
            left: 12,
            right: 4,
            bottom: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const _VideoTimestamp(),
                    const Spacer(),
                    IconButton(
                      tooltip: isFullscreen ? 'Exit fullscreen' : 'Fullscreen',
                      icon: Icon(
                        isFullscreen
                            ? Icons.fullscreen_exit_rounded
                            : Icons.fullscreen_rounded,
                        color: Colors.white,
                      ),
                      onPressed: onToggleFullscreen,
                    ),
                  ],
                ),
                const _SeekBar(compactOverlay: true),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _VideoTimestamp extends ConsumerWidget {
  const _VideoTimestamp();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final duration = ref.watch(durationProvider).value ?? Duration.zero;
    return Text(
      '${formatDuration(position)} / ${formatDuration(duration)}',
      style: const TextStyle(
        color: Colors.white,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

/// YouTube Music-style "Audio" mode hero artwork, metadata, seek bar, and full
/// music transport controls.
class _MusicNowPlayingSection extends StatelessWidget {
  const _MusicNowPlayingSection({
    required this.item,
    required this.handler,
    required this.playing,
    required this.busy,
    required this.error,
    required this.isLiked,
    required this.repeatMode,
    this.onToggleLike,
  });

  final MediaItem? item;
  final TubeAudioHandler handler;
  final bool playing;
  final bool busy;
  final String? error;
  final bool isLiked;
  final PlaybackRepeatMode repeatMode;
  final VoidCallback? onToggleLike;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Column(
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: AspectRatio(
              aspectRatio: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: const <BoxShadow>[
                    BoxShadow(
                      color: Color(0x55000000),
                      blurRadius: 24,
                      offset: Offset(0, 12),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (item?.artUri == null)
                        ColoredBox(
                          color: theme.colorScheme.surfaceContainerHigh,
                          child: const Icon(Icons.music_note_rounded, size: 72),
                        )
                      else
                        CachedNetworkImage(
                          imageUrl: item!.artUri.toString(),
                          fit: BoxFit.cover,
                          errorWidget: (context, url, error) => ColoredBox(
                            color: theme.colorScheme.surfaceContainerHigh,
                            child: const Icon(Icons.music_note_rounded, size: 72),
                          ),
                        ),
                      if (error != null)
                        _PlaybackError(
                          message: error!,
                          onRetry: () => handler.play(),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item?.title ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item?.artist ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: isLiked ? 'Remove from Liked' : 'Save to Liked',
                icon: Icon(
                  isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: isLiked ? YtColors.red : theme.colorScheme.onSurfaceVariant,
                  size: 26,
                ),
                onPressed: onToggleLike,
              ),
            ],
          ),
          const SizedBox(height: 10),
          const _SeekBar(compactOverlay: false),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: 'Shuffle',
                icon: const Icon(Icons.shuffle_rounded, size: 24),
                onPressed: handler.shuffleUpcoming,
              ),
              IconButton(
                iconSize: 38,
                icon: const Icon(Icons.skip_previous_rounded),
                onPressed: handler.skipToPrevious,
              ),
              SizedBox(
                width: 66,
                height: 66,
                child: Material(
                  color: isDark ? Colors.white : theme.colorScheme.onSurface,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: playing ? handler.pause : handler.play,
                    child: Center(
                      child: busy
                          ? SizedBox(
                              width: 26,
                              height: 26,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: isDark
                                    ? Colors.black
                                    : theme.colorScheme.surface,
                              ),
                            )
                          : Icon(
                              playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 40,
                              color: isDark
                                  ? Colors.black
                                  : theme.colorScheme.surface,
                            ),
                    ),
                  ),
                ),
              ),
              IconButton(
                iconSize: 38,
                icon: const Icon(Icons.skip_next_rounded),
                onPressed: handler.skipToNext,
              ),
              IconButton(
                tooltip: 'Repeat',
                icon: Icon(
                  repeatMode == PlaybackRepeatMode.one
                      ? Icons.repeat_one_rounded
                      : Icons.repeat_rounded,
                  size: 24,
                  color: repeatMode == PlaybackRepeatMode.off ? null : YtColors.red,
                ),
                onPressed: handler.cyclePlaybackRepeatMode,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActionPillRow extends StatelessWidget {
  const _ActionPillRow({
    required this.isLiked,
    required this.audioOnly,
    required this.quality,
    required this.speed,
    required this.repeatMode,
    required this.onToggleAudioOnly,
    required this.onPickSpeed,
    required this.onCycleRepeat,
    this.onToggleLike,
    this.onPickQuality,
    this.onShuffle,
  });

  final bool isLiked;
  final bool audioOnly;
  final QualityInfo quality;
  final double speed;
  final PlaybackRepeatMode repeatMode;
  final VoidCallback? onToggleLike;
  final VoidCallback onToggleAudioOnly;
  final VoidCallback? onPickQuality;
  final VoidCallback onPickSpeed;
  final VoidCallback onCycleRepeat;
  final VoidCallback? onShuffle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pillBg = theme.colorScheme.surfaceContainerHighest;

    Widget pill({
      required IconData icon,
      required String label,
      Color? iconColor,
      VoidCallback? onTap,
    }) {
      return Material(
        color: pillBg,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: onTap == null
                      ? theme.disabledColor
                      : (iconColor ?? theme.colorScheme.onSurface),
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: onTap == null
                        ? theme.disabledColor
                        : theme.colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final repeatLabel = switch (repeatMode) {
      PlaybackRepeatMode.off => 'Repeat',
      PlaybackRepeatMode.all => 'Repeat all',
      PlaybackRepeatMode.one => 'Repeat 1',
    };

    return SizedBox(
      height: 50,
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        scrollDirection: Axis.horizontal,
        children: [
          pill(
            icon: isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            label: isLiked ? 'Liked' : 'Like',
            iconColor: isLiked ? YtColors.red : null,
            onTap: onToggleLike,
          ),
          const SizedBox(width: 8),
          pill(
            icon: audioOnly
                ? Icons.smart_display_rounded
                : Icons.headphones_rounded,
            label: audioOnly ? 'Watch video' : 'Audio only',
            onTap: onToggleAudioOnly,
          ),
          const SizedBox(width: 8),
          pill(
            icon: Icons.hd_outlined,
            label: quality.selected == null ? 'Quality' : '${quality.selected}p',
            onTap: onPickQuality,
          ),
          const SizedBox(width: 8),
          pill(
            icon: Icons.speed_rounded,
            label: speed == 1.0 ? '1x' : '${speed}x',
            onTap: onPickSpeed,
          ),
          const SizedBox(width: 8),
          pill(
            icon: repeatMode == PlaybackRepeatMode.one
                ? Icons.repeat_one_rounded
                : Icons.repeat_rounded,
            label: repeatLabel,
            iconColor: repeatMode == PlaybackRepeatMode.off ? null : YtColors.red,
            onTap: onCycleRepeat,
          ),
          if (onShuffle != null) ...[
            const SizedBox(width: 8),
            pill(
              icon: Icons.shuffle_rounded,
              label: 'Shuffle',
              onTap: onShuffle,
            ),
          ],
        ],
      ),
    );
  }
}

class _PlaybackError extends StatelessWidget {
  const _PlaybackError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xCC000000),
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            message,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white),
          ),
          const SizedBox(height: 10),
          FilledButton.tonal(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

class _SeekBar extends ConsumerStatefulWidget {
  const _SeekBar({required this.compactOverlay});

  final bool compactOverlay;

  @override
  ConsumerState<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends ConsumerState<_SeekBar> {
  double? _dragMs;

  @override
  Widget build(BuildContext context) {
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final duration = ref.watch(durationProvider).value ?? Duration.zero;
    final maxMs = duration.inMilliseconds.toDouble();
    final hasDuration = maxMs > 0;
    final shownMs = (_dragMs ?? position.inMilliseconds.toDouble())
        .clamp(0.0, hasDuration ? maxMs : 1.0)
        .toDouble();

    final slider = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: widget.compactOverlay ? 2.5 : 3.5,
        thumbShape: RoundSliderThumbShape(
          enabledThumbRadius: widget.compactOverlay ? 5.5 : 6.5,
        ),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
      ),
      child: Slider(
        value: shownMs,
        max: hasDuration ? maxMs : 1.0,
        onChanged: hasDuration ? (v) => setState(() => _dragMs = v) : null,
        onChangeEnd: (v) {
          unawaited(
            ref
                .read(audioHandlerProvider)
                .seek(Duration(milliseconds: v.round())),
          );
          setState(() => _dragMs = null);
        },
      ),
    );

    if (widget.compactOverlay) {
      return SizedBox(height: 22, child: slider);
    }

    final textStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontSize: 12,
        );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        slider,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatDuration(Duration(milliseconds: shownMs.round())),
                style: textStyle,
              ),
              Text(formatDuration(duration), style: textStyle),
            ],
          ),
        ),
      ],
    );
  }
}
