import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/catalog/metadata.dart';
import '../../domain/catalog/native_output.dart';
import '../../domain/catalog/youtube_link.dart';
import '../../domain/infrastructure/access_configuration.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../engines/engine_manager.dart';
import '../infrastructure/youtube_access.dart';
import '../process/process_runner.dart';

enum QueryProblem {
  missingEngine,
  start,
  timeout,
  cancelled,
  videoUnavailable,
  playlistUnavailable,
  network,
  rateLimit,
  providerLimit,
  transient,
  authentication,
  accessSourceChanged,
  sessionExpired,
  accessDenied,
  captcha,
  robot,
  invalidJson,
  incomplete,
  limit,
  engine;

  bool get stopsPlanning => switch (this) {
    missingEngine ||
    start ||
    cancelled ||
    network ||
    providerLimit ||
    authentication ||
    accessSourceChanged ||
    sessionExpired ||
    accessDenied ||
    captcha ||
    robot => true,
    _ => false,
  };
}

final class QueryFailure implements Exception {
  const QueryFailure(this.problem, {this.retryNotBefore});
  final QueryProblem problem;
  final DateTime? retryNotBefore;
}

abstract interface class MetadataService {
  Future<CatalogResult> query(
    YoutubeLink link,
    QueryKind kind,
    ProcessCancellation cancellation,
  );
}

final class YoutubeMetadataService implements MetadataService {
  YoutubeMetadataService(
    this._settings,
    this._engines,
    this._runner, {
    this.timeout = const Duration(minutes: 2),
    this.maxOutputBytes = 24 * 1024 * 1024,
    this.maxItems = 20000,
    this.blockedUntil,
    this.recordProviderLimit,
    this.access,
  });

  final InfrastructureSettingsRepository _settings;
  final EngineManager _engines;
  final ProcessRunner _runner;
  final Duration timeout;
  final int maxOutputBytes;
  final int maxItems;
  final Future<DateTime?> Function()? blockedUntil;
  final Future<void> Function(DateTime)? recordProviderLimit;
  final YoutubeAccess? access;

  @override
  Future<CatalogResult> query(
    YoutubeLink link,
    QueryKind kind,
    ProcessCancellation cancellation,
  ) => queryWithAccess(link, kind, cancellation);

