import 'dart:convert';
import 'dart:io';

import '../domain/settings/appearance_preference.dart';
import '../domain/settings/appearance_repository.dart';

final class FileAppearanceRepository implements AppearanceRepository {
  FileAppearanceRepository(this._directory);

  factory FileAppearanceRepository.windows() {
    final path = Platform.environment['LOCALAPPDATA'];
    if (path == null || path.isEmpty || !Directory(path).isAbsolute) {
      throw StateError('Diretório local de aplicativos indisponível.');
    }
    return FileAppearanceRepository(
      Directory.fromUri(Directory(path).uri.resolve('MediaFlow/')),
    );
  }

  final Directory _directory;

  File get _file => File.fromUri(_directory.uri.resolve('appearance.txt'));

  @override
  Future<AppearancePreference> read() async {
    try {
      final value = await _file.readAsString(
        encoding: const Utf8Codec(allowMalformed: true),
      );
      return switch (value.trim()) {
        'light' => AppearancePreference.light,
        'dark' => AppearancePreference.dark,
        _ => AppearancePreference.system,
      };
    } on PathNotFoundException {
      return AppearancePreference.system;
    }
  }

  @override
  Future<void> save(AppearancePreference preference) async {
    await _directory.create(recursive: true);
    final staging = await _directory.createTemp('.appearance-');
    final pending = File.fromUri(staging.uri.resolve('appearance.txt'));
    try {
      await pending.writeAsString(preference.name, flush: true);
      await pending.rename(_file.path);
    } finally {
      // Uma falha de limpeza não muda o resultado da publicação.
      try {
        if (await pending.exists()) await pending.delete();
        await staging.delete();
      } on FileSystemException {
        // O diretório temporário não é consultado na leitura da preferência.
      }
    }
  }
}
