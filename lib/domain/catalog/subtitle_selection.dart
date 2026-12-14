import 'metadata.dart';

typedef SubtitleTrack = ({String language, bool automatic});

bool validSubtitleLanguage(String value) =>
    RegExp(r'^[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8}){0,4}$').hasMatch(value);

List<SubtitleTrack> subtitleTracks(VideoMetadata video) {
  List<String> safe(List<String>? values) {
    final languages = <String, String>{};
    for (final value in values ?? const <String>[]) {
      if (validSubtitleLanguage(value)) {
        languages.putIfAbsent(value.toLowerCase(), () => value);
      }
    }
    return languages.values.toList();
  }

  return [
    for (final id in safe(video.officialLanguages))
      (language: id, automatic: false),
    for (final id in safe(video.automaticLanguages))
      (language: id, automatic: true),
  ];
}

SubtitleTrack? chooseSubtitle(
  VideoMetadata video, {
  String? explicit,
  bool allowAutomatic = false,
}) {
  final available = subtitleTracks(video);
  if (explicit != null && !validSubtitleLanguage(explicit)) return null;
  for (final automatic in [false, if (allowAutomatic) true]) {
    final tracks = available.where((track) => track.automatic == automatic);
    for (final language
        in explicit == null
            ? ['pt-br', 'pt', 'en', 'es']
            : [explicit.toLowerCase()]) {
      for (final track in tracks) {
        final code = track.language.toLowerCase();
        if (code == language) return track;
      }
      if (explicit == null && !language.contains('-')) {
        for (final track in tracks) {
          if (track.language.toLowerCase().startsWith('$language-')) {
            return track;
          }
        }
      }
    }
    if (explicit == null && tracks.isNotEmpty) return tracks.first;
  }
  return null;
}