  Future<CatalogResult> queryWithAccess(
    YoutubeLink link,
    QueryKind kind,
    ProcessCancellation cancellation, {
    AccessSession? session,
  }) async {
    if (await blockedUntil?.call() case final deadline?) {
      throw QueryFailure(QueryProblem.providerLimit, retryNotBefore: deadline);
    }
    final target = link.target(kind);
    final settings = await _settings.load();
    final engine = await _engines.resolveEngine(EngineKind.ytDlp, settings);
    if (cancellation.isCancelled) {
      throw const QueryFailure(QueryProblem.cancelled);
    }
    final executable = engine.executable;
    if (executable == null) {
      throw QueryFailure(
        engine.state == EngineState.missing
            ? QueryProblem.missingEngine
            : QueryProblem.start,
      );
    }
    final deno = kind == QueryKind.video
        ? (await _engines.resolveEngine(EngineKind.deno, settings)).executable
        : null;
    final output = StringBuffer();
    final diagnostic = StringBuffer();
    final stop = ProcessCancellation();
    final unsubscribe = cancellation.listen(stop.cancel);
    var bytes = 0;
    var overflow = false;
    var malformed = false;
    final ProcessReport report;
    try {
      final selected = session ?? await access?.session();
      final request = ProcessRequest(
        executable: executable,
        dependencies: [?deno],
        workingDirectory: WindowsPath.parse(
          p.windows.dirname(executable.value),
          localOnly: true,
        ),
        timeout: timeout,
        outputLimit: 0,
        arguments: [
          '--ignore-config',
          '--no-plugin-dirs',
          '--no-remote-components',
          '--no-js-runtimes',
          if (deno != null) ...['--js-runtimes', 'deno:${deno.value}'],
          '--no-cache-dir',
          '--encoding',
          'utf-8',
          '--no-color',
          '--skip-download',
          '--simulate',
          '--dump-single-json',
          '--retries',
          '0',
          '--extractor-retries',
          '0',
          '--socket-timeout',
          '20',
          if (kind == QueryKind.playlist) ...[
            '--yes-playlist',
            '--flat-playlist',
          ] else
            '--no-playlist',
          '--',
          target.toString(),
        ],
      );
      void capture(OutputChunk chunk) {
        if (chunk.channel == OutputChannel.stderr) {
          final remaining = 65536 - diagnostic.length;
          if (remaining > 0) {
            diagnostic.write(
              chunk.text.substring(0, chunk.text.length.clamp(0, remaining)),
            );
          }
          return;
        }
        if (overflow) return;
        bytes += utf8.encode(chunk.text).length;
        if (bytes > maxOutputBytes) {
          overflow = true;
          stop.cancel();
          return;
        }
        malformed |= chunk.text.contains('\uFFFD');
        output.write(chunk.text);
      }

      if (await blockedUntil?.call() case final deadline?) {
        throw QueryFailure(
          QueryProblem.providerLimit,
          retryNotBefore: deadline,
        );
      }
      report = selected == null
          ? await _runner.run(request, cancellation: stop, onOutput: capture)
          : await selected.run(
              _runner,
              request,
              cancellation: stop,
              onOutput: capture,
            );
    } on AccessFailure catch (error) {
      throw QueryFailure(
        error.problem == AccessProblem.changed
            ? QueryProblem.accessSourceChanged
            : QueryProblem.authentication,
      );
    } finally {
      unsubscribe();
    }
    if (cancellation.isCancelled) {
      throw const QueryFailure(QueryProblem.cancelled);
    }
    if (overflow) throw const QueryFailure(QueryProblem.limit);
    switch (report.outcome) {
      case ProcessOutcome.cancelled:
        throw const QueryFailure(QueryProblem.cancelled);
      case ProcessOutcome.timedOut:
        throw const QueryFailure(QueryProblem.timeout);
      case ProcessOutcome.startFailed:
        throw const QueryFailure(QueryProblem.start);
      case ProcessOutcome.exited:
        break;
    }
    final failure = classifyDiagnostic(
      diagnostic.toString(),
      kind,
      report.exitCode,
    );
    if (failure == QueryProblem.providerLimit) {
      final deadline =
          retryAfter(diagnostic.toString()) ??
          DateTime.now().add(const Duration(minutes: 1));
      await recordProviderLimit?.call(deadline);
      throw QueryFailure(QueryProblem.providerLimit, retryNotBefore: deadline);
    }
    if (failure != null) throw QueryFailure(failure);
    if (malformed) throw const QueryFailure(QueryProblem.invalidJson);
    final text = output.toString();
    final count = maxItems;
    final result = await Isolate.run(() => parseCatalog(text, kind, count));
    if (cancellation.isCancelled) {
      throw const QueryFailure(QueryProblem.cancelled);
    }
    if ((kind == QueryKind.video &&
            result.items.single.video.id != link.videoId) ||
        (kind == QueryKind.playlist && result.playlistId != link.playlistId)) {
      throw const QueryFailure(QueryProblem.incomplete);
    }
    return result;
  }
}

