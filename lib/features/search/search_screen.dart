import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../widgets/error_view.dart';
import '../../widgets/save_to_playlist_sheet.dart';
import '../../widgets/video_card.dart';
import '../player/mini_player.dart';
import '../player/open_player.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scroll = ScrollController();
  Timer? _debounce;

  /// Debounced text used to request suggestions.
  String _suggestionQuery = '';

  /// True while the user is typing (suggestions visible); false once a search ran.
  bool _editing = true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 400) {
      unawaited(ref.read(searchProvider.notifier).loadMore());
    }
  }

  void _onChanged(String text) {
    setState(() => _editing = true);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _suggestionQuery = text.trim());
    });
  }

  void _submit(String text) {
    final query = text.trim();
    if (query.isEmpty) return;
    _debounce?.cancel();
    _controller.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _focusNode.unfocus();
    setState(() => _editing = false);
    unawaited(ref.read(searchProvider.notifier).search(query));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Container(
            height: 40,
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(20),
            ),
            alignment: Alignment.center,
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search HmtYT',
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.clear, size: 20),
                  onPressed: () {
                    _controller.clear();
                    _onChanged('');
                    _focusNode.requestFocus();
                  },
                ),
              ),
              onTap: () {
                if (!_editing) {
                  setState(() {
                    _editing = true;
                    _suggestionQuery = _controller.text.trim();
                  });
                }
              },
              onChanged: _onChanged,
              onSubmitted: _submit,
            ),
          ),
        ),
      ),
      body: _editing ? _buildSuggestions() : _buildResults(),
      bottomNavigationBar: const MiniPlayer(),
    );
  }

  Widget _buildSuggestions() {
    if (_suggestionQuery.isEmpty) {
      final recents = ref.watch(recentSearchesProvider);
      if (recents.isEmpty) {
        return const Center(child: Text('Search songs, artists, or videos'));
      }
      return ListView(
        children: [
          for (final query in recents)
            ListTile(
              leading: const Icon(Icons.history),
              title: Text(query),
              trailing: IconButton(
                icon: const Icon(Icons.north_west),
                tooltip: 'Use as query',
                onPressed: () => _fill(query),
              ),
              onTap: () => _submit(query),
            ),
          TextButton(
            onPressed: () =>
                unawaited(ref.read(recentSearchesProvider.notifier).clear()),
            child: const Text('Clear search history'),
          ),
        ],
      );
    }

    final suggestions = ref.watch(suggestionsProvider(_suggestionQuery));
    return suggestions.when(
      loading: () => const LinearProgressIndicator(),
      error: (error, _) => const SizedBox.shrink(),
      data: (list) => ListView(
        children: [
          for (final suggestion in list)
            ListTile(
              leading: const Icon(Icons.search),
              title: Text(suggestion),
              trailing: IconButton(
                icon: const Icon(Icons.north_west),
                tooltip: 'Use as query',
                onPressed: () => _fill(suggestion),
              ),
              onTap: () => _submit(suggestion),
            ),
        ],
      ),
    );
  }

  void _fill(String text) {
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _onChanged(text);
  }

  Widget _buildResults() {
    final state = ref.watch(searchProvider);
    final likedIds = <String>{
      for (final v in ref.watch(likedVideosProvider)) v.id,
    };

    if (state.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.error != null) {
      return ErrorView(
        message: 'Search failed.\n${state.error}',
        onRetry: () =>
            unawaited(ref.read(searchProvider.notifier).search(state.query)),
      );
    }
    if (state.items.isEmpty) {
      return const Center(child: Text('No results'));
    }

    return ListView.builder(
      controller: _scroll,
      scrollCacheExtent: const ScrollCacheExtent.pixels(700),
      itemCount: state.items.length + (state.loadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= state.items.length) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final video = state.items[index];
        return VideoCard(
          video: video,
          isLiked: likedIds.contains(video.id),
          onTap: () => playSingleVideo(context, ref, video, audioOnly: false),
          onPlayAudio: () => playSingleVideo(
            context,
            ref,
            video,
            audioOnly: true,
          ),
          onPlayNext: () => playNextVideo(context, ref, video),
          onAddToQueue: () => enqueueVideo(context, ref, video),
          onSaveToPlaylist: () => showSaveToPlaylistSheet(context, ref, video),
          onDownload: () => showDownloadSheet(context, ref, video),
          onToggleLike: () => unawaited(toggleLikeVideo(context, ref, video)),
        );
      },
    );
  }
}
