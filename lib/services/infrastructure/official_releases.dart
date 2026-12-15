import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../core/windows_path.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../execution/windows_publication.dart';
import '../process/process_runner.dart';

enum UpdateComponent {
  ytDlp('yt-dlp', 'yt-dlp/yt-dlp', [EngineKind.ytDlp]),
  ffmpeg('FFmpeg e FFprobe', 'GyanD/codexffmpeg', [
    EngineKind.ffmpeg,
    EngineKind.ffprobe,
  ]),
  deno('Deno', 'denoland/deno', [EngineKind.deno]),
  mediaFlow('MediaFlow', 'Magayver89/MediaFlow', []);

  const UpdateComponent(this.label, this.repository, this.engines);
  final String label;
  final String repository;
  final List<EngineKind> engines;

  String? assetFor(String version) => switch (this) {
    ytDlp => 'yt-dlp.exe',
    ffmpeg => 'ffmpeg-$version-essentials_build.zip',
    deno => 'deno-x86_64-pc-windows-msvc.zip',
    mediaFlow => 'MediaFlow-Windows-x64.zip',
  };
}

enum UpdateProblem {
  originalChanged(
    'A configuração original ou seus executáveis mudaram. A seleção atual foi preservada.',
  ),
  network('Não foi possível consultar a origem oficial.'),
  cancelled('Operação cancelada.'),
  incompatible('A versão ou o pacote é incompatível com Windows x64.'),
  integrity('Não foi possível comprovar a integridade do pacote.'),
  signature(
    'A assinatura exigida ainda não pode ser verificada neste ambiente.',
  ),
  space('O espaço livre para preparar a atualização é insuficiente.'),
  unavailable('Nenhuma versão oficial verificável está disponível.'),
  downgrade('A versão disponível não é mais recente do que a instalada.'),
  pending('Existe uma atualização com recuperação pendente.'),
  health('A versão candidata falhou nas verificações locais.');

  const UpdateProblem(this.label);
  final String label;
}

final class UpdateFailure implements Exception {
  const UpdateFailure(this.problem);
  final UpdateProblem problem;
}

typedef OfficialRelease = ({
  UpdateComponent component,
  String version,
  String tag,
  DateTime publishedAt,
  String? asset,
  String? sha256,
  int? size,
});

int? compareStableVersions(String available, String installed) {
  List<int>? fields(String version) {
    final match = RegExp(
      r'^v?(\d{1,5})\.(\d{1,5})(?:\.(\d{1,5}))?(?:-essentials_build(?:-www\.gyan\.dev)?)?$',
    ).firstMatch(version);
    if (match == null) return null;
    return [
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3] ?? '0'),
    ];
  }

  final first = fields(available);
  final second = fields(installed);
  if (first == null || second == null) return null;
  for (var i = 0; i < first.length; i++) {
    final comparison = first[i].compareTo(second[i]);
    if (comparison != 0) return comparison;
  }
  return 0;
}

OfficialRelease? parseOfficialRelease(
  UpdateComponent component,
  Object? payload,
) {
  if (payload is! Map<String, dynamic> ||
      payload['draft'] != false ||
      payload['prerelease'] != false ||
      payload['tag_name'] is! String ||
      payload['published_at'] is! String) {
    return null;
  }
  final tag = payload['tag_name'] as String;
  final version = tag.replaceFirst(RegExp(r'^v'), '');
  if (!RegExp(r'^\d{1,5}\.\d{1,5}(?:\.\d{1,5})?$').hasMatch(version)) {
    return null;
  }
  final publishedAt = DateTime.tryParse(payload['published_at'] as String);
  if (publishedAt == null) return null;
  final name = component.assetFor(version);
  if (name == null) {
    return (
      component: component,
      version: version,
      tag: tag,
      publishedAt: publishedAt,
      asset: null,
      sha256: null,
      size: null,
    );
  }
  final assets = payload['assets'];
  if (assets is! List || assets.length > 200) return null;
  final expected = Uri.https(
    'github.com',
    '/${component.repository}/releases/download/$tag/$name',
  );
  final asset = assets
      .whereType<Map>()
      .where((asset) => asset['name'] == name)
      .singleOrNull;
  if (asset == null ||
      asset['state'] != 'uploaded' ||
      asset['browser_download_url'] != expected.toString()) {
    return null;
  }
  final hash = asset['digest'];
  final size = asset['size'];
  if (hash is! String ||
      !RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(hash) ||
      size is! int ||
      size <= 0 ||
      size > OfficialReleases.maxPackageBytes) {
    throw const UpdateFailure(UpdateProblem.integrity);
  }
  return (
    component: component,
    version: version,
    tag: tag,
    publishedAt: publishedAt,
    asset: name,
    sha256: hash.substring(7),
    size: size,
  );
}

abstract interface class ReleaseSource {
  Future<OfficialRelease?> latest(
    UpdateComponent component,
    ProcessCancellation signal,
  );
  Future<void> download(
    OfficialRelease release,
    File output,
    ProcessCancellation signal,
    void Function(int, int) progress,
  );
  Future<List<int>> ytDlpSignatureFile(
    OfficialRelease release,
    String name,
    ProcessCancellation signal,
  );
}

final class OfficialReleases implements ReleaseSource {
  const OfficialReleases();
  static const maxPackageBytes = 192 * 1024 * 1024;
  static const _apiLimit = 1024 * 1024;
  static const _wait = Duration(seconds: 30);

