import 'package:material_ui/material_ui.dart';

import '../core/constants.dart';
import '../core/theme.dart';

/// Custom HmtYT brand badge (monogram H + red play triangle) + bold wordmark.
class HmtLogo extends StatelessWidget {
  const HmtLogo({super.key, this.subtitle});

  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final textColor = Theme.of(context).colorScheme.onSurface;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: Image.asset(
            'assets/icon/hmtyt_icon.png',
            width: 28,
            height: 28,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) => Container(
              width: 28,
              height: 28,
              color: const Color(0xFF161616),
              alignment: Alignment.center,
              child: const Text(
                'H',
                style: TextStyle(
                  color: YtColors.red,
                  fontWeight: FontWeight.w900,
                  fontSize: 18,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          AppConstants.appName,
          style: TextStyle(
            color: textColor,
            fontSize: 20,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.7,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(width: 5),
          Text(
            subtitle!,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 17,
              fontWeight: FontWeight.w500,
              letterSpacing: -0.3,
            ),
          ),
        ],
      ],
    );
  }
}

/// Deterministic colored circular channel avatar with the channel's initial.
class ChannelAvatar extends StatelessWidget {
  const ChannelAvatar({super.key, required this.channel, this.radius = 18});

  final String channel;
  final double radius;

  static const List<Color> _palette = <Color>[
    Color(0xFFE53935),
    Color(0xFF8E24AA),
    Color(0xFF3949AB),
    Color(0xFF1E88E5),
    Color(0xFF00897B),
    Color(0xFF43A047),
    Color(0xFFFB8C00),
    Color(0xFFD81B60),
  ];

  @override
  Widget build(BuildContext context) {
    final trimmed = channel.trim();
    final letter = trimmed.isEmpty ? 'H' : trimmed.substring(0, 1).toUpperCase();
    var hash = 0;
    for (final code in trimmed.codeUnits) {
      hash = (hash * 31 + code) & 0x7FFFFFFF;
    }
    final bg = _palette[hash % _palette.length];
    return CircleAvatar(
      radius: radius,
      backgroundColor: bg,
      child: Text(
        letter,
        style: TextStyle(
          color: Colors.white,
          fontSize: radius * 0.82,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Horizontal YouTube-style category/mood filter chips.
class CategoryChipBar extends StatelessWidget {
  const CategoryChipBar({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final unselectedBg = isDark ? YtColors.darkChip : YtColors.lightChip;
    final unselectedFg = isDark ? YtColors.darkText : YtColors.lightText;
    final selectedBg = isDark ? YtColors.darkText : YtColors.lightText;
    final selectedFg = isDark ? YtColors.darkBg : YtColors.lightBg;

    return SizedBox(
      height: 46,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        scrollDirection: Axis.horizontal,
        itemCount: labels.length,
        separatorBuilder: (context, index) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final selected = index == selectedIndex;
          return Material(
            color: selected ? selectedBg : unselectedBg,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => onSelected(index),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Center(
                  child: Text(
                    labels[index],
                    style: TextStyle(
                      color: selected ? selectedFg : unselectedFg,
                      fontSize: 13.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
