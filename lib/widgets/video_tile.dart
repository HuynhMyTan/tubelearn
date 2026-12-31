import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../data/models/video_item.dart';

/// Horizontal list row: thumbnail with duration badge + title / channel / views.
class VideoTile extends StatelessWidget {
  const VideoTile({
    super.key,
    required this.video,
    required this.onTap,
    this.onPlayNext,
    this.onAddToQueue,
    this.selected = false,
  });

  final VideoItem video;
  final VoidCallback onTap;
  final VoidCallback? onPlayNext;
  final VoidCallback? onAddToQueue;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final meta = <String>[
      if (video.viewCount > 0) formatViews(video.viewCount),
      if (video.publishedText != null && video.publishedText!.isNotEmpty)
        video.publishedText!,
    ].join(' • ');

    return InkWell(
      onTap: onTap,
      child: Container(
        color: selected ? theme.colorScheme.primaryContainer.withAlpha(80) : null,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 168,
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
                        placeholder: (context, url) => const ColoredBox(color: Colors.black12),
                        errorWidget: (context, url, error) =>
                            const ColoredBox(color: Colors.black12, child: Icon(Icons.broken_image)),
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
                    style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    video.channel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                  if (meta.isNotEmpty)
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
            ),
            if (onPlayNext != null || onAddToQueue != null)
              PopupMenuButton<_VideoAction>(
                padding: EdgeInsets.zero,
                tooltip: 'More options',
                icon: const Icon(Icons.more_vert, size: 20),
                onSelected: (action) {
                  switch (action) {
                    case _VideoAction.playNext:
                      onPlayNext?.call();
                    case _VideoAction.addToQueue:
                      onAddToQueue?.call();
                  }
                },
                itemBuilder: (context) => <PopupMenuEntry<_VideoAction>>[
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
                ],
              ),
          ],
        ),
      ),
    );
  }
}

enum _VideoAction { playNext, addToQueue }
