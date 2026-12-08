import 'package:path/path.dart' as p;

final class WindowsPath {
  WindowsPath._(this.value);

  factory WindowsPath.parse(String input, {bool localOnly = false}) {
    final path = input.replaceAll('/', r'\');
    final local = RegExp(r'^[A-Za-z]:\\').hasMatch(path);
    final unc = RegExp(r'^\\\\[^\\]+\\[^\\]+(?:\\|$)').hasMatch(path);
    if (!local && (!unc || localOnly)) {
      throw const FormatException('Informe um caminho Windows absoluto.');
    }
    final parts = (local ? path.substring(3) : path.substring(2)).split(r'\');
    for (final part in parts) {
      if (part.isEmpty || part == '.' || part == '..') continue;
      if (part.endsWith('.') ||
          part.endsWith(' ') ||
          RegExp(r'[<>:"|?*\x00-\x1f]').hasMatch(part) ||
          RegExp(
            r'^(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$)',
            caseSensitive: false,
          ).hasMatch(part)) {
        throw const FormatException('O caminho contém um componente inválido.');
      }
    }
    if (!local &&
        (parts[0] == '.' ||
            parts[0] == '..' ||
            parts[1] == '.' ||
            parts[1] == '..')) {
      throw const FormatException(
        'Informe um compartilhamento Windows válido.',
      );
    }
    return WindowsPath._(p.windows.normalize(path));
  }

  final String value;
  String get identity => value.toLowerCase();
}
