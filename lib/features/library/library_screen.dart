import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../data/models/download_item.dart';
import '../../data/models/video_item.dart';
import '../../widgets/hmt_logo.dart';
import '../../widgets/save_to_playlist_sheet.dart';
import '../../widgets/video_tile.dart';
import '../player/open_player.dart';
import '../search/search_screen.dart';
import 'playlist_screen.dart';

/// YouTube-style Library ("You") screen: watch history, custom playlists,
/// offline downloads, liked videos/songs, and ad-block/quality preferences.
class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider);
    final liked = ref.watch(likedVideosProvider);
    final history = ref.watch(historyProvider).value ?? const <VideoItem>[];
    final downloads = ref.watch(downloadsProvider).value ?? const <DownloadItem>[];
    final isDark = ref.watch(themeModeProvider) == ThemeMode.dark;
    final sponsorBlockOn = ref.watch(sponsorBlockEnabledProvider);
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
        scrollCacheExtent: const ScrollCacheExtent.pixels(700),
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
                        onTap: () => playSingleVideo(context, ref, video),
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
                                      memCacheWidth: 320,
                                      fadeInDuration: const Duration(milliseconds: 100),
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

          // --- Custom Playlists section ---
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
              child: Row(
                children: [
                  const Icon(Icons.playlist_play_rounded, size: 24),
                  const SizedBox(width: 8),
                  Text(
                    'Playlists (${playlists.length})',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    icon: const Icon(Icons.add, size: 20),
                    label: const Text('New'),
                    onPressed: () =>
                        unawaited(showCreatePlaylistDialog(context, ref)),
                  ),
                ],
              ),
            ),
          ),
          if (playlists.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
                child: Text(
                  'Create playlists to group your favorite songs or videos — playing a playlist plays ONLY items inside it.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            SliverList.builder(
              itemCount: playlists.length,
              itemBuilder: (context, index) {
                final playlist = playlists[index];
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  leading: SizedBox(
                    width: 88,
                    height: 50,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (playlist.coverUrl == null)
                            ColoredBox(
                              color: theme.colorScheme.surfaceContainerHigh,
                              child: const Icon(Icons.playlist_play_rounded),
                            )
                          else
                            CachedNetworkImage(
                              imageUrl: playlist.coverUrl!,
                              fit: BoxFit.cover,
                              memCacheWidth: 240,
                              fadeInDuration: const Duration(milliseconds: 100),
                              errorWidget: (context, url, error) => ColoredBox(
                                color: theme.colorScheme.surfaceContainerHigh,
                                child: const Icon(Icons.playlist_play_rounded),
                              ),
                            ),
                          Positioned(
                            right: 0,
                            top: 0,
                            bottom: 0,
                            width: 30,
                            child: ColoredBox(
                              color: const Color(0xBB000000),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    '${playlist.items.length}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const Icon(
                                    Icons.playlist_play,
                                    color: Colors.white,
                                    size: 14,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  title: Text(
                    playlist.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${playlist.items.length} ${playlist.items.length == 1 ? 'video' : 'videos'}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'Play playlist',
                    icon: const Icon(Icons.play_arrow_rounded),
                    onPressed: playlist.items.isEmpty
                        ? null
                        : () => playFromList(
                              context,
                              ref,
                              playlist.items,
                              0,
                              playlistName: playlist.name,
                            ),
                  ),
                  onTap: () => unawaited(
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => PlaylistScreen(playlistId: playlist.id),
                      ),
                    ),
                  ),
                );
              },
            ),

          const SliverToBoxAdapter(child: Divider(height: 1)),

          // --- Offline Downloads section ---
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
              child: Row(
                children: [
                  const Icon(Icons.download_done_rounded, size: 22),
                  const SizedBox(width: 8),
                  Text(
                    'Downloads (${downloads.length})',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  if (downloads.isNotEmpty)
                    TextButton.icon(
                      icon: const Icon(Icons.play_arrow_rounded, size: 20),
                      label: const Text('Play offline'),
                      onPressed: () => playFromList(
                        context,
                        ref,
                        <VideoItem>[for (final d in downloads) d.video],
                        0,
                        playlistName: 'Downloads',
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (downloads.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
                child: Text(
                  'Download audio or video from any item to listen and watch offline.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            SliverList.builder(
              itemCount: downloads.length,
              itemBuilder: (context, index) {
                final dl = downloads[index];
                final allDownloaded = <VideoItem>[
                  for (final d in downloads) d.video,
                ];
                return ListTile(
                  contentPadding: const EdgeInsets.fromLTRB(16, 2, 8, 2),
                  leading: SizedBox(
                    width: 84,
                    height: 47,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: CachedNetworkImage(
                        imageUrl: dl.video.thumbnailUrl,
                        fit: BoxFit.cover,
                        memCacheWidth: 240,
                        fadeInDuration: const Duration(milliseconds: 100),
                        errorWidget: (context, url, error) => ColoredBox(
                          color: theme.colorScheme.surfaceContainerHigh,
                        ),
                      ),
                    ),
                  ),
                  title: Text(
                    dl.video.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    '${dl.isAudioOnly ? 'Audio' : 'Video'} • ${dl.formattedSize} • ${dl.video.channel}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'Delete download',
                    icon: const Icon(Icons.delete_outline, size: 20),
                    onPressed: () => unawaited(
                      ref.read(downloadServiceProvider).deleteDownload(dl.video.id),
                    ),
                  ),
                  onTap: () => playFromList(
                    context,
                    ref,
                    allDownloaded,
                    index,
                    audioOnly: dl.isAudioOnly,
                    playlistName: 'Downloads',
                  ),
                );
              },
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
                      onPressed: () => playFromList(
                        context,
                        ref,
                        liked,
                        0,
                        playlistName: 'Liked',
                      ),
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
                        playlistName: 'Liked',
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
                  'Tap the heart icon on any song or video to build your favorites.',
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
                  onTap: () => playFromList(
                    context,
                    ref,
                    liked,
                    index,
                    playlistName: 'Liked',
                  ),
                  onPlayAudio: () => playFromList(
                    context,
                    ref,
                    liked,
                    index,
                    audioOnly: true,
                    playlistName: 'Liked',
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
                  secondary: const Icon(Icons.shield_outlined),
                  title: const Text('Ad & Sponsor Blocker'),
                  subtitle: const Text(
                    'YouTube ads blocked + auto-skip in-video sponsor reads',
                  ),
                  value: sponsorBlockOn,
                  onChanged: (v) => unawaited(
                    ref.read(sponsorBlockEnabledProvider.notifier).setEnabled(v),
                  ),
                ),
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
