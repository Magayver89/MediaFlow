import 'dart:io';

import 'package:path/path.dart' as p;

/// The self-contained CLI already carries its script and native assets.
List<String> get currentTestProgram {
  final executable = p.basename(Platform.resolvedExecutable).toLowerCase();
  return {'dart.exe', 'dartvm.exe'}.contains(executable)
      ? [
          '--packages=.dart_tool/package_config.json',
          Platform.script.toFilePath(),
        ]
      : const [];
}

bool isWithinTestTemp(String profile) {
  try {
    final base = Directory.systemTemp.resolveSymbolicLinksSync();
    final actual = Directory(profile).resolveSymbolicLinksSync();
    return p.windows.isWithin(base, actual);
  } on FileSystemException {
    return false;
  }
}