  @override
  Future<List<int>> ytDlpSignatureFile(
    OfficialRelease release,
    String name,
    ProcessCancellation signal,
  ) => _client(signal, (client) async {
    if (release.component != UpdateComponent.ytDlp ||
        !RegExp(r'^\d{4}\.\d{1,2}\.\d{1,2}$').hasMatch(release.tag) ||
        !{'public.key', 'SHA2-256SUMS', 'SHA2-256SUMS.sig'}.contains(name)) {
      throw const UpdateFailure(UpdateProblem.signature);
    }
    final uri = name == 'public.key'
        ? Uri.https(
            'raw.githubusercontent.com',
            '/yt-dlp/yt-dlp/master/public.key',
          )
        : Uri.https(
            'github.com',
            '/yt-dlp/yt-dlp/releases/download/${release.tag}/$name',
          );
    final response = await _asset(client, uri);
    if (response.statusCode != HttpStatus.ok) {
      throw const UpdateFailure(UpdateProblem.signature);
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(_wait)) {
      if (bytes.length + chunk.length > 32768) {
        throw const UpdateFailure(UpdateProblem.signature);
      }
      bytes.addAll(chunk);
    }
    return bytes;
  });

  @override
  Future<OfficialRelease?> latest(
    UpdateComponent component,
    ProcessCancellation signal,
  ) => _client(signal, (client) async {
    final uri = Uri.https(
      'api.github.com',
      '/repos/${component.repository}/releases/latest',
    );
    final response = await _get(client, uri);
    if (response.statusCode == HttpStatus.notFound) return null;
    if (response.statusCode != HttpStatus.ok) {
      throw const UpdateFailure(UpdateProblem.network);
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(_wait)) {
      if (bytes.length + chunk.length > _apiLimit) {
        throw const UpdateFailure(UpdateProblem.integrity);
      }
      bytes.addAll(chunk);
    }
    return parseOfficialRelease(component, jsonDecode(utf8.decode(bytes)));
  });

  @override
  Future<void> download(
    OfficialRelease release,
    File output,
    ProcessCancellation signal,
    void Function(int, int) progress,
  ) => downloadRegistered(release, output, signal, progress);

  Future<void> downloadRegistered(
    OfficialRelease release,
    File output,
    ProcessCancellation signal,
    void Function(int, int) progress, {
    Future<void> Function(String)? register,
  }) => _client(signal, (client) async {
    final size = release.size;
    final expected = release.sha256;
    if (size == null ||
        expected == null ||
        size <= 0 ||
        size > maxPackageBytes ||
        release.asset == null ||
        release.asset != release.component.assetFor(release.version) ||
        !RegExp(r'^v?\d{1,5}\.\d{1,5}(?:\.\d{1,5})?$').hasMatch(release.tag)) {
      throw const UpdateFailure(UpdateProblem.integrity);
    }
    final uri = Uri.https(
      'github.com',
      '/${release.component.repository}/releases/download/${release.tag}/${release.asset}',
    );
    final response = await _asset(client, uri);
    if (response.statusCode != HttpStatus.ok) {
      throw const UpdateFailure(UpdateProblem.network);
    }
    if (response.contentLength >= 0 && response.contentLength != size) {
      throw const UpdateFailure(UpdateProblem.integrity);
    }
    final clock = Stopwatch()..start();
    var received = 0;
    var lastProgress = -250;
    Stream<List<int>> checked() async* {
      await for (final chunk in response.timeout(_wait)) {
        if (signal.isCancelled) {
          throw const UpdateFailure(UpdateProblem.cancelled);
        }
        received += chunk.length;
        if (received > size || clock.elapsed > const Duration(minutes: 15)) {
          throw const UpdateFailure(UpdateProblem.integrity);
        }
        yield chunk;
        if (clock.elapsedMilliseconds - lastProgress >= 250) {
          lastProgress = clock.elapsedMilliseconds;
          progress(received, size);
        }
      }
    }

    await writeNewLocalFile(
      WindowsPath.parse(output.path, localOnly: true),
      checked(),
      register: register,
    );
    if (received != size ||
        (await sha256.bind(output.openRead()).first).toString() != expected) {
      throw const UpdateFailure(UpdateProblem.integrity);
    }
    progress(received, size);
  });

  Future<HttpClientResponse> _asset(HttpClient client, Uri uri) async {
    final response = await _get(client, uri);
    if (response.statusCode != HttpStatus.found) return response;
    final target = Uri.tryParse(
      response.headers.value(HttpHeaders.locationHeader) ?? '',
    );
    if (target == null ||
        target.scheme != 'https' ||
        target.userInfo.isNotEmpty ||
        target.hasPort ||
        target.host != 'release-assets.githubusercontent.com') {
      throw const UpdateFailure(UpdateProblem.integrity);
    }
    return _get(client, target);
  }

  Future<HttpClientResponse> _get(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri).timeout(_wait);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.userAgentHeader, 'MediaFlow');
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    return request.close().timeout(_wait);
  }

  Future<T> _client<T>(
    ProcessCancellation signal,
    Future<T> Function(HttpClient) action,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = _wait
      ..autoUncompress = false;
    final disconnect = signal.listen(() => client.close(force: true));
    try {
      if (signal.isCancelled) {
        throw const UpdateFailure(UpdateProblem.cancelled);
      }
      return await action(client);
    } on UpdateFailure {
      rethrow;
    } on FormatException {
      throw const UpdateFailure(UpdateProblem.integrity);
    } catch (_) {
      throw UpdateFailure(
        signal.isCancelled ? UpdateProblem.cancelled : UpdateProblem.network,
      );
    } finally {
      disconnect();
      client.close(force: true);
    }
  }
}
