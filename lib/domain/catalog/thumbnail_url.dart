const _thumbnailHosts = {
  'i.ytimg.com',
  'i1.ytimg.com',
  'i2.ytimg.com',
  'i3.ytimg.com',
  'i4.ytimg.com',
  'img.youtube.com',
};

final _thumbnailAddress = RegExp(
  r'^https://([a-z0-9.]+)(/[a-z0-9._~/-]+)(?:[?#].*)?$',
  caseSensitive: false,
);
final _invalidAddressCharacter = RegExp(r'[\x00-\x20\x7f\\]');

/// Canonical address suitable for persistence, cache keys and anonymous HTTP.
Uri? approvedThumbnailUrl(Object? input) {
  final value = switch (input) {
    final String text => text,
    final Uri uri => uri.toString(),
    _ => null,
  };
  if (value == null ||
      value.length > 2048 ||
      _invalidAddressCharacter.hasMatch(value)) {
    return null;
  }
  final match = _thumbnailAddress.firstMatch(value);
  if (match == null) return null;

  final host = match[1]!.toLowerCase();
  final path = match[2]!;
  if (!_thumbnailHosts.contains(host) ||
      path
          .split('/')
          .skip(1)
          .any((part) => part.isEmpty || part == '.' || part == '..')) {
    return null;
  }
  return Uri(scheme: 'https', host: host, path: path);
}
