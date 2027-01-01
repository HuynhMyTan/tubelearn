import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../data/models/video_item.dart';
import 'hmt_logo.dart';

/// Full-width YouTube-style feed card: edge-to-edge 16:9 thumbnail with duration
/// pill, channel avatar, 2-line bold title, metadata, and overflow menu.
class VideoCard extends StatelessWidget {
  const VideoCard({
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final meta = <String>[
      if (video.channel.isNotEmpty) video.channel,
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
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CachedNetworkImage(
                    imageUrl: video.feedThumbnailUrl,
                    fit: BoxFit.cover,
                    memCacheWidth: 720,
                    fadeInDuration: const Duration(milliseconds: 120),
                    placeholder: (context, url) =>
                        ColoredBox(color: theme.colorScheme.surfaceContainerHigh),
                  errorWidget: (context, url, error) => ColoredBox(
                    color: theme.colorScheme.surfaceContainerHigh,
                    child: const Icon(Icons.broken_image_outlined, size: 32),
                  ),
                ),
                if (video.duration != null)
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xCC000000),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        formatDuration(video.duration),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 2, 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ChannelAvatar(channel: video.channel, radius: 18),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        video.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 4),
                      if (meta.isNotEmpty)
                        Text(
                          meta,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontSize: 12.5,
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
                  PopupMenuButton<_CardAction>(
                    padding: EdgeInsets.zero,
                    tooltip: 'More options',
                    icon: Icon(
                      Icons.more_vert,
                      size: 20,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    onSelected: (action) {
                      switch (action) {
                        case _CardAction.playAudio:
                          onPlayAudio?.call();
                        case _CardAction.playNext:
                          onPlayNext?.call();
                        case _CardAction.addToQueue:
                          onAddToQueue?.call();
                        case _CardAction.saveToPlaylist:
                          onSaveToPlaylist?.call();
                        case _CardAction.download:
                          onDownload?.call();
                        case _CardAction.toggleLike:
                          onToggleLike?.call();
                      }
                    },
                    itemBuilder: (context) => <PopupMenuEntry<_CardAction>>[
                      if (onSaveToPlaylist != null)
                        const PopupMenuItem<_CardAction>(
                          value: _CardAction.saveToPlaylist,
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.playlist_add_rounded),
                            title: Text('Save to playlist'),
                          ),
                        ),
                      if (onPlayAudio != null)
                        const PopupMenuItem<_CardAction>(
                          value: _CardAction.playAudio,
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.headphones_rounded),
                            title: Text('Listen in Audio mode'),
                          ),
                        ),
                      if (onPlayNext != null)
                        const PopupMenuItem<_CardAction>(
                          value: _CardAction.playNext,
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.playlist_play),
                            title: Text('Play next'),
                          ),
                        ),
                      if (onAddToQueue != null)
                        const PopupMenuItem<_CardAction>(
                          value: _CardAction.addToQueue,
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.queue_music),
                            title: Text('Add to queue'),
                          ),
                        ),
                      if (onDownload != null)
                        const PopupMenuItem<_CardAction>(
                          value: _CardAction.download,
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.download_outlined),
                            title: Text('Download offline'),
                          ),
                        ),
                      if (onToggleLike != null)
                        PopupMenuItem<_CardAction>(
                          value: _CardAction.toggleLike,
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
        ],
      ),
    ),
    );
  }
}

enum _CardAction { playAudio, playNext, addToQueue, saveToPlaylist, download, toggleLike }
