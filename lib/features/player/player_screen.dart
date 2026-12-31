import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/format.dart';
import '../../core/providers.dart';
import '../../data/models/stream_models.dart';
import '../../player/tube_audio_handler.dart';

/// Phase 1 player: video surface, seek bar, transport controls, quality picker
/// and the "up next" queue. Phase 2 replaces the chrome with fully custom controls.
class PlayerScreen extends ConsumerWidget {
  const PlayerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final handler = ref.watch(audioHandlerProvider);
    final item = ref.watch(mediaItemProvider).value;
    final state = ref.watch(playbackStateProvider).value;
    final queue = ref.watch(queueProvider).value ?? const <MediaItem>[];
    final quality = ref.watch(qualityProvider).value ?? QualityInfo.empty;

    final processing = state?.processingState;
    final busy = processing == AudioProcessingState.loading ||
        processing == AudioProcessingState.buffering;
    final error = processing == AudioProcessingState.error ? state?.errorMessage : null;
    final playing = state?.playing ?? false;
    final currentIndex = state?.queueIndex;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.keyboard_arrow_down),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('Now playing'),
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: ColoredBox(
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
                    if (busy && error == null)
                      const Center(child: CircularProgressIndicator()),
                    if (error != null)
                      _PlaybackError(message: error, onRetry: () => handler.play()),
                  ],
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item?.title ?? '',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(item?.artist ?? '', style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          ),
          const SliverToBoxAdapter(child: _SeekBar()),
          SliverToBoxAdapter(
            child: _Transport(
              handler: handler,
              playing: playing,
              quality: quality,
            ),
          ),
          if (queue.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(
                  'Queue (${queue.length})',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
            SliverReorderableList(
              itemCount: queue.length,
              onReorder: (oldIndex, newIndex) {
                final target = newIndex > oldIndex ? newIndex - 1 : newIndex;
                handler.moveQueueItem(oldIndex, target);
              },
              itemBuilder: (context, i) {
                final q = queue[i];
                final isCurrent = i == currentIndex;
                return Material(
                  key: ObjectKey(q),
                  color: Colors.transparent,
                  child: ListTile(
                    selected: isCurrent,
                    leading: SizedBox(
                      width: 80,
                      height: 45,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (q.artUri == null)
                              const ColoredBox(color: Colors.black12)
                            else
                              CachedNetworkImage(
                                imageUrl: q.artUri.toString(),
                                fit: BoxFit.cover,
                                errorWidget: (context, url, error) =>
                                    const ColoredBox(color: Colors.black12),
                              ),
                            if (isCurrent)
                              const ColoredBox(
                                color: Color(0x88000000),
                                child: Center(
                                  child: Icon(
                                    Icons.equalizer,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    title: Text(q.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(q.artist ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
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
                            child: Icon(Icons.drag_handle),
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
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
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
          const SizedBox(height: 8),
          FilledButton.tonal(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

class _Transport extends StatelessWidget {
  const _Transport({required this.handler, required this.playing, required this.quality});

  final TubeAudioHandler handler;
  final bool playing;
  final QualityInfo quality;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.hd_outlined),
                label: Text(quality.selected == null ? 'Quality' : '${quality.selected}p'),
                onPressed: quality.heights.isEmpty ? null : () => _showQualitySheet(context),
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                iconSize: 36,
                icon: const Icon(Icons.skip_previous),
                onPressed: handler.skipToPrevious,
              ),
              IconButton.filled(
                iconSize: 40,
                icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                onPressed: playing ? handler.pause : handler.play,
              ),
              IconButton(
                iconSize: 36,
                icon: const Icon(Icons.skip_next),
                onPressed: handler.skipToNext,
              ),
            ],
          ),
          // Keeps the transport centred; speed control arrives in Phase 2.
          const Expanded(child: SizedBox.shrink()),
        ],
      ),
    );
  }

  void _showQualitySheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final height in quality.heights)
                ListTile(
                  title: Text('${height}p'),
                  trailing: height == quality.selected ? const Icon(Icons.check) : null,
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    handler.setQuality(height);
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}

class _SeekBar extends ConsumerStatefulWidget {
  const _SeekBar();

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

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          SizedBox(
            width: 48,
            child: Text(
              formatDuration(Duration(milliseconds: shownMs.round())),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: Slider(
              value: shownMs,
              max: hasDuration ? maxMs : 1.0,
              onChanged: hasDuration ? (v) => setState(() => _dragMs = v) : null,
              onChangeEnd: (v) {
                ref.read(audioHandlerProvider).seek(Duration(milliseconds: v.round()));
                setState(() => _dragMs = null);
              },
            ),
          ),
          SizedBox(
            width: 48,
            child: Text(
              formatDuration(duration),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
