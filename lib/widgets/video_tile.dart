import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../data/models/video_item.dart';

/// Compact horizontal list row used for Music tracks, Library lists, and Search.
class VideoTile extends StatelessWidget {
  const VideoTile({
    super.key,
    required this.video,
    required this.onTap,
    this.onPlayNext,
    this.onAddToQueue,
    this.onPlayAudio,
    this.onSaveToPlaylist,
    this.onDownload,
    this.onToggleLike,
    this.isLiked = false,
    this.compact = false,
    this.selected = false,
  });

  final VideoItem video;
  final VoidCallback onTap;
  final VoidCallback? onPlayNext;
  final VoidCallback? onAddToQueue;
  final VoidCallback? onPlayAudio;
  final VoidCallback? onSaveToPlaylist;
  final VoidCallback? onDownload;
  final VoidCallback? onToggleLike;
  final bool isLiked;
  final bool compact;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final meta = <String>[
      if (video.viewCount > 0) formatViews(video.viewCount),
      if (video.publishedText != null && video.publishedText!.isNotEmpty)
        video.publishedText!,
    ].join(' • ');

    final hasMenu = onPlayNext != null ||
        onAddToQueue != null ||
        onPlayAudio != null ||
        onSaveToPlaylist != null ||
        onDownload != null ||
        onToggleLike != null;

    return RepaintBoundary(
      child: InkWell(
        onTap: onTap,
        child: Container(
          color: selected ? theme.colorScheme.surfaceContainerHighest : null,
          padding: EdgeInsets.fromLTRB(12, compact ? 6 : 8, 2, compact ? 6 : 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: compact ? 116 : 156,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: CachedNetworkImage(
                          imageUrl: video.thumbnailUrl,
                          fit: BoxFit.cover,
                          memCacheWidth: 360,
                          fadeInDuration: const Duration(milliseconds: 120),
                          placeholder: (context, url) => ColoredBox(
                          color: theme.colorScheme.surfaceContainerHigh,
                        ),
                        errorWidget: (context, url, error) => ColoredBox(
                          color: theme.colorScheme.surfaceContainerHigh,
                          child: const Icon(Icons.broken_image_outlined),
                        ),
                      ),
                    ),
                    if (video.duration != null)
                      Positioned(
                        right: 4,
                        bottom: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xCC000000),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            formatDuration(video.duration),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    video.channel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (meta.isNotEmpty)
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            if (onAddToQueue != null)
              IconButton(
                tooltip: 'Add to queue',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                icon: Icon(
                  Icons.add_to_queue_rounded,
                  size: 19,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                onPressed: onAddToQueue,
              ),
            if (hasMenu)
              PopupMenuButton<_VideoAction>(
                padding: EdgeInsets.zero,
                tooltip: 'More options',
                icon: Icon(
                  Icons.more_vert,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                onSelected: (action) {
                  switch (action) {
                    case _VideoAction.playAudio:
                      onPlayAudio?.call();
                    case _VideoAction.playNext:
                      onPlayNext?.call();
                    case _VideoAction.addToQueue:
                      onAddToQueue?.call();
                    case _VideoAction.saveToPlaylist:
                      onSaveToPlaylist?.call();
                    case _VideoAction.download:
                      onDownload?.call();
                    case _VideoAction.toggleLike:
                      onToggleLike?.call();
                  }
                },
                itemBuilder: (context) => <PopupMenuEntry<_VideoAction>>[
                  if (onSaveToPlaylist != null)
                    const PopupMenuItem<_VideoAction>(
                      value: _VideoAction.saveToPlaylist,
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.playlist_add_rounded),
                        title: Text('Save to playlist'),
                      ),
                    ),
                  if (onPlayAudio != null)
                    const PopupMenuItem<_VideoAction>(
                      value: _VideoAction.playAudio,
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.headphones_rounded),
                        title: Text('Listen in Audio mode'),
                      ),
                    ),
                  if (onPlayNext != null)
                    const PopupMenuItem<_VideoAction>(
                      value: _VideoAction.playNext,
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.playlist_play),
                        title: Text('Play next'),
                      ),
                    ),
                  if (onAddToQueue != null)
                    const PopupMenuItem<_VideoAction>(
                      value: _VideoAction.addToQueue,
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.queue_music),
                        title: Text('Add to queue'),
                      ),
                    ),
                  if (onDownload != null)
                    const PopupMenuItem<_VideoAction>(
                      value: _VideoAction.download,
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.download_outlined),
                        title: Text('Download offline'),
                      ),
                    ),
                  if (onToggleLike != null)
                    PopupMenuItem<_VideoAction>(
                      value: _VideoAction.toggleLike,
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          isLiked ? Icons.favorite : Icons.favorite_border,
                        ),
                        title: Text(
                          isLiked ? 'Remove from Liked' : 'Save to Liked',
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    ),
    );
  }
}

enum _VideoAction { playAudio, playNext, addToQueue, saveToPlaylist, download, toggleLike }
