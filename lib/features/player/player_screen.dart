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
import '../../data/models/download_item.dart';
import '../../data/models/stream_models.dart';
import '../../data/models/video_details.dart';
import '../../data/models/video_item.dart';
import '../../player/tube_audio_handler.dart';
import '../../widgets/hmt_logo.dart';
import '../../widgets/save_to_playlist_sheet.dart';
import '../../widgets/video_card.dart';
import '../../widgets/video_tile.dart';
import 'open_player.dart';

/// Authentic YouTube Watch + YouTube Music player screen.
///
/// * **Video mode:** pinned edge-to-edge 16:9 player at top with single-tap
///   controls, double-tap ±10s seek, long-press 2x speed, left/right vertical
///   swipe for brightness/volume, description sheet, comments sheet, strict
///   Playlist panel (when launched from a playlist), and Related Videos below.
/// * **Audio mode:** YouTube Music full album-art experience with video track
///   disabled to save battery & data.
class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  final GlobalKey _videoKey = GlobalKey();
  bool _controlsVisible = true;
  bool _fullscreen = false;
  bool _togglingFullscreen = false;
  bool _queueExpanded = false;

  // Double-tap seek feedback
  String? _seekFeedback;
  bool _seekFeedbackRight = true;

  // Long-press 2x speed hold
  bool _holding2x = false;
  double _speedBeforeHold = 1.0;

  // Interactive YouTube-style swipe-down to minimize
  double _dragDownOffset = 0.0;

  // SponsorBlock / Sleep timer toast notice
  String? _noticeBanner;
  StreamSubscription<String>? _noticeSub;

  Timer? _hideControlsTimer;
  Timer? _seekFeedbackTimer;
  Timer? _noticeTimer;

  @override
  void initState() {
    super.initState();
    _scheduleControlsHide();
    final handler = ref.read(audioHandlerProvider);
    _noticeSub = handler.noticeStream.listen((msg) {
      if (!mounted) return;
      _noticeTimer?.cancel();
      setState(() => _noticeBanner = msg);
      _noticeTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _noticeBanner = null);
      });
    });
  }

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    _seekFeedbackTimer?.cancel();
    _noticeTimer?.cancel();
    unawaited(_noticeSub?.cancel());
    if (_holding2x) {
      unawaited(ref.read(audioHandlerProvider).setSpeed(_speedBeforeHold));
    }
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
    final next = !_controlsVisible;
    setState(() => _controlsVisible = next);
    if (next) {
      _scheduleControlsHide();
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  void _hideControlsNow() {
    _hideControlsTimer?.cancel();
    if (_controlsVisible) {
      setState(() => _controlsVisible = false);
    }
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

  void _startHold2x() {
    if (_holding2x) return;
    final handler = ref.read(audioHandlerProvider);
    _speedBeforeHold = handler.player.state.rate;
    setState(() {
      _holding2x = true;
      _controlsVisible = false;
    });
    unawaited(handler.setSpeed(2.0));
  }

  void _endHold2x() {
    if (!_holding2x) return;
    setState(() => _holding2x = false);
    unawaited(ref.read(audioHandlerProvider).setSpeed(_speedBeforeHold));
  }

  void _handleSwipeDownUpdate(DragUpdateDetails details) {
    final next = (_dragDownOffset + details.delta.dy).clamp(0.0, 260.0);
    if (next != _dragDownOffset) {
      setState(() => _dragDownOffset = next);
    }
  }

  void _handleSwipeDownEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0.0;
    final shouldDismiss = _dragDownOffset >= 85.0 || velocity > 420.0;
    setState(() => _dragDownOffset = 0.0);
    if (!shouldDismiss) return;
    if (_fullscreen) {
      unawaited(_setFullscreen(false));
    } else {
      unawaited(Navigator.of(context).maybePop());
    }
  }

  void _handleSwipeDownCancel() {
    if (_dragDownOffset != 0.0) {
      setState(() => _dragDownOffset = 0.0);
    }
  }

  Future<void> _setFullscreen(bool enter) async {
    if (_fullscreen == enter || _togglingFullscreen) return;
    _togglingFullscreen = true;
    try {
      if (enter) {
        if (mounted) {
          setState(() {
            _fullscreen = true;
            _controlsVisible = true;
            _dragDownOffset = 0.0;
          });
        }
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
        await SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        _scheduleControlsHide();
      } else {
        await _restoreSystemChrome();
        if (mounted) {
          setState(() {
            _fullscreen = false;
            _controlsVisible = true;
            _dragDownOffset = 0.0;
          });
        }
        _scheduleControlsHide();
      }
    } finally {
      _togglingFullscreen = false;
    }
  }

  Future<void> _restoreSystemChrome() async {
    await SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
      DeviceOrientation.portraitUp,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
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
    final volume = ref.watch(volumeProvider).value ?? handler.volume;
    final activePlaylist = ref.watch(activePlaylistProvider).value;
    final hasUserQueue = ref.watch(hasUserQueueProvider).value ?? false;
    final sleepTimer = ref.watch(sleepTimerProvider).value ?? SleepTimerStatus.off;
    final inPip = ref.watch(inPipProvider).value ?? false;
    final likedList = ref.watch(likedVideosProvider);
    final downloads = ref.watch(downloadsProvider).value ?? const <DownloadItem>[];
    final dlProgressMap =
        ref.watch(downloadProgressProvider).value ?? const <String, double>{};

    final videoId = item?.id;
    final detailsAsync =
        videoId == null ? null : ref.watch(videoDetailsProvider(videoId));
    final details = detailsAsync?.value;

    final isLiked = videoId != null && likedList.any((v) => v.id == videoId);
    final isDownloaded = videoId != null && downloads.any((d) => d.video.id == videoId);
    final downloadProgress = videoId == null ? null : dlProgressMap[videoId];

    final processing = state?.processingState;
    final busy = processing == AudioProcessingState.loading ||
        processing == AudioProcessingState.buffering;
    final error =
        processing == AudioProcessingState.error ? state?.errorMessage : null;
    final playing = state?.playing ?? false;
    final currentIndex = state?.queueIndex;

    final currentVideo = details?.video ??
        (item == null ? null : VideoItem.fromMediaItem(item));

    // When Android OS shrinks the Activity into a floating PiP window, show
    // ONLY the pure edge-to-edge video surface without controls or chrome.
    if (inPip && !audioOnly) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Video(
            controller: handler.videoController,
            controls: NoVideoControls,
            pauseUponEnteringBackgroundMode: false,
          ),
        ),
      );
    }

    final theme = Theme.of(context);

    // --- Audio (YouTube Music) Mode ---
    if (audioOnly) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Minimize',
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          centerTitle: true,
          title: _ModeTogglePill(
            audioOnly: true,
            onChanged: (toAudio) => unawaited(handler.setAudioOnly(toAudio)),
          ),
          actions: [
            IconButton(
              tooltip: 'Sleep timer',
              icon: Icon(
                Icons.bedtime_outlined,
                color: sleepTimer.isActive ? YtColors.red : null,
              ),
              onPressed: () => _showSleepTimerSheet(context, handler, sleepTimer),
            ),
          ],
        ),
        body: Transform.translate(
          offset: Offset(0, _dragDownOffset),
          child: CustomScrollView(
            scrollCacheExtent: const ScrollCacheExtent.pixels(700),
            slivers: [
              if (_noticeBanner != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                    child: _NoticePill(text: _noticeBanner!),
                  ),
                ),
              SliverToBoxAdapter(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onVerticalDragUpdate: _handleSwipeDownUpdate,
                  onVerticalDragEnd: _handleSwipeDownEnd,
                  onVerticalDragCancel: _handleSwipeDownCancel,
                  child: _MusicNowPlayingSection(
                    item: item,
                    handler: handler,
                    playing: playing,
                    busy: busy,
                    error: error,
                    isLiked: isLiked,
                    repeatMode: repeatMode,
                    onToggleLike: currentVideo == null
                        ? null
                        : () => unawaited(toggleLikeVideo(context, ref, currentVideo)),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: _ActionPillRow(
                  isLiked: isLiked,
                  isDownloaded: isDownloaded,
                  downloadProgress: downloadProgress,
                  audioOnly: true,
                  quality: quality,
                  speed: speed,
                  volume: volume,
                  repeatMode: repeatMode,
                  sleepTimer: sleepTimer,
                  onToggleLike: currentVideo == null
                      ? null
                      : () => unawaited(toggleLikeVideo(context, ref, currentVideo)),
                  onSaveToPlaylist: currentVideo == null
                      ? null
                      : () => showSaveToPlaylistSheet(context, ref, currentVideo),
                  onDownload: currentVideo == null
                      ? null
                      : () => showDownloadSheet(context, ref, currentVideo),
                  onToggleAudioOnly: () => unawaited(handler.setAudioOnly(false)),
                  onPickVolume: () => _showVolumeSheet(context, handler),
                  onPickQuality: quality.heights.isEmpty
                      ? null
                      : () => _showQualitySheet(context, handler, quality),
                  onPickSpeed: () => _showSpeedSheet(context, handler, speed),
                  onPickSleepTimer: () =>
                      _showSleepTimerSheet(context, handler, sleepTimer),
                  onCycleRepeat: handler.cyclePlaybackRepeatMode,
                ),
              ),
            if (activePlaylist != null)
              ..._buildQueueSlivers(
                context: context,
                theme: theme,
                handler: handler,
                queue: queue,
                currentIndex: currentIndex,
                repeatMode: repeatMode,
                title: activePlaylist,
                isPlaylistMode: true,
              )
            else ...[
              if (hasUserQueue && queue.length > 1)
                ..._buildQueueSlivers(
                  context: context,
                  theme: theme,
                  handler: handler,
                  queue: queue,
                  currentIndex: currentIndex,
                  repeatMode: repeatMode,
                  title: 'Your queue',
                  isPlaylistMode: false,
                  onClearQueue: handler.clearUserQueue,
                ),
              ..._buildRelatedSlivers(
                context: context,
                theme: theme,
                videoId: videoId,
                detailsAsync: detailsAsync,
                likedList: likedList,
                audioMode: true,
                hasUserQueue: hasUserQueue && queue.length > 1,
              ),
            ],
              const SliverToBoxAdapter(child: SizedBox(height: 28)),
            ],
          ),
        ),
      );
    }

    // --- Authentic YouTube Watch Mode (Pinned 16:9 video right at top!) ---
    final metaLine = <String>[
      if (details != null && details.video.viewCount > 0)
        formatViews(details.video.viewCount),
      if (details?.video.publishedText != null &&
          details!.video.publishedText!.isNotEmpty)
        details.video.publishedText!,
      if (isDownloaded) 'Offline ready',
    ].join(' • ');

    return PopScope(
      canPop: !_fullscreen,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _fullscreen) unawaited(_setFullscreen(false));
      },
      child: Scaffold(
        backgroundColor: _fullscreen ? Colors.black : null,
        body: Transform.translate(
          offset: Offset(0, _fullscreen ? 0.0 : _dragDownOffset),
          child: Column(
            children: [
              // Unified video container for BOTH normal & fullscreen mode so the
              // native iOS Video texture is reparented via GlobalKey and NEVER
              // destroyed/recreated (prevents fullscreen exit freeze!).
              if (_fullscreen)
                Expanded(
                  child: ColoredBox(
                    color: Colors.black,
                    child: SafeArea(
                      child: _buildVideoSurface(
                        handler: handler,
                        playing: playing,
                        busy: busy,
                        error: error,
                        quality: quality,
                        audioOnly: false,
                        volume: volume,
                        sleepTimer: sleepTimer,
                        isFullscreen: true,
                      ),
                    ),
                  ),
                )
              else
                ColoredBox(
                  color: Colors.black,
                  child: SafeArea(
                    bottom: false,
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: _buildVideoSurface(
                        handler: handler,
                        playing: playing,
                        busy: busy,
                        error: error,
                        quality: quality,
                        audioOnly: false,
                        volume: volume,
                        sleepTimer: sleepTimer,
                        isFullscreen: false,
                      ),
                    ),
                  ),
                ),

              // Scrollable YouTube Watch content underneath (hidden while fullscreen)
              if (!_fullscreen)
                Expanded(
                  child: CustomScrollView(
                    scrollCacheExtent: const ScrollCacheExtent.pixels(700),
                    slivers: [
                // Title + expandable "...more" description trigger
                SliverToBoxAdapter(
                  child: InkWell(
                    onTap: () => _showDescriptionSheet(
                      context,
                      item,
                      details,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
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
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              if (metaLine.isNotEmpty)
                                Flexible(
                                  child: Text(
                                    metaLine,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ),
                              if (metaLine.isNotEmpty) const SizedBox(width: 6),
                              Text(
                                '...more',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // Channel row (just like YouTube mobile)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                    child: Row(
                      children: [
                        ChannelAvatar(channel: item?.artist ?? '', radius: 17),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            item?.artist ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            minimumSize: Size.zero,
                          ),
                          icon: const Icon(Icons.headphones_rounded, size: 16),
                          label: const Text(
                            'Audio',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: () => unawaited(handler.setAudioOnly(true)),
                        ),
                      ],
                    ),
                  ),
                ),

                // Action Pills Row
                SliverToBoxAdapter(
                  child: _ActionPillRow(
                    isLiked: isLiked,
                    isDownloaded: isDownloaded,
                    downloadProgress: downloadProgress,
                    audioOnly: false,
                    quality: quality,
                    speed: speed,
                    volume: volume,
                    repeatMode: repeatMode,
                    sleepTimer: sleepTimer,
                    onToggleLike: currentVideo == null
                        ? null
                        : () =>
                            unawaited(toggleLikeVideo(context, ref, currentVideo)),
                    onSaveToPlaylist: currentVideo == null
                        ? null
                        : () => showSaveToPlaylistSheet(context, ref, currentVideo),
                    onDownload: currentVideo == null
                        ? null
                        : () => showDownloadSheet(context, ref, currentVideo),
                    onEnterPip: () => unawaited(handler.enterPip()),
                    onToggleAudioOnly: () => unawaited(handler.setAudioOnly(true)),
                    onPickVolume: () => _showVolumeSheet(context, handler),
                    onPickQuality: quality.heights.isEmpty
                        ? null
                        : () => _showQualitySheet(context, handler, quality),
                    onPickSpeed: () => _showSpeedSheet(context, handler, speed),
                    onPickSleepTimer: () =>
                        _showSleepTimerSheet(context, handler, sleepTimer),
                    onCycleRepeat: handler.cyclePlaybackRepeatMode,
                  ),
                ),

                // YouTube-style Comments Preview Card
                SliverToBoxAdapter(
                  child: _CommentsPreviewCard(
                    detailsAsync: detailsAsync,
                    onTap: () {
                      if (details != null) {
                        _showCommentsSheet(context, details);
                      }
                    },
                  ),
                ),

                // Strict Playlist mode -> show ONLY this playlist's tracks!
                if (activePlaylist != null)
                  ..._buildQueueSlivers(
                    context: context,
                    theme: theme,
                    handler: handler,
                    queue: queue,
                    currentIndex: currentIndex,
                    repeatMode: repeatMode,
                    title: activePlaylist,
                    isPlaylistMode: true,
                  )
                else ...[
                  // Only show Queue when the user explicitly tapped "+ Queue" / "Play next"
                  if (hasUserQueue && queue.length > 1)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                        child: Material(
                          color: theme.colorScheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () =>
                                setState(() => _queueExpanded = !_queueExpanded),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.queue_music_rounded, size: 20),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Your queue • ${(currentIndex ?? 0) + 1}/${queue.length}',
                                      style: theme.textTheme.bodyMedium?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  Icon(
                                    _queueExpanded
                                        ? Icons.keyboard_arrow_up
                                        : Icons.keyboard_arrow_down,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_queueExpanded && hasUserQueue && queue.length > 1)
                    ..._buildQueueSlivers(
                      context: context,
                      theme: theme,
                      handler: handler,
                      queue: queue,
                      currentIndex: currentIndex,
                      repeatMode: repeatMode,
                      title: 'Your queue',
                      isPlaylistMode: false,
                      onClearQueue: () {
                        handler.clearUserQueue();
                        setState(() => _queueExpanded = false);
                      },
                    ),
                  ..._buildRelatedSlivers(
                    context: context,
                    theme: theme,
                    videoId: videoId,
                    detailsAsync: detailsAsync,
                    likedList: likedList,
                    audioMode: false,
                    hasUserQueue: hasUserQueue && queue.length > 1,
                  ),
                ],
                  const SliverToBoxAdapter(child: SizedBox(height: 28)),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }

  List<Widget> _buildQueueSlivers({
    required BuildContext context,
    required ThemeData theme,
    required TubeAudioHandler handler,
    required List<MediaItem> queue,
    required int? currentIndex,
    required PlaybackRepeatMode repeatMode,
    required String title,
    required bool isPlaylistMode,
    VoidCallback? onClearQueue,
  }) {
    if (queue.isEmpty) return const <Widget>[];
    final positionText =
        currentIndex != null ? '${currentIndex + 1} / ${queue.length}' : '${queue.length}';
    return <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
          child: Row(
            children: [
              if (isPlaylistMode) ...[
                const Icon(Icons.playlist_play_rounded, color: YtColors.red, size: 22),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    Text(
                      isPlaylistMode
                          ? 'Playlist • $positionText (only playing items in this list)'
                          : '$positionText in queue',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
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
              if (!isPlaylistMode && onClearQueue != null)
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: onClearQueue,
                  child: const Text('Clear'),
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
                          memCacheWidth: 240,
                          fadeInDuration: const Duration(milliseconds: 100),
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
    ];
  }

  List<Widget> _buildRelatedSlivers({
    required BuildContext context,
    required ThemeData theme,
    required String? videoId,
    required AsyncValue<VideoDetails>? detailsAsync,
    required List<VideoItem> likedList,
    required bool audioMode,
    required bool hasUserQueue,
  }) {
    if (detailsAsync == null) return const <Widget>[];
    final likedIds = <String>{for (final v in likedList) v.id};

    Widget header() => SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
            child: Row(
              children: [
                Text(
                  'Recommended next',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
                if (!hasUserQueue) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Autoplay',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );

    return detailsAsync.when(
      loading: () => <Widget>[
        header(),
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
      ],
      error: (error, _) => <Widget>[
        header(),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Could not load recommendations right now.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Retry'),
                  onPressed: videoId == null
                      ? null
                      : () {
                          ref.read(youtubeServiceProvider).invalidateVideoDetails(videoId);
                          ref.invalidate(videoDetailsProvider(videoId));
                        },
                ),
              ],
            ),
          ),
        ),
      ],
      data: (details) {
        if (details.related.isEmpty) {
          return <Widget>[
            header(),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'No recommendations loaded yet.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Reload'),
                      onPressed: videoId == null
                          ? null
                          : () {
                              ref.read(youtubeServiceProvider).invalidateVideoDetails(videoId);
                              ref.invalidate(videoDetailsProvider(videoId));
                            },
                    ),
                  ],
                ),
              ),
            ),
          ];
        }
        return <Widget>[
          header(),
          SliverList.builder(
            itemCount: details.related.length,
            itemBuilder: (context, index) {
              final video = details.related[index];
              if (audioMode) {
                return VideoTile(
                  video: video,
                  compact: true,
                  isLiked: likedIds.contains(video.id),
                  onTap: () => unawaited(
                    ref.read(audioHandlerProvider).playSingle(
                          video,
                          audioOnly: true,
                        ),
                  ),
                  onPlayAudio: () => unawaited(
                    ref.read(audioHandlerProvider).playSingle(
                          video,
                          audioOnly: true,
                        ),
                  ),
                  onPlayNext: () => playNextVideo(context, ref, video),
                  onAddToQueue: () => enqueueVideo(context, ref, video),
                  onSaveToPlaylist: () =>
                      showSaveToPlaylistSheet(context, ref, video),
                  onDownload: () => showDownloadSheet(context, ref, video),
                  onToggleLike: () =>
                      unawaited(toggleLikeVideo(context, ref, video)),
                );
              }
              return VideoCard(
                video: video,
                isLiked: likedIds.contains(video.id),
                onTap: () => unawaited(
                  ref.read(audioHandlerProvider).playSingle(
                        video,
                        audioOnly: false,
                      ),
                ),
                onPlayAudio: () => unawaited(
                  ref.read(audioHandlerProvider).playSingle(
                        video,
                        audioOnly: true,
                      ),
                ),
                onPlayNext: () => playNextVideo(context, ref, video),
                onAddToQueue: () => enqueueVideo(context, ref, video),
                onSaveToPlaylist: () =>
                    showSaveToPlaylistSheet(context, ref, video),
                onDownload: () => showDownloadSheet(context, ref, video),
                onToggleLike: () =>
                    unawaited(toggleLikeVideo(context, ref, video)),
              );
            },
          ),
        ];
      },
    );
  }

  Widget _buildVideoSurface({
    required TubeAudioHandler handler,
    required bool playing,
    required bool busy,
    required String? error,
    required QualityInfo quality,
    required bool audioOnly,
    required double volume,
    required SleepTimerStatus sleepTimer,
    required bool isFullscreen,
  }) {
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: Video(
              key: _videoKey,
              controller: handler.videoController,
              controls: NoVideoControls,
              pauseUponEnteringBackgroundMode: false,
            ),
          ),
          // Interactive YouTube-style gesture layer:
          // - Single tap: toggle controls
          // - Double tap left/right: -10s / +10s
          // - Long press: 2x speed hold
          // - Swipe down: minimize to Home (or exit fullscreen)
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _toggleControls,
                  onDoubleTap: () => _handleDoubleTapSeek(false),
                  onLongPressStart: (_) => _startHold2x(),
                  onLongPressEnd: (_) => _endHold2x(),
                  onLongPressCancel: _endHold2x,
                  onVerticalDragUpdate: _handleSwipeDownUpdate,
                  onVerticalDragEnd: _handleSwipeDownEnd,
                  onVerticalDragCancel: _handleSwipeDownCancel,
                ),
              ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _toggleControls,
                  onDoubleTap: () => _handleDoubleTapSeek(true),
                  onLongPressStart: (_) => _startHold2x(),
                  onLongPressEnd: (_) => _endHold2x(),
                  onLongPressCancel: _endHold2x,
                  onVerticalDragUpdate: _handleSwipeDownUpdate,
                  onVerticalDragEnd: _handleSwipeDownEnd,
                  onVerticalDragCancel: _handleSwipeDownCancel,
                ),
              ),
            ],
          ),
          if (_holding2x)
            const Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: EdgeInsets.only(top: 12),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0xBB000000),
                    borderRadius: BorderRadius.all(Radius.circular(20)),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '2x',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
                        SizedBox(width: 4),
                        Icon(
                          Icons.fast_forward_rounded,
                          color: Colors.white,
                          size: 16,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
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
          if (_noticeBanner != null)
            Positioned(
              left: 12,
              bottom: 34,
              child: _NoticePill(text: _noticeBanner!),
            ),
          if (_controlsVisible && error == null && !_holding2x)
            _VideoOverlayControls(
              handler: handler,
              playing: playing,
              busy: busy,
              quality: quality,
              audioOnly: audioOnly,
              volume: volume,
              sleepTimer: sleepTimer,
              isFullscreen: isFullscreen,
              onDismiss: _hideControlsNow,
              onSwipeDownUpdate: _handleSwipeDownUpdate,
              onSwipeDownEnd: _handleSwipeDownEnd,
              onSwipeDownCancel: _handleSwipeDownCancel,
              onMinimize: () => Navigator.of(context).maybePop(),
              onToggleAudioOnly: () => unawaited(handler.setAudioOnly(true)),
              onEnterPip: () => unawaited(handler.enterPip()),
              onPickVolume: () => _showVolumeSheet(context, handler),
              onInteraction: _scheduleControlsHide,
              onToggleFullscreen: () => unawaited(_setFullscreen(!isFullscreen)),
              onPickQuality: quality.heights.isEmpty
                  ? null
                  : () => _showQualitySheet(context, handler, quality),
              onPickSleepTimer: () =>
                  _showSleepTimerSheet(context, handler, sleepTimer),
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

  void _showDescriptionSheet(
    BuildContext context,
    MediaItem? item,
    VideoDetails? details,
  ) {
    final theme = Theme.of(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.9,
          builder: (context, scrollController) {
            return ListView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                Row(
                  children: [
                    Text(
                      'Description',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(sheetContext).pop(),
                    ),
                  ],
                ),
                const Divider(),
                const SizedBox(height: 8),
                Text(
                  item?.title ?? '',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    if (details?.likeCount != null)
                      _StatBlock(
                        value: formatViews(details!.likeCount!).replaceAll(' views', ''),
                        label: 'Likes',
                      ),
                    if (details != null && details.video.viewCount > 0)
                      _StatBlock(
                        value: formatViews(details.video.viewCount)
                            .replaceAll(' views', ''),
                        label: 'Views',
                      ),
                    if (details?.video.publishedText != null &&
                        details!.video.publishedText!.isNotEmpty)
                      _StatBlock(
                        value: details.video.publishedText!,
                        label: 'Uploaded',
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 12),
                SelectableText(
                  details == null
                      ? 'Loading description...'
                      : (details.description.isEmpty
                          ? 'No description provided.'
                          : details.description),
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showCommentsSheet(BuildContext context, VideoDetails details) {
    final theme = Theme.of(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          maxChildSize: 0.92,
          builder: (context, scrollController) {
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                  child: Row(
                    children: [
                      Text(
                        'Comments',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (details.totalComments > 0)
                        Text(
                          '${details.totalComments}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: details.comments.isEmpty
                      ? const Center(child: Text('No comments available'))
                      : ListView.separated(
                          controller: scrollController,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          itemCount: details.comments.length,
                          separatorBuilder: (context, index) =>
                              const Divider(height: 1, indent: 60),
                          itemBuilder: (context, index) {
                            final c = details.comments[index];
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ChannelAvatar(channel: c.author, radius: 15),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${c.author} • ${c.publishedTime}',
                                          style: theme.textTheme.labelSmall?.copyWith(
                                            color:
                                                theme.colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          c.text,
                                          style: theme.textTheme.bodyMedium?.copyWith(
                                            height: 1.35,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Row(
                                          children: [
                                            Icon(
                                              Icons.thumb_up_alt_outlined,
                                              size: 14,
                                              color: theme
                                                  .colorScheme.onSurfaceVariant,
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              '${c.likeCount}',
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                color: theme.colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                            ),
                                            if (c.isHearted) ...[
                                              const SizedBox(width: 10),
                                              const Icon(
                                                Icons.favorite,
                                                size: 14,
                                                color: YtColors.red,
                                              ),
                                            ],
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showVolumeSheet(BuildContext context, TubeAudioHandler handler) {
    var currentVol = handler.volume.clamp(0.0, 100.0);
    var lastNonZero = currentVol > 0 ? currentVol : 100.0;
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final theme = Theme.of(context);
            final volIcon = currentVol < 1
                ? Icons.volume_off_rounded
                : currentVol < 50
                    ? Icons.volume_down_rounded
                    : Icons.volume_up_rounded;
            void applyVolume(double v) {
              final clamped = v.clamp(0.0, 100.0);
              if (clamped > 0) lastNonZero = clamped;
              setSheetState(() => currentVol = clamped);
              unawaited(handler.setVolume(clamped));
            }

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Icon(volIcon, size: 22),
                        const SizedBox(width: 10),
                        Text(
                          'Volume',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${currentVol.round()}%',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: YtColors.red,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        IconButton(
                          tooltip: currentVol < 1 ? 'Unmute' : 'Mute',
                          icon: Icon(volIcon),
                          onPressed: () =>
                              applyVolume(currentVol < 1 ? lastNonZero : 0.0),
                        ),
                        Expanded(
                          child: Slider(
                            value: currentVol,
                            min: 0,
                            max: 100,
                            activeColor: YtColors.red,
                            onChanged: applyVolume,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        for (final preset in const <int>[0, 25, 50, 75, 100])
                          ChoiceChip(
                            label: Text(preset == 0 ? 'Mute' : '$preset%'),
                            selected: (currentVol - preset).abs() < 3,
                            onSelected: (_) => applyVolume(preset.toDouble()),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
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

  void _showSleepTimerSheet(
    BuildContext context,
    TubeAudioHandler handler,
    SleepTimerStatus current,
  ) {
    const minutes = <int>[15, 30, 45, 60];
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                leading: Icon(Icons.bedtime_outlined),
                title: Text(
                  'Sleep timer',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              for (final m in minutes)
                ListTile(
                  title: Text('$m minutes'),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    handler.setSleepTimer(Duration(minutes: m));
                  },
                ),
              ListTile(
                title: const Text('End of current video / track'),
                trailing: current.endOfTrack
                    ? const Icon(Icons.check, color: YtColors.red)
                    : null,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  handler.setSleepTimer(null, endOfTrack: true);
                },
              ),
              if (current.isActive)
                ListTile(
                  leading: const Icon(Icons.timer_off_outlined, color: YtColors.red),
                  title: const Text(
                    'Turn off timer',
                    style: TextStyle(color: YtColors.red),
                  ),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    handler.cancelSleepTimer();
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}

class _NoticePill extends StatelessWidget {
  const _NoticePill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xDD181818),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0x44FFFFFF)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.shield_rounded, color: YtColors.red, size: 15),
          const SizedBox(width: 6),
          Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatBlock extends StatelessWidget {
  const _StatBlock({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Text(
          value,
          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _CommentsPreviewCard extends StatelessWidget {
  const _CommentsPreviewCard({
    required this.detailsAsync,
    required this.onTap,
  });

  final AsyncValue<VideoDetails>? detailsAsync;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = detailsAsync?.value;
    final first =
        details != null && details.comments.isNotEmpty ? details.comments.first : null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Material(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: details == null ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Comments',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (details != null && details.totalComments > 0)
                      Text(
                        '${details.totalComments}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (detailsAsync == null || detailsAsync!.isLoading)
                  Text(
                    'Loading comments...',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  )
                else if (first == null)
                  Text(
                    'Comments are unavailable for this video.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  )
                else
                  Row(
                    children: [
                      ChannelAvatar(channel: first.author, radius: 13),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          first.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(height: 1.3),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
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

/// Custom YouTube-style overlay rendered directly over the pinned 16:9 video.
class _VideoOverlayControls extends StatelessWidget {
  const _VideoOverlayControls({
    required this.handler,
    required this.playing,
    required this.busy,
    required this.quality,
    required this.audioOnly,
    required this.volume,
    required this.sleepTimer,
    required this.isFullscreen,
    required this.onDismiss,
    required this.onSwipeDownUpdate,
    required this.onSwipeDownEnd,
    required this.onSwipeDownCancel,
    required this.onMinimize,
    required this.onToggleAudioOnly,
    required this.onEnterPip,
    required this.onPickVolume,
    required this.onInteraction,
    required this.onToggleFullscreen,
    required this.onPickSleepTimer,
    this.onPickQuality,
  });

  final TubeAudioHandler handler;
  final bool playing;
  final bool busy;
  final QualityInfo quality;
  final bool audioOnly;
  final double volume;
  final SleepTimerStatus sleepTimer;
  final bool isFullscreen;
  final VoidCallback onDismiss;
  final GestureDragUpdateCallback onSwipeDownUpdate;
  final GestureDragEndCallback onSwipeDownEnd;
  final VoidCallback onSwipeDownCancel;
  final VoidCallback onMinimize;
  final VoidCallback onToggleAudioOnly;
  final VoidCallback onEnterPip;
  final VoidCallback onPickVolume;
  final VoidCallback onInteraction;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onPickSleepTimer;
  final VoidCallback? onPickQuality;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0xAA000000),
            Color(0x44000000),
            Color(0xB8000000),
          ],
        ),
      ),
      child: Stack(
        children: [
          // Tapping anywhere on the backdrop immediately hides controls (0ms
          // delay, never swallowed by double-tap seek!) while preserving swipe-down.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onDismiss,
              onVerticalDragUpdate: onSwipeDownUpdate,
              onVerticalDragEnd: onSwipeDownEnd,
              onVerticalDragCancel: onSwipeDownCancel,
            ),
          ),
          // Top bar inside video (Minimize / Audio switch / Sleep / Quality)
          Positioned(
            top: 4,
            left: 4,
            right: 4,
            child: Row(
              children: [
                IconButton(
                  tooltip: isFullscreen ? 'Exit fullscreen' : 'Minimize',
                  icon: Icon(
                    isFullscreen
                        ? Icons.arrow_back
                        : Icons.keyboard_arrow_down_rounded,
                    color: Colors.white,
                    size: isFullscreen ? 24 : 30,
                  ),
                  onPressed: isFullscreen ? onToggleFullscreen : onMinimize,
                ),
                const Spacer(),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: const Color(0x66000000),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                  ),
                  icon: const Icon(Icons.headphones_rounded, size: 15),
                  label: const Text(
                    'Audio',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  onPressed: onToggleAudioOnly,
                ),
                const SizedBox(width: 2),
                IconButton(
                  tooltip: 'Volume (${volume.round()}%)',
                  icon: Icon(
                    volume < 1
                        ? Icons.volume_off_rounded
                        : volume < 50
                            ? Icons.volume_down_rounded
                            : Icons.volume_up_rounded,
                    size: 20,
                    color: Colors.white,
                  ),
                  onPressed: () {
                    onInteraction();
                    onPickVolume();
                  },
                ),
                IconButton(
                  tooltip: 'Picture-in-Picture',
                  icon: const Icon(
                    Icons.picture_in_picture_alt_rounded,
                    size: 20,
                    color: Colors.white,
                  ),
                  onPressed: () {
                    onInteraction();
                    onEnterPip();
                  },
                ),
                IconButton(
                  tooltip: 'Sleep timer',
                  icon: Icon(
                    Icons.bedtime_outlined,
                    size: 20,
                    color: sleepTimer.isActive ? YtColors.red : Colors.white,
                  ),
                  onPressed: () {
                    onInteraction();
                    onPickSleepTimer();
                  },
                ),
                if (onPickQuality != null)
                  IconButton(
                    tooltip: 'Quality (${quality.selected ?? 'Auto'}p)',
                    icon: const Icon(
                      Icons.settings_outlined,
                      color: Colors.white,
                      size: 21,
                    ),
                    onPressed: () {
                      onInteraction();
                      onPickQuality?.call();
                    },
                  ),
              ],
            ),
          ),

          // Center transport buttons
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
                const SizedBox(width: 22),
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
                const SizedBox(width: 22),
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

          // Bottom timestamp + quality badge + fullscreen + YouTube Red scrubber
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
                    if (quality.selected != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Text(
                          '${quality.selected}p',
                          style: const TextStyle(
                            color: Color(0xCCFFFFFF),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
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
                          memCacheWidth: 640,
                          fadeInDuration: const Duration(milliseconds: 120),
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
    required this.isDownloaded,
    required this.downloadProgress,
    required this.audioOnly,
    required this.quality,
    required this.speed,
    required this.volume,
    required this.repeatMode,
    required this.sleepTimer,
    required this.onToggleAudioOnly,
    required this.onPickVolume,
    required this.onPickSpeed,
    required this.onPickSleepTimer,
    required this.onCycleRepeat,
    this.onToggleLike,
    this.onSaveToPlaylist,
    this.onDownload,
    this.onEnterPip,
    this.onPickQuality,
  });

  final bool isLiked;
  final bool isDownloaded;
  final double? downloadProgress;
  final bool audioOnly;
  final QualityInfo quality;
  final double speed;
  final double volume;
  final PlaybackRepeatMode repeatMode;
  final SleepTimerStatus sleepTimer;
  final VoidCallback? onToggleLike;
  final VoidCallback? onSaveToPlaylist;
  final VoidCallback? onDownload;
  final VoidCallback? onEnterPip;
  final VoidCallback onToggleAudioOnly;
  final VoidCallback onPickVolume;
  final VoidCallback? onPickQuality;
  final VoidCallback onPickSpeed;
  final VoidCallback onPickSleepTimer;
  final VoidCallback onCycleRepeat;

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

    final sleepLabel = sleepTimer.endOfTrack
        ? 'End of track'
        : sleepTimer.remaining != null
            ? formatDuration(sleepTimer.remaining)
            : 'Sleep';

    final downloadLabel = downloadProgress != null
        ? '${(downloadProgress! * 100).round()}%'
        : (isDownloaded ? 'Saved' : 'Download');

    return SizedBox(
      height: 50,
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
            icon: Icons.playlist_add_rounded,
            label: 'Save',
            onTap: onSaveToPlaylist,
          ),
          if (onEnterPip != null) ...[
            const SizedBox(width: 8),
            pill(
              icon: Icons.picture_in_picture_alt_rounded,
              label: 'PiP',
              onTap: onEnterPip,
            ),
          ],
          const SizedBox(width: 8),
          pill(
            icon: volume < 1
                ? Icons.volume_off_rounded
                : volume < 50
                    ? Icons.volume_down_rounded
                    : Icons.volume_up_rounded,
            label: volume < 1 ? 'Muted' : 'Volume ${volume.round()}%',
            iconColor: volume < 1 ? YtColors.red : null,
            onTap: onPickVolume,
          ),
          const SizedBox(width: 8),
          pill(
            icon: isDownloaded
                ? Icons.download_done_rounded
                : Icons.download_outlined,
            label: downloadLabel,
            iconColor: isDownloaded ? YtColors.red : null,
            onTap: downloadProgress != null ? null : onDownload,
          ),
          const SizedBox(width: 8),
          pill(
            icon: Icons.speed_rounded,
            label: speed == 1.0 ? '1x' : '${speed}x',
            onTap: onPickSpeed,
          ),
          const SizedBox(width: 8),
          pill(
            icon: Icons.hd_outlined,
            label: quality.selected == null ? 'Quality' : '${quality.selected}p',
            onTap: onPickQuality,
          ),
          const SizedBox(width: 8),
          pill(
            icon: Icons.bedtime_outlined,
            label: sleepLabel,
            iconColor: sleepTimer.isActive ? YtColors.red : null,
            onTap: onPickSleepTimer,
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
          const SizedBox(width: 8),
          pill(
            icon: audioOnly
                ? Icons.smart_display_rounded
                : Icons.headphones_rounded,
            label: audioOnly ? 'Video' : 'Audio',
            onTap: onToggleAudioOnly,
          ),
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
