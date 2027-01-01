import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/providers.dart';
import '../../widgets/error_view.dart';
import '../../widgets/hmt_logo.dart';
import '../../widgets/save_to_playlist_sheet.dart';
import '../../widgets/video_tile.dart';
import '../player/open_player.dart';
import '../search/search_screen.dart';

/// YouTube Music-style tab: mood/genre chips, one-tap Play All & Shuffle in
/// Audio mode, and compact track rows.
class MusicScreen extends ConsumerWidget {
  const MusicScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categoryIndex = ref.watch(musicCategoryIndexProvider);
    final feed = ref.watch(musicCategoryFeedProvider(categoryIndex));
    final likedIds = <String>{
      for (final v in ref.watch(likedVideosProvider)) v.id,
    };
    final currentId = ref.watch(mediaItemProvider).value?.id;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    Future<void> refresh() async {
      try {
        ref.invalidate(musicCategoryFeedProvider(categoryIndex));
        await ref.read(musicCategoryFeedProvider(categoryIndex).future);
      } catch (_) {
        // Rendered by AsyncValue.error.
      }
    }

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverAppBar(
              floating: true,
              snap: true,
              title: const HmtLogo(subtitle: 'Music'),
              actions: [
                IconButton(
                  tooltip: 'Search music',
                  icon: const Icon(Icons.search),
                  onPressed: () => unawaited(
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const SearchScreen()),
                    ),
                  ),
                ),
              ],
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(46),
                child: CategoryChipBar(
                  labels: <String>[
                    for (final c in AppConstants.musicCategories) c.label,
                  ],
                  selectedIndex: categoryIndex,
                  onSelected: (i) =>
                      ref.read(musicCategoryIndexProvider.notifier).select(i),
                ),
              ),
            ),
            ...feed.when(
              loading: () => const <Widget>[
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
              error: (error, _) => <Widget>[
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: ErrorView(
                    message: 'Could not load music.\n$error',
                    onRetry: () =>
                        ref.invalidate(musicCategoryFeedProvider(categoryIndex)),
                  ),
                ),
              ],
              data: (items) => <Widget>[
                if (items.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: isDark
                                    ? Colors.white
                                    : theme.colorScheme.onSurface,
                                foregroundColor: isDark
                                    ? Colors.black
                                    : theme.colorScheme.surface,
                                padding: const EdgeInsets.symmetric(vertical: 11),
                              ),
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: const Text(
                                'Play all',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              onPressed: () => playFromList(
                                context,
                                ref,
                                items,
                                0,
                                audioOnly: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton.tonalIcon(
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 11),
                              ),
                              icon: const Icon(Icons.shuffle_rounded),
                              label: const Text(
                                'Shuffle',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                              onPressed: () => playFromList(
                                context,
                                ref,
                                items,
                                0,
                                shuffle: true,
                                audioOnly: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                SliverList.builder(
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final video = items[index];
                    return VideoTile(
                      video: video,
                      compact: true,
                      selected: video.id == currentId,
                      isLiked: likedIds.contains(video.id),
                      onTap: () => playFromList(
                        context,
                        ref,
                        items,
                        index,
                        audioOnly: true,
                      ),
                      onPlayAudio: () => playFromList(
                        context,
                        ref,
                        items,
                        index,
                        audioOnly: true,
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
                const SliverToBoxAdapter(child: SizedBox(height: 16)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
