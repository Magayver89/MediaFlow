import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../domain/catalog/thumbnail_url.dart';
import '../process/process_runner.dart';

final class ThumbnailSource {
  const ThumbnailSource({this.openClient});

  final HttpClient Function()? openClient;
  static const _maxBytes = 5 * 1024 * 1024;
  static const _idle = Duration(seconds: 8);

  Future<Uint8List?> fetch(
    Object? address, {
    ProcessCancellation? cancellation,
  }) async {
    final uri = approvedThumbnailUrl(address);
    if (uri == null || cancellation?.isCancelled == true) return null;

    final client = (openClient?.call() ?? HttpClient())
      ..connectionTimeout = _idle
      ..findProxy = (_) => 'DIRECT';
    final unsubscribe = cancellation?.listen(() => client.close(force: true));
    final deadline = Timer(
      const Duration(seconds: 15),
      () => client.close(force: true),
    );
    try {
      final request = await client.getUrl(uri).timeout(_idle);
      request.followRedirects = false;
      final response = await request.close().timeout(_idle);
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength > _maxBytes) {
        return null;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(_idle)) {
        if (bytes.length + chunk.length > _maxBytes) return null;
        bytes.add(chunk);
      }
      final image = bytes.takeBytes();
      return cancellation?.isCancelled != true && _hasImageHeader(image)
          ? image
          : null;
    } on IOException {
      return null;
    } on TimeoutException {
      return null;
    } finally {
      deadline.cancel();
      unsubscribe?.call();
      client.close(force: true);
    }
  }

  bool _hasImageHeader(Uint8List bytes) =>
      bytes.length >= 12 &&
      ((bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff) ||
          (bytes[0] == 0x89 &&
              String.fromCharCodes(bytes.getRange(1, 8)) == 'PNG\r\n\x1a\n') ||
          (String.fromCharCodes(bytes.getRange(0, 4)) == 'RIFF' &&
              String.fromCharCodes(bytes.getRange(8, 12)) == 'WEBP'));
}
