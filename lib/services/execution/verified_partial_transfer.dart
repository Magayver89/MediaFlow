import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/execution/execution.dart';
import '../../domain/execution/partial_transfer.dart';
import '../process/process_runner.dart';
import 'windows_publication.dart';

Map<String, RemoteRepresentation> directRepresentations(Object? formats) {
  if (formats is! List) return {};
  final direct = <String, RemoteRepresentation>{};
  for (final item in formats.whereType<Map>()) {
    final id = item['format_id'];
    final size = item['filesize'];
    final validator = item['etag'];
    final raw = item['url'];
    final uri = raw is String && raw.length <= 8192 ? Uri.tryParse(raw) : null;
    if (id is! String ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,47}$').hasMatch(id) ||
        item['protocol'] != 'https' ||
        item['has_drm'] == true ||
        size is! int ||
        size <= 0 ||
        size > 64 * (1 << 30) ||
        validator is! String ||
        !RegExp(r'^"[\x21\x23-\x7e]{1,128}"$').hasMatch(validator) ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        !uri.host.endsWith('.googlevideo.com') ||
        uri.path != '/videoplayback' ||
        uri.hasFragment) {
      continue;
    }
    final fingerprint = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              id,
              uri.toString(),
              validator,
              size,
              item['vcodec'],
              item['acodec'],
              item['height'],
            ]),
          ),
        )
        .toString();
    direct[id] = (
      endpoint: uri,
      validator: validator,
      length: size,
      fingerprint: fingerprint,
    );
  }
  return direct;
}

abstract interface class VerifiedPartialTransfer {
  Future<void> transfer(
    WindowsStage stage,
    RemoteRepresentation origin,
    WindowsPath incomplete,
    WindowsPath file,
    ArtifactStamp? copied,
    ProcessCancellation signal,
    void Function(int, int) progress,
    void Function(ArtifactStamp) onInterrupted,
  );
}

final class HttpVerifiedPartialTransfer implements VerifiedPartialTransfer {
  const HttpVerifiedPartialTransfer();

  @override
  Future<void> transfer(
    WindowsStage stage,
    RemoteRepresentation origin,
    WindowsPath incomplete,
    WindowsPath file,
    ArtifactStamp? copied,
    ProcessCancellation signal,
    void Function(int, int) progress,
    void Function(ArtifactStamp) onInterrupted,
  ) async {
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 10);
    final detach = signal.listen(() => client.close(force: true));
    try {
      final request = await client
          .getUrl(origin.endpoint)
          .timeout(const Duration(seconds: 15));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final already = copied?.bytes ?? 0;
      request.headers.set('If-Match', origin.validator);
      if (already > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$already-');
        request.headers.set('If-Range', origin.validator);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode == 429 || response.statusCode == 503) {
        final limit = response.headers.value('retry-after');
        final deadline = limit == null ? null : _deadline(limit);
        throw ExecutionFailure(
          deadline == null
              ? response.statusCode == 429
                    ? ExecutionIssue.rateLimit
                    : ExecutionIssue.network
              : ExecutionIssue.providerLimit,
          null,
          deadline,
        );
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const ExecutionFailure(ExecutionIssue.authentication);
      }
      if (response.statusCode == 404 || response.statusCode == 410) {
        throw const ExecutionFailure(ExecutionIssue.unavailable);
      }
      final hasValidator =
          response.headers.value(HttpHeaders.etagHeader) == origin.validator;
      final coding = response.headers.value(HttpHeaders.contentEncodingHeader);
      if (!hasValidator ||
          (coding != null && coding != 'identity') ||
          response.contentLength != origin.length - already ||
          (already == 0
              ? response.statusCode != HttpStatus.ok
              : response.statusCode != HttpStatus.partialContent ||
                    response.headers.value(HttpHeaders.contentRangeHeader) !=
                        'bytes $already-${origin.length - 1}/${origin.length}')) {
        throw const ExecutionFailure(
          ExecutionIssue.changed,
          'O servidor não confirmou os mesmos bytes para a retomada.',
        );
      }
      await stage.appendVerifiedTransfer(
        incomplete,
        file,
        copied,
        response.timeout(const Duration(seconds: 30)),
        origin.length,
        signal,
        progress,
        onInterrupted,
      );
    } on TimeoutException {
      if (signal.isCancelled) {
        throw const ExecutionFailure(ExecutionIssue.cancelled);
      }
      throw const ExecutionFailure(ExecutionIssue.interrupted);
    } on SocketException {
      if (signal.isCancelled) {
        throw const ExecutionFailure(ExecutionIssue.cancelled);
      }
      throw const ExecutionFailure(ExecutionIssue.interrupted);
    } on HttpException {
      if (signal.isCancelled) {
        throw const ExecutionFailure(ExecutionIssue.cancelled);
      }
      throw const ExecutionFailure(ExecutionIssue.interrupted);
    } finally {
      detach();
      client.close(force: true);
    }
  }
}

DateTime? _deadline(String value) {
  final seconds = RegExp(r'^\d{1,10}$').hasMatch(value)
      ? int.tryParse(value)
      : null;
  if (seconds != null) return DateTime.now().add(Duration(seconds: seconds));
  try {
    return HttpDate.parse(value);
  } on HttpException {
    return null;
  } on FormatException {
    return null;
  }
}
