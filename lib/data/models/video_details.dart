import 'video_item.dart';

class VideoComment {
  const VideoComment({
    required this.author,
    required this.text,
    required this.publishedTime,
    this.likeCount = 0,
    this.isHearted = false,
  });

  final String author;
  final String text;
  final String publishedTime;
  final int likeCount;
  final bool isHearted;
}

class VideoDetails {
  const VideoDetails({
    required this.video,
    required this.description,
    this.likeCount,
    this.related = const <VideoItem>[],
    this.comments = const <VideoComment>[],
    this.totalComments = 0,
  });

  final VideoItem video;
  final String description;
  final int? likeCount;
  final List<VideoItem> related;
  final List<VideoComment> comments;
  final int totalComments;
}
