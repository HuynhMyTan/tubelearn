import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/permissions.dart';
import '../home/home_screen.dart';
import '../library/library_screen.dart';
import '../music/music_screen.dart';
import '../player/mini_player.dart';

/// Main YouTube-style app shell with 3 persistent tabs (Home, Music, Library)
/// and a docked MiniPlayer sitting right above the bottom navigation bar.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _tabIndex = 0;

  static const List<Widget> _screens = <Widget>[
    HomeScreen(),
    MusicScreen(),
    LibraryScreen(),
  ];

  @override
  void initState() {
    super.initState();
    unawaited(ensureNotificationPermission());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _tabIndex,
        children: _screens,
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const MiniPlayer(includeBottomSafeArea: false),
          const Divider(height: 1, thickness: 0.5),
          NavigationBar(
            selectedIndex: _tabIndex,
            onDestinationSelected: (i) => setState(() => _tabIndex = i),
            destinations: const <NavigationDestination>[
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_filled),
                label: 'Home',
              ),
              NavigationDestination(
                icon: Icon(Icons.music_note_outlined),
                selectedIcon: Icon(Icons.music_note_rounded),
                label: 'Music',
              ),
              NavigationDestination(
                icon: Icon(Icons.video_library_outlined),
                selectedIcon: Icon(Icons.video_library_rounded),
                label: 'Library',
              ),
            ],
          ),
        ],
      ),
    );
  }
}
