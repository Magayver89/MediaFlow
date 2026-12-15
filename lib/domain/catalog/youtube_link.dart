enum QueryKind { video, playlist }

enum LinkProblem { invalid, domain }

final class LinkFailure implements Exception {
  const LinkFailure(this.problem);
  final LinkProblem problem;
}

final class YoutubeLink {
  const YoutubeLink._(this.videoId, this.playlistId);

  static final _video = RegExp(r'^[A-Za-z0-9_-]{11}$');
  static final _playlist = RegExp(r'^[A-Za-z0-9_-]{2,128}$');
  static const _hosts = {
    'youtube.com',
    'www.youtube.com',
    'm.youtube.com',
    'music.youtube.com',
    'youtu.be',
  };

  final String? videoId;
  final String? playlistId;
  bool get isMixed => videoId != null && playlistId != null;

  String get canonical => isMixed
      ? Uri.https('www.youtube.com', '/watch', {
          'v': videoId!,
          'list': playlistId!,
        }).toString()
      : target(
          videoId == null ? QueryKind.playlist : QueryKind.video,
        ).toString();

  static bool validVideoId(String? value) =>
      value != null && _video.hasMatch(value);

  factory YoutubeLink.parse(String value) {
    final text = value.trim();
    const invalid = LinkFailure(LinkProblem.invalid);
    if (text.length > 4096 || RegExp(r'[\s\\\x00-\x1f\x7f]').hasMatch(text)) {
      throw invalid;
    }
    final uri = Uri.tryParse(text);
    if (uri == null ||
        !{'https', 'http'}.contains(uri.scheme) ||
        !uri.hasAuthority ||
        uri.authority.contains('@') ||
        uri.hasPort) {
      throw invalid;
    }
    if (!_hosts.contains(uri.host)) throw const LinkFailure(LinkProblem.domain);
    try {
      final params = uri.queryParametersAll;
      if ((params['v']?.length ?? 0) > 1 || (params['list']?.length ?? 0) > 1) {
        throw invalid;
      }
      final list = params['list']?.single;
      final queryVideo = params['v']?.single;
      final parts = uri.pathSegments;
      final short = uri.host == 'youtu.be';
      final String? video;
      if (short && parts.length == 1 && queryVideo == null) {
        video = parts.single;
      } else if (!short && uri.path == '/watch') {
        video = queryVideo;
        if (video == null) throw invalid;
      } else if (!short &&
          parts.length == 2 &&
          {'shorts', 'live'}.contains(parts.first) &&
          queryVideo == null) {
        video = parts.last;
      } else if (!short &&
          uri.path == '/playlist' &&
          queryVideo == null &&
          list != null) {
        video = null;
      } else {
        throw invalid;
      }
      if ((video != null && !validVideoId(video)) ||
          (list != null && !_playlist.hasMatch(list))) {
        throw invalid;
      }
      return YoutubeLink._(video, list);
    } on FormatException {
      throw invalid;
    }
  }

  Uri target(QueryKind kind) => switch (kind) {
    QueryKind.video when videoId != null => Uri.https(
      'www.youtube.com',
      '/watch',
      {'v': videoId!},
    ),
    QueryKind.playlist when playlistId != null => Uri.https(
      'www.youtube.com',
      '/playlist',
      {'list': playlistId!},
    ),
    _ => throw const LinkFailure(LinkProblem.invalid),
  };
}
