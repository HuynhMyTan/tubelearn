/// `75s` -> `1:15`, `3725s` -> `1:02:05`. Returns an empty string for `null`.
String formatDuration(Duration? duration) {
  if (duration == null) return '';
  final total = duration.inSeconds < 0 ? 0 : duration.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    final mm = minutes.toString().padLeft(2, '0');
    return '$hours:$mm:$ss';
  }
  return '$minutes:$ss';
}

/// `1234` -> `1.2K views`, `2500000` -> `2.5M views`.
String formatViews(int views) {
  String compact(double value, String suffix) {
    var text = value >= 100 ? value.toStringAsFixed(0) : value.toStringAsFixed(1);
    if (text.endsWith('.0')) text = text.substring(0, text.length - 2);
    return '$text$suffix views';
  }

  if (views >= 1000000000) return compact(views / 1000000000, 'B');
  if (views >= 1000000) return compact(views / 1000000, 'M');
  if (views >= 1000) return compact(views / 1000, 'K');
  return '$views views';
}
