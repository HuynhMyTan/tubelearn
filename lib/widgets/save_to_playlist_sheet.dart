import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/providers.dart';
import '../core/theme.dart';
import '../data/download_service.dart';
import '../data/models/video_item.dart';

/// Opens a YouTube-style "Save video to..." bottom sheet with checkboxes for
/// every custom playlist plus a "+ New playlist" button.
void showSaveToPlaylistSheet(
  BuildContext context,
  WidgetRef ref,
  VideoItem video,
) {
  showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) {
      return _SaveToPlaylistSheet(video: video);
    },
  );
}

class _SaveToPlaylistSheet extends ConsumerWidget {
  const _SaveToPlaylistSheet({required this.video});

  final VideoItem video;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider);
    final theme = Theme.of(context);

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
            child: Row(
              children: [
                Text(
                  'Save to playlist',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  icon: const Icon(Icons.add, size: 20),
                  label: const Text('New playlist'),
                  onPressed: () {
                    unawaited(
                      showCreatePlaylistDialog(
                        context,
                        ref,
                        initialVideo: video,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (playlists.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Text(
                    'No playlists yet',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    icon: const Icon(Icons.playlist_add),
                    label: const Text('Create your first playlist'),
                    onPressed: () {
                      unawaited(
                        showCreatePlaylistDialog(
                          context,
                          ref,
                          initialVideo: video,
                        ),
                      );
                    },
                  ),
                ],
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: playlists.length,
                itemBuilder: (context, index) {
                  final playlist = playlists[index];
                  final checked = playlist.containsVideo(video.id);
                  return CheckboxListTile(
                    activeColor: YtColors.red,
                    value: checked,
                    title: Text(
                      playlist.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${playlist.items.length} ${playlist.items.length == 1 ? 'video' : 'videos'}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    onChanged: (_) async {
                      final added = await ref
                          .read(playlistsProvider.notifier)
                          .toggleVideo(playlist.id, video);
                      if (!context.mounted) return;
                      ScaffoldMessenger.maybeOf(context)
                        ?..hideCurrentSnackBar()
                        ..showSnackBar(
                          SnackBar(
                            content: Text(
                              added
                                  ? 'Added to "${playlist.name}"'
                                  : 'Removed from "${playlist.name}"',
                            ),
                            duration: const Duration(seconds: 2),
                          ),
                        );
                    },
                  );
                },
              ),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// Shows a dialog to create a new playlist (optionally pre-populated with [initialVideo]).
Future<void> showCreatePlaylistDialog(
  BuildContext context,
  WidgetRef ref, {
  VideoItem? initialVideo,
}) async {
  final controller = TextEditingController();
  final name = await showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: const Text('New playlist'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            hintText: 'Playlist name (e.g. Nhac chill)',
          ),
          onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('Create'),
          ),
        ],
      );
    },
  );
  controller.dispose();
  final trimmed = name?.trim() ?? '';
  if (trimmed.isEmpty) return;
  await ref
      .read(playlistsProvider.notifier)
      .create(trimmed, initialVideo: initialVideo);
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          initialVideo == null
              ? 'Created playlist "$trimmed"'
              : 'Saved to new playlist "$trimmed"',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
}

/// Shows a sheet to download [video] for offline playback (Audio or Video),
/// or remove an existing offline copy.
void showDownloadSheet(
  BuildContext context,
  WidgetRef ref,
  VideoItem video,
) {
  final existing = ref.read(prefsProvider).findDownload(video.id);
  final service = ref.read(downloadServiceProvider);

  showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                'Offline download',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.headphones_rounded),
              title: const Text('Download Audio (M4A)'),
              subtitle: const Text('Small file size, best for offline music'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _startDownload(context, service, video, audioOnly: true);
              },
            ),
            ListTile(
              leading: const Icon(Icons.smart_display_rounded),
              title: const Text('Download Video (MP4)'),
              subtitle: const Text('Standalone video + audio for offline watching'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _startDownload(context, service, video, audioOnly: false);
              },
            ),
            if (existing != null) ...[
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.delete_outline, color: YtColors.red),
                title: Text(
                  'Delete downloaded file (${existing.formattedSize})',
                  style: const TextStyle(color: YtColors.red),
                ),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(service.deleteDownload(video.id));
                  ScaffoldMessenger.maybeOf(context)
                    ?..hideCurrentSnackBar()
                    ..showSnackBar(
                      const SnackBar(
                        content: Text('Removed offline download'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                },
              ),
            ],
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}

void _startDownload(
  BuildContext context,
  DownloadService service,
  VideoItem video, {
  required bool audioOnly,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          audioOnly ? 'Downloading audio: ${video.title}' : 'Downloading video: ${video.title}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  unawaited(
    service.download(video, audioOnly: audioOnly).then((_) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Downloaded: ${video.title}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            duration: const Duration(seconds: 2),
          ),
        );
    }).catchError((Object e) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Download failed: $e',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            duration: const Duration(seconds: 3),
          ),
        );
    }),
  );
}
