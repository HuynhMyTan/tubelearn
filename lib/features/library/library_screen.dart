import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../data/models/video_item.dart';
import '../../widgets/hmt_logo.dart';
import '../../widgets/video_tile.dart';
import '../player/open_player.dart';
import '../search/search_screen.dart';

/// YouTube-style Library ("You") screen: watch history, liked songs/videos,
/// and playback/theme settings.
class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liked = ref.watch(likedVideosProvider);
    final history = ref.watch(historyProvider).value ?? const <VideoItem>[];
    final isDark = ref.watch(themeModeProvider) == ThemeMode.dark;
    final preferredQuality = ref.watch(preferredQualityProvider);
    final theme = Theme.of(context);
    final likedIds = <String>{for (final v in liked) v.id};

    return Scaffold(
      appBar: AppBar(
        title: const HmtLogo(subtitle: 'Library'),
        actions: [
          IconButton(
            tooltip: 'Search',
            icon: const Icon(Icons.search),
            onPressed: () => unawaited(
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SearchScreen()),
              ),
            ),
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          // --- History horizontal shelf ---
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: Row(
                children: [
                  const Icon(Icons.history_rounded, size: 22),
                  const SizedBox(width: 8),
                  Text(
                    'History',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  if (history.isNotEmpty)
                    TextButton(
                      onPressed: () async {
                        await ref.read(prefsProvider).clearHistory();
                        ref.invalidate(historyProvider);
                      },
                      child: const Text('Clear'),
                    ),
                ],
              ),
            ),
          ),
          if (history.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Text(
                  'Videos and songs you play will appear here.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            SliverToBoxAdapter(
              child: SizedBox(
                height: 158,
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  scrollDirection: Axis.horizontal,
                  itemCount: history.length,
                  separatorBuilder: (context, index) => const SizedBox(width: 12),
                  itemBuilder: (context, index) {
                    final video = history[index];
                    return SizedBox(
                      width: 156,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => playFromList(context, ref, history, index),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AspectRatio(
                              aspectRatio: 16 / 9,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: CachedNetworkImage(
                                      imageUrl: video.thumbnailUrl,
                                      fit: BoxFit.cover,
                                      errorWidget: (context, url, error) =>
                                          ColoredBox(
                                        color: theme
                                            .colorScheme.surfaceContainerHigh,
                                      ),
                                    ),
                                  ),
                                  if (video.duration != null)
                                    Positioned(
                                      right: 4,
                                      bottom: 4,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xCC000000),
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          formatDuration(video.duration),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              video.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                height: 1.2,
                              ),
                            ),
                            Text(
                              video.channel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),

          const SliverToBoxAdapter(child: Divider(height: 1)),

          // --- Liked videos & songs section ---
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
              child: Row(
                children: [
                  const Icon(Icons.favorite_rounded, color: YtColors.red, size: 22),
                  const SizedBox(width: 8),
                  Text(
                    'Liked (${liked.length})',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  if (liked.isNotEmpty) ...[
                    TextButton.icon(
                      icon: const Icon(Icons.play_arrow_rounded, size: 20),
                      label: const Text('Play'),
                      onPressed: () => playFromList(context, ref, liked, 0),
                    ),
                    IconButton(
                      tooltip: 'Shuffle liked in Audio mode',
                      icon: const Icon(Icons.shuffle_rounded, size: 20),
                      onPressed: () => playFromList(
                        context,
                        ref,
                        liked,
                        0,
                        shuffle: true,
                        audioOnly: true,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (liked.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                child: Text(
                  'Tap the heart icon on any song or video to build your personal playlist.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            SliverList.builder(
              itemCount: liked.length,
              itemBuilder: (context, index) {
                final video = liked[index];
                return VideoTile(
                  video: video,
                  compact: true,
                  isLiked: likedIds.contains(video.id),
                  onTap: () => playFromList(context, ref, liked, index),
                  onPlayAudio: () => playFromList(
                    context,
                    ref,
                    liked,
                    index,
                    audioOnly: true,
                  ),
                  onPlayNext: () => playNextVideo(context, ref, video),
                  onAddToQueue: () => enqueueVideo(context, ref, video),
                  onToggleLike: () =>
                      unawaited(toggleLikeVideo(context, ref, video)),
                );
              },
            ),

          const SliverToBoxAdapter(child: Divider(height: 1)),

          // --- Settings ---
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text(
                'Preferences',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Column(
              children: [
                SwitchListTile(
                  secondary: Icon(
                    isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                  ),
                  title: const Text('Dark theme'),
                  subtitle: const Text('YouTube dark appearance'),
                  value: isDark,
                  onChanged: (_) => unawaited(
                    ref.read(themeModeProvider.notifier).toggle(),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.high_quality_outlined),
                  title: const Text('Preferred video quality'),
                  subtitle: Text(
                    preferredQuality == null
                        ? 'Auto (up to ${AppConstants.defaultMaxHeight}p)'
                        : 'Up to ${preferredQuality}p',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _showQualityPicker(context, ref, preferredQuality),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showQualityPicker(
    BuildContext context,
    WidgetRef ref,
    int? current,
  ) {
    const options = <int>[1080, 720, 480, 360];
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text(
                  'Default video quality',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              for (final h in options)
                ListTile(
                  title: Text('${h}p'),
                  trailing: (current ?? AppConstants.defaultMaxHeight) == h
                      ? const Icon(Icons.check, color: YtColors.red)
                      : null,
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(
                      ref.read(preferredQualityProvider.notifier).setQuality(h),
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}
