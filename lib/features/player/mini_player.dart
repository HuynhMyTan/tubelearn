import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/theme.dart';
import 'open_player.dart';

/// Compact YouTube-style "now playing" bar docked at the bottom of screens
/// with a live 2px YouTube Red progress bar along its top edge.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key, this.includeBottomSafeArea = true});

  final bool includeBottomSafeArea;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = ref.watch(mediaItemProvider).value;
    if (item == null) return const SizedBox.shrink();

    final handler = ref.read(audioHandlerProvider);
    final state = ref.watch(playbackStateProvider).value;
    final audioOnly = ref.watch(audioOnlyProvider).value ?? false;
    final playing = state?.playing ?? false;
    final busy = state?.processingState == AudioProcessingState.loading ||
        state?.processingState == AudioProcessingState.buffering;
    final theme = Theme.of(context);

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const RepaintBoundary(child: _MiniProgressBar()),
        InkWell(
          onTap: () => openPlayer(context),
          child: SizedBox(
            height: 60,
            child: Row(
              children: [
                SizedBox(
                  width: 106,
                  height: 60,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (item.artUri == null)
                        ColoredBox(color: theme.colorScheme.surfaceContainerHighest)
                      else
                        CachedNetworkImage(
                          imageUrl: item.artUri.toString(),
                          fit: BoxFit.cover,
                          memCacheWidth: 240,
                          fadeInDuration: Duration.zero,
                          errorWidget: (context, url, error) => ColoredBox(
                            color: theme.colorScheme.surfaceContainerHighest,
                          ),
                        ),
                      if (audioOnly)
                        Positioned(
                          left: 6,
                          bottom: 6,
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: const Color(0xCC000000),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Icon(
                              Icons.headphones_rounded,
                              color: Colors.white,
                              size: 13,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        item.artist ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (busy)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: YtColors.red,
                      ),
                    ),
                  )
                else
                  IconButton(
                    icon: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      size: 28,
                    ),
                    onPressed: playing ? handler.pause : handler.play,
                  ),
                IconButton(
                  icon: const Icon(Icons.close, size: 22),
                  onPressed: handler.stop,
                ),
              ],
            ),
          ),
        ),
      ],
    );

    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      child: includeBottomSafeArea ? SafeArea(top: false, child: content) : content,
    );
  }
}

class _MiniProgressBar extends ConsumerWidget {
  const _MiniProgressBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pos = ref.watch(positionProvider).value ?? Duration.zero;
    final dur = ref.watch(durationProvider).value ?? Duration.zero;
    final progress = dur.inMilliseconds > 0
        ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    return LinearProgressIndicator(
      value: progress,
      minHeight: 2.5,
      backgroundColor: Theme.of(context).dividerColor,
      valueColor: const AlwaysStoppedAnimation<Color>(YtColors.red),
    );
  }
}
