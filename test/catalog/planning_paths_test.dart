import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/services/catalog/windows_planning_paths.dart';
import 'package:path/path.dart' as p;

void main() {
  test('valida a sintaxe UNC sem abrir compartilhamentos de rede', () {
    final root = WindowsPath.parse(r'\\server\share\Álbum');
    final equivalent = WindowsPath.parse(r'\\SERVER\SHARE\ÁLBUM');
    expect(root.identity, equivalent.identity);
    expect(
      () => WindowsPath.parse(r'\\server\share', localOnly: true),
      throwsFormatException,
    );
    expect(() => WindowsPath.parse(r'\\server'), throwsFormatException);
  });

  test('preserva Unicode e espaços e ajusta incompatibilidades do Windows', () {
    expect(
      safeWindowsName('Raça Negra - Cheia de Manias 🎵'),
      'Raça Negra - Cheia de Manias 🎵',
    );
    expect(safeWindowsName('CON.txt'), '_CON.txt');
    expect(safeWindowsName('COM¹'), '_COM¹');
    expect(safeWindowsName('LPT0'), 'LPT0');
    expect(safeWindowsName('CON .txt'), '_CON .txt');
    expect(safeWindowsName('a:b/c*?<>." '), 'a-b-c----.-');
    expect(safeWindowsName('A... '), 'A');
    for (final invalid in ['', '.', '..', 'Z' * 256]) {
      expect(() => safeWindowsName(invalid), throwsFormatException);
    }
    expect(
      () => safeWindowsName(r'..\externo', explicit: true),
      throwsFormatException,
    );
  });

  test(
    'plano preserva título e extensão e não cria o diretório',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'mediaflow-plan-path-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final dest = WindowsPath.parse(temp.path);
      const paths = WindowsPlanningPaths();
      final plan = await paths.file(dest, 'Álbum', 'Raça Negra 🎵', 'mp4');
      expect(p.windows.basename(plan.file.value), 'Raça Negra 🎵.mp4');
      expect(p.windows.basename(plan.directory.value), 'Álbum');
      expect(await Directory(plan.directory.value).exists(), isFalse);
      final individual = await paths.file(dest, null, 'Raça Negra 🎵', 'mp3');
      expect(individual.directory.identity, dest.identity);
      expect(individual.file.value, endsWith('Raça Negra 🎵.mp3'));
      final alternateCase = await paths.file(
        dest,
        null,
        'RAÇA NEGRA 🎵',
        'mp3',
      );
      expect(alternateCase.fileKey, individual.fileKey);
      await expectLater(
        paths.file(dest, null, 'Z' * 255, 'mp4'),
        throwsFormatException,
      );
      await expectLater(
        paths.directory(dest, r'..\escapa'),
        throwsFormatException,
      );
    },
    skip: !Platform.isWindows,
  );

  test(
    'resolve junction interna, bloqueia escapes e compara hard links',
    () async {
      final temp = await Directory.systemTemp.createTemp('mediaflow-alias-');
      addTearDown(() => temp.delete(recursive: true));
      final root = await Directory(p.join(temp.path, 'root')).create();
      final inside = await Directory(p.join(root.path, 'real')).create();
      final outside = await Directory(p.join(temp.path, 'outside')).create();
      final media = File(p.join(inside.path, 'A.mp4'))
        ..writeAsStringSync('fixture');
      final alias = p.join(root.path, 'alias');
      final escape = p.join(root.path, 'escape');
      final hard = p.join(inside.path, 'B.mp4');
      final shell = p.join(
        Platform.environment['SystemRoot']!,
        'System32',
        'WindowsPowerShell',
        'v1.0',
        'powershell.exe',
      );
      final created = await Process.run(
        shell,
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'$ErrorActionPreference="Stop"; New-Item -ItemType Junction -Path $env:MF_ALIAS -Target $env:MF_INSIDE | Out-Null; '
              r'New-Item -ItemType Junction -Path $env:MF_ESCAPE -Target $env:MF_OUTSIDE | Out-Null; '
              r'New-Item -ItemType HardLink -Path $env:MF_HARD -Target $env:MF_ORIG | Out-Null',
        ],
        environment: {
          'MF_ALIAS': alias,
          'MF_INSIDE': inside.path,
          'MF_ESCAPE': escape,
          'MF_OUTSIDE': outside.path,
          'MF_HARD': hard,
          'MF_ORIG': media.path,
        },
      );
      expect(created.exitCode, 0, reason: created.stderr.toString());
      const paths = WindowsPlanningPaths();
      final dest = WindowsPath.parse(root.path);
      final direct = await paths.file(dest, 'real', 'A', 'mp4');
      final equivalent = await paths.file(dest, 'alias', 'A', 'mp4');
      final other = await paths.file(dest, 'real', 'B', 'mp4');
      expect(direct.directoryKey, equivalent.directoryKey);
      expect(direct.fileKey, equivalent.fileKey);
      expect(direct.physicalFileKey, other.physicalFileKey);
      expect(direct.physicalFileKey, startsWith('file-id:'));
      await expectLater(
        paths.file(dest, 'escape', 'A', 'mp4'),
        throwsFormatException,
      );
      expect(await media.readAsString(), 'fixture');
      expect(await File(hard).readAsString(), 'fixture');
    },
    skip: !Platform.isWindows,
  );
}