QueryProblem? classifyDiagnostic(String stderr, QueryKind kind, int? exitCode) {
  final messages = stderr
      .toLowerCase()
      .split('\n')
      .where((line) => line.contains('error:'))
      .join('\n');
  final limited = RegExp(r'\b429\b|too many requests').hasMatch(messages);
  if (retryAfter(stderr) != null &&
      (limited ||
          RegExp(r'http error (408|500|502|503|504)\b').hasMatch(messages))) {
    return QueryProblem.providerLimit;
  }
  final warnings = stderr
      .toLowerCase()
      .split('\n')
      .where((line) => line.contains('warning:'))
      .join('\n');
  if (RegExp(r'\bcaptcha\b').hasMatch(messages)) return QueryProblem.captcha;
  if (RegExp(r'not a bot|verify you are human').hasMatch(messages)) {
    return QueryProblem.robot;
  }
  if (RegExp(
    r'\bsession (?:has )?expired\b|\bcookies? (?:have )?expired\b',
  ).hasMatch('$messages\n$warnings')) {
    return QueryProblem.sessionExpired;
  }
  if (RegExp(
    r'sign in|log in|login required|authentication|members.only|age.restricted',
  ).hasMatch(messages)) {
    return QueryProblem.authentication;
  }
  if (limited) {
    final global = RegExp(
      r'rate.limit.{0,24}(session|account|ip address)|session.{0,24}(limited|rate.limited)|global rate limit',
    ).hasMatch(messages);
    return global ? QueryProblem.providerLimit : QueryProblem.rateLimit;
  }
  if (exitCode == 0) return null;
  if (RegExp(
    r'\baccess denied\b|\bnot permitted\b|http error (401|403)\b',
  ).hasMatch(messages)) {
    return QueryProblem.accessDenied;
  }
  if (RegExp(r'http error (408|500)\b').hasMatch(messages)) {
    return QueryProblem.transient;
  }
  if (RegExp(
    r'unavailable|private (video|playlist)|not available|removed|deleted|does not exist|http error (404|410)',
  ).hasMatch(messages)) {
    return kind == QueryKind.video
        ? QueryProblem.videoUnavailable
        : QueryProblem.playlistUnavailable;
  }
  if (RegExp(
    r'network (?:is unreachable|connection lost)|connection (?:refused|reset|aborted|timed out)|(?:read|connect(?:ion)?) timed out|name resolution|getaddrinfo|certificate verify failed|http error (502|503|504)',
  ).hasMatch(messages)) {
    return QueryProblem.network;
  }
  return QueryProblem.engine;
}

DateTime? retryAfter(String diagnostic, {DateTime? now}) {
  final reference = (now ?? DateTime.now()).toUtc();
  final value = RegExp(
    r'\bretry-after\s*[:=]\s*([^\r\n]{1,64})',
    caseSensitive: false,
  ).firstMatch(diagnostic)?.group(1)?.trim();
  if (value == null) return null;
  final seconds = RegExp(r'^\d{1,10}$').hasMatch(value)
      ? int.tryParse(value)
      : null;
  if (seconds != null) return reference.add(Duration(seconds: seconds));
  try {
    return HttpDate.parse(value).toUtc();
  } on HttpException {
    return null;
  } on FormatException {
    return null;
  }
}

