import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/providers.dart';
import '../../widgets/error_view.dart';
import '../../widgets/hmt_logo.dart';
import '../../widgets/save_to_playlist_sheet.dart';
import '../../widgets/video_card.dart';
import '../player/open_player.dart';
import '../search/search_screen.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categoryIndex = ref.watch(homeCategoryIndexProvider);
    final feed = ref.watch(homeCategoryFeedProvider(categoryIndex));
    final likedIds = <String>{
      for (final v in ref.watch(likedVideosProvider)) v.id,
    };
    final isDark = ref.watch(themeModeProvider) == ThemeMode.dark;

    Future<void> refresh() async {
      try {
        ref.invalidate(homeCategoryFeedProvider(categoryIndex));
        await ref.read(homeCategoryFeedProvider(categoryIndex).future);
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
              title: const HmtLogo(),
              actions: [
                IconButton(
                  tooltip: isDark ? 'Switch to light mode' : 'Switch to dark mode',
                  icon: Icon(
                    isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                  ),
                  onPressed: () => unawaited(
                    ref.read(themeModeProvider.notifier).toggle(),
                  ),
                ),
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
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(46),
                child: CategoryChipBar(
                  labels: <String>[
                    for (final c in AppConstants.homeCategories) c.label,
                  ],
                  selectedIndex: categoryIndex,
                  onSelected: (i) =>
                      ref.read(homeCategoryIndexProvider.notifier).select(i),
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
                    message: 'Could not load videos.\n$error',
                    onRetry: () =>
                        ref.invalidate(homeCategoryFeedProvider(categoryIndex)),
                  ),
                ),
              ],
              data: (items) => <Widget>[
                SliverList.builder(
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final video = items[index];
                    return VideoCard(
                      video: video,
                      isLiked: likedIds.contains(video.id),
                      onTap: () => playFromList(
                        context,
                        ref,
                        items,
                        index,
                        audioOnly: false,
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
