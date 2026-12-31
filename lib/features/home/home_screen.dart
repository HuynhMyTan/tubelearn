import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/permissions.dart';
import '../../core/providers.dart';
import '../../widgets/error_view.dart';
import '../../widgets/video_tile.dart';
import '../player/mini_player.dart';
import '../player/open_player.dart';
import '../search/search_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(ensureNotificationPermission());
  }

  Future<void> _refresh() async {
    try {
      ref.invalidate(feedProvider);
      await ref.read(feedProvider.future);
    } catch (_) {
      // The error state is rendered by the provider's AsyncValue.
    }
  }

  @override
  Widget build(BuildContext context) {
    final feed = ref.watch(feedProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('TubeLearn'),
        actions: [
          IconButton(
            tooltip: 'Search',
            icon: const Icon(Icons.search),
            onPressed: () => unawaited(
              Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => const SearchScreen())),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: feed.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => ListView(
            children: [
              SizedBox(
                height: 360,
                child: ErrorView(
                  message: 'Could not load videos.\n$error',
                  onRetry: () => ref.invalidate(feedProvider),
                ),
              ),
            ],
          ),
          data: (items) => ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final video = items[index];
              return VideoTile(
                video: video,
                onTap: () => playFromList(context, ref, items, index),
                onPlayNext: () => playNextVideo(context, ref, video),
                onAddToQueue: () => enqueueVideo(context, ref, video),
              );
            },
          ),
        ),
      ),
      bottomNavigationBar: const MiniPlayer(),
    );
  }
}