CatalogResult parseCatalog(String raw, QueryKind kind, int maxItems) {
  final text = raw.trim();
  if (text.isEmpty || (text.startsWith('{') && !text.endsWith('}'))) {
    throw const QueryFailure(QueryProblem.incomplete);
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException catch (error) {
    throw QueryFailure(
      error.offset == text.length
          ? QueryProblem.incomplete
          : QueryProblem.invalidJson,
    );
  }
  if (decoded is! Map<String, dynamic>) {
    throw const QueryFailure(QueryProblem.invalidJson);
  }
  final payload = decoded;
  if (kind == QueryKind.video) {
    final video = _video(decoded, playlist: false);
    if (video.id == null) throw const QueryFailure(QueryProblem.incomplete);
    if (video.availability == Availability.unavailable) {
      throw const QueryFailure(QueryProblem.videoUnavailable);
    }
    return CatalogResult([(position: 1, video: video)]);
  }
  final id = _string(decoded['id']);
  final entries = decoded['entries'];
  if (id == null || entries is! List) {
    throw const QueryFailure(QueryProblem.incomplete);
  }
  if (entries.length > maxItems) throw const QueryFailure(QueryProblem.limit);
  final maps = <Map<String, dynamic>>[];
  for (final entry in entries) {
    if (entry != null && entry is! Map<String, dynamic>) {
      throw const QueryFailure(QueryProblem.invalidJson);
    }
    maps.add(entry as Map<String, dynamic>? ?? const {});
  }
  int? count(String key) {
    int? known;
    for (final row in [payload, ...maps]) {
      final value = row[key];
      if (value == null) continue;
      if (value is! int || value < 0 || (known != null && known != value)) {
        throw const QueryFailure(QueryProblem.incomplete);
      }
      if (value > maxItems) throw const QueryFailure(QueryProblem.limit);
      known = value;
    }
    return known;
  }

  final knownCount = count('playlist_count');
  final extracted = count('n_entries');
  final requested = decoded['requested_entries'];
  if ((extracted != null && extracted != entries.length) ||
      (requested != null &&
          (requested is! List || requested.length != entries.length))) {
    throw const QueryFailure(QueryProblem.incomplete);
  }
  final items = <CatalogItem>[];
  var last = 0;
  for (var index = 0; index < maps.length; index++) {
    final map = maps[index];
    final explicit = map['playlist_index'];
    final requestedIndex = requested is List ? requested[index] : null;
    if ((requested is List && requestedIndex is! int) ||
        (explicit != null &&
            requestedIndex != null &&
            explicit != requestedIndex)) {
      throw const QueryFailure(QueryProblem.incomplete);
    }
    final position = explicit ?? requestedIndex ?? last + 1;
    if (position is! int || position <= last) {
      throw const QueryFailure(QueryProblem.incomplete);
    }
    if (position > maxItems) throw const QueryFailure(QueryProblem.limit);
    if (knownCount != null && position > knownCount) {
      throw const QueryFailure(QueryProblem.incomplete);
    }
    for (var missing = last + 1; missing < position; missing++) {
      items.add((position: missing, video: const VideoMetadata()));
    }
    items.add((position: position, video: _video(map, playlist: true)));
    last = position;
  }
  if (knownCount != null && last != knownCount) {
    throw const QueryFailure(QueryProblem.incomplete);
  }
  return CatalogResult(
    List.unmodifiable(items),
    playlistId: id,
    title: _string(decoded['title']),
    knownCount: knownCount,
    omittedPositions: items.length - entries.length,
  );
}

VideoMetadata _video(Map<String, dynamic> map, {required bool playlist}) {
  final id = _string(map['id']);
  final title = _string(map['title']);
  final validId = YoutubeLink.validVideoId(id) ? id : null;
  final availability = _string(map['availability']);
  final unavailable =
      validId == null ||
      {
        'private',
        'needs_auth',
        'premium_only',
        'subscriber_only',
      }.contains(availability) ||
      RegExp(
        r'^\[(private|deleted|unavailable) video\]$',
        caseSensitive: false,
      ).hasMatch(title ?? '');
  final duration = map['duration'];
  final formats = map['formats'];
  final thumbnail =
      _image(map['thumbnail']) ??
      (map['thumbnails'] is List
          ? (map['thumbnails'] as List)
                .whereType<Map>()
                .map((e) => _image(e['url']))
                .nonNulls
                .lastOrNull
          : null);
  return VideoMetadata(
    id: validId,
    title: title,
    channel: _string(map['channel']) ?? _string(map['uploader']),
    durationMs:
        duration is num &&
            duration.isFinite &&
            duration >= 0 &&
            duration <= 100000000
        ? (duration * 1000).round()
        : null,
    thumbnail: thumbnail,
    availability: unavailable
        ? Availability.unavailable
        : !playlist || {'public', 'unlisted'}.contains(availability)
        ? Availability.available
        : Availability.unknown,
    formats: formats is List
        ? List.unmodifiable([
            for (final format in formats.whereType<Map>())
              (
                id: _string(format['format_id']),
                extension: _string(format['ext']),
                height: _positive(format['height']),
                audio: format['acodec'] is String && format['acodec'] != 'none',
                video: format['vcodec'] is String && format['vcodec'] != 'none',
              ),
          ])
        : null,
    native: playlist
        ? null
        : map['is_live'] == true
        ? NativeCatalog(const [], hasAudio: true)
        : NativeCatalog.fromYoutube(formats),
    artist: _string(map['artist']),
    officialLanguages: _languages(map['subtitles']),
    automaticLanguages: _languages(map['automatic_captions']),
  );
}

String? _string(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;
int? _positive(Object? value) => value is int && value > 0 ? value : null;
List<String>? _languages(Object? value) => value is Map<String, dynamic>
    ? List.unmodifiable(
        value.keys.where(
          (key) => RegExp(r'^[A-Za-z0-9-]{1,48}$').hasMatch(key),
        ),
      )
    : null;

Uri? _image(Object? value) {
  final text = _string(value);
  final uri = text == null ? null : Uri.tryParse(text);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.authority.contains('@') ||
      uri.hasPort) {
    return null;
  }
  return {
        'i.ytimg.com',
        'i1.ytimg.com',
        'i2.ytimg.com',
        'i3.ytimg.com',
        'i4.ytimg.com',
        'img.youtube.com',
      }.contains(uri.host)
      ? Uri(scheme: 'https', host: uri.host, path: uri.path)
      : null;
}
