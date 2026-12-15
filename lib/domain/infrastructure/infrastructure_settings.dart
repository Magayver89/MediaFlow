import '../../core/windows_path.dart';

enum EngineKind {
  ytDlp('yt-dlp'),
  ffmpeg('ffmpeg'),
  ffprobe('ffprobe'),
  deno('Deno');

  const EngineKind(this.label);
  final String label;
  String get executable => switch (this) {
    EngineKind.ytDlp => 'yt-dlp.exe',
    EngineKind.ffmpeg => 'ffmpeg.exe',
    EngineKind.ffprobe => 'ffprobe.exe',
    EngineKind.deno => 'deno.exe',
  };
}

enum InfrastructurePath {
  destination,
  engineDirectory,
  ytDlp,
  ffmpeg,
  ffprobe,
  deno,
}

final class InfrastructureSettings {
  InfrastructureSettings([
    Map<InfrastructurePath, WindowsPath> paths = const {},
    Set<EngineKind> managed = const {},
  ]) : paths = Map.unmodifiable(paths),
       managed = Set.unmodifiable(managed);

  final Map<InfrastructurePath, WindowsPath> paths;
  final Set<EngineKind> managed;
  WindowsPath? get destination => paths[InfrastructurePath.destination];
  WindowsPath? get engineDirectory => paths[InfrastructurePath.engineDirectory];
  WindowsPath? executable(EngineKind kind) =>
      paths[InfrastructurePath.values.byName(kind.name)];
}

abstract interface class InfrastructureSettingsRepository {
  Future<InfrastructureSettings> load();
  Future<void> setPath(InfrastructurePath key, WindowsPath? path);
}
