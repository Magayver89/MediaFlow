import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/data/file_appearance_repository.dart';
import 'package:mediaflow/domain/settings/appearance_preference.dart';

void main() {
  late Directory temp;
  late Directory directory;
  late FileAppearanceRepository repository;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('mediaflow-settings-');
    directory = Directory.fromUri(temp.uri.resolve('Preferências/'));
    repository = FileAppearanceRepository(directory);
  });

  tearDown(() => temp.delete(recursive: true));

  test('usa o tema do sistema antes de existir uma preferência', () async {
    expect(await repository.read(), AppearancePreference.system);
    expect(await directory.exists(), isFalse);
  });

  test('persiste e atualiza os três modos entre instâncias', () async {
    for (final mode in [
      AppearancePreference.dark,
      AppearancePreference.light,
      AppearancePreference.system,
    ]) {
      await repository.save(mode);
      expect(await FileAppearanceRepository(directory).read(), mode);
    }
    final files = await directory.list().toList();
    expect(files, hasLength(1));
    expect(files.single, isA<File>());
  });

  test('usa o tema do sistema para valores desconhecidos', () async {
    await directory.create();
    final file = File.fromUri(directory.uri.resolve('appearance.txt'));
    await file.writeAsString('valor-desconhecido');
    expect(await repository.read(), AppearancePreference.system);
    await file.writeAsBytes([0xff]);
    expect(await repository.read(), AppearancePreference.system);
  });

  test('propaga falha de gravação e preserva o destino', () async {
    final obstruction = Directory.fromUri(
      directory.uri.resolve('appearance.txt/'),
    );
    await obstruction.create(recursive: true);
    await expectLater(
      repository.save(AppearancePreference.dark),
      throwsA(isA<FileSystemException>()),
    );
    expect(await obstruction.exists(), isTrue);
    expect(await directory.list().length, 1);
  });
}
