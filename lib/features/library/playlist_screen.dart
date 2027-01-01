import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../data/models/playlist_model.dart';
import '../player/mini_player.dart';
import '../player/open_player.dart';

/// Dedicated YouTube-style Playlist screen.
///
/// Starting playback from this screen loads ONLY the items inside this playlist
/// into the playback queue so it never plays outside the playlist.
class PlaylistScreen extends ConsumerWidget {
  const PlaylistScreen({super.key, required this.playlistId});

  final String playlistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider);
    UserPlaylist? playlist;
    for (final p in playlists) {
      if (p.id == playlistId) {
        playlist = p;
        break;
      }
    }

    if (playlist == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Playlist')),
        body: const Center(child: Text('Playlist not found')),
      );
    }

    final currentPlaylist = playlist;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final currentVideoId = ref.watch(mediaItemProvider).value?.id;

    return Scaffold(
      appBar: AppBar(
        title: Text(currentPlaylist.name),
        actions: [
          PopupMenuButton<_PlaylistMenuAction>(
            onSelected: (action) {
              switch (action) {
                case _PlaylistMenuAction.rename:
                  unawaited(_renamePlaylist(context, ref, currentPlaylist));
                case _PlaylistMenuAction.delete:
                  unawaited(_deletePlaylist(context, ref, currentPlaylist));
              }
            },
            itemBuilder: (context) => const <PopupMenuEntry<_PlaylistMenuAction>>[
              PopupMenuItem<_PlaylistMenuAction>(
                value: _PlaylistMenuAction.rename,
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.edit_outlined),
                  title: Text('Rename playlist'),
                ),
              ),
              PopupMenuItem<_PlaylistMenuAction>(
                value: _PlaylistMenuAction.delete,
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.delete_outline, color: YtColors.red),
                  title: Text(
                    'Delete playlist',
                    style: TextStyle(color: YtColors.red),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: currentPlaylist.coverUrl == null
                          ? ColoredBox(
                              color: theme.colorScheme.surfaceContainerHigh,
                              child: const Center(
                                child: Icon(Icons.playlist_play_rounded, size: 64),
                              ),
                            )
                          : CachedNetworkImage(
                              imageUrl: currentPlaylist.coverUrl!,
                              fit: BoxFit.cover,
                              errorWidget: (context, url, error) => ColoredBox(
                                color: theme.colorScheme.surfaceContainerHigh,
                                child: const Icon(Icons.playlist_play_rounded, size: 64),
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    currentPlaylist.name,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${currentPlaylist.items.length} ${currentPlaylist.items.length == 1 ? 'video' : 'videos'} • Plays only items in this playlist',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (currentPlaylist.items.isNotEmpty)
                    Row(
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
                              currentPlaylist.items,
                              0,
                              playlistName: currentPlaylist.name,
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
                              currentPlaylist.items,
                              0,
                              shuffle: true,
                              playlistName: currentPlaylist.name,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filledTonal(
                          tooltip: 'Play playlist in Audio mode',
                          icon: const Icon(Icons.headphones_rounded),
                          onPressed: () => playFromList(
                            context,
                            ref,
                            currentPlaylist.items,
                            0,
                            audioOnly: true,
                            playlistName: currentPlaylist.name,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          if (currentPlaylist.items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'This playlist is empty.\nTap "Save to playlist" on any video to add it here.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            )
          else
            SliverReorderableList(
              itemCount: currentPlaylist.items.length,
              onReorderItem: (oldIndex, newIndex) {
                unawaited(
                  ref
                      .read(playlistsProvider.notifier)
                      .reorder(currentPlaylist.id, oldIndex, newIndex),
                );
              },
              itemBuilder: (context, index) {
                final video = currentPlaylist.items[index];
                final isPlaying = video.id == currentVideoId;
                return Material(
                  key: ValueKey<String>(video.id),
                  color: isPlaying
                      ? theme.colorScheme.surfaceContainerHigh
                      : Colors.transparent,
                  child: ListTile(
                    contentPadding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
                    leading: SizedBox(
                      width: 100,
                      height: 56,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CachedNetworkImage(
                              imageUrl: video.thumbnailUrl,
                              fit: BoxFit.cover,
                              errorWidget: (context, url, error) => ColoredBox(
                                color: theme.colorScheme.surfaceContainerHighest,
                              ),
                            ),
                            if (isPlaying)
                              const ColoredBox(
                                color: Color(0x99000000),
                                child: Center(
                                  child: Icon(
                                    Icons.equalizer_rounded,
                                    color: YtColors.red,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    title: Text(
                      video.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: isPlaying ? FontWeight.w700 : FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      video.channel,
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
                          tooltip: 'Remove from playlist',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => unawaited(
                            ref
                                .read(playlistsProvider.notifier)
                                .removeVideo(currentPlaylist.id, video.id),
                          ),
                        ),
                        ReorderableDragStartListener(
                          index: index,
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.drag_handle_rounded, size: 20),
                          ),
                        ),
                      ],
                    ),
                    onTap: () => playFromList(
                      context,
                      ref,
                      currentPlaylist.items,
                      index,
                      playlistName: currentPlaylist.name,
                    ),
                  ),
                );
              },
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
      bottomNavigationBar: const MiniPlayer(),
    );
  }

  Future<void> _renamePlaylist(
    BuildContext context,
    WidgetRef ref,
    UserPlaylist playlist,
  ) async {
    final controller = TextEditingController(text: playlist.name);
    final nextName = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Rename playlist'),
          content: TextField(
            controller: controller,
            autofocus: true,
            onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(controller.text),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (nextName != null && nextName.trim().isNotEmpty) {
      await ref.read(playlistsProvider.notifier).rename(playlist.id, nextName);
    }
  }

  Future<void> _deletePlaylist(
    BuildContext context,
    WidgetRef ref,
    UserPlaylist playlist,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete playlist?'),
          content: Text('Delete "${playlist.name}"? This cannot be undone.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: YtColors.red),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
    if (confirmed == true) {
      await ref.read(playlistsProvider.notifier).delete(playlist.id);
      if (context.mounted) Navigator.of(context).maybePop();
    }
  }
}

enum _PlaylistMenuAction { rename, delete }
