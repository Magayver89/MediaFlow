import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/youtube_link.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/services/catalog/youtube_metadata_service.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/process/process_runner.dart';

const _id = 'aBcDeFg1234';
const _list = 'PL-fixture';
final _exe = WindowsPath.parse(r'C:\tools\yt-dlp.exe');

final class _Settings implements InfrastructureSettingsRepository {
  const _Settings();
  @override
  Future<InfrastructureSettings> load() async =>
      InfrastructureSettings({InfrastructurePath.ytDlp: _exe});
  @override
  Future<void> setPath(InfrastructurePath key, WindowsPath? path) =>
      throw UnimplementedError();
}

final class _Executables implements EngineFiles {
  const _Executables(this.available);
  final bool available;
  @override
  Future<EngineProbe> inspect(
    WindowsPath path, {
    WindowsPath? trustedDirectory,
  }) async => available
      ? (state: EngineState.available, executable: path)
      : (state: EngineState.missing, executable: null);
}

final class _Runner implements ProcessRunner {
  _Runner({
    this.text = '',
    this.error = '',
    this.outcome = ProcessOutcome.exited,
    this.code = 0,
    this.cancelFrom,
  });
  final String text;
  final String error;
  final ProcessOutcome outcome;
  final int code;
  final ProcessCancellation? cancelFrom;
  final requests = <ProcessRequest>[];
  bool stopped = false;

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    requests.add(request);
    cancelFrom?.cancel();
    final bytes = utf8.encode(text);
    final chunks = Stream.fromIterable([
      for (var start = 0; start < bytes.length; start += 7)
        bytes.skip(start).take(7).toList(),
    ]);
    await for (final chunk in utf8.decoder.bind(chunks)) {
      if (cancellation?.isCancelled ?? false) break;
      onOutput?.call((channel: OutputChannel.stdout, text: chunk));
    }
    onOutput?.call((channel: OutputChannel.stderr, text: error));
    stopped = cancellation?.isCancelled ?? false;
    return ProcessReport(
      stopped ? ProcessOutcome.cancelled : outcome,
      exitCode: code,
      truncated: true,
    );
  }
}

Matcher _queryFailure(QueryProblem kind) =>
    isA<QueryFailure>().having((e) => e.problem, 'problem', kind);

YoutubeMetadataService _service(
  _Runner runner, {
  bool available = true,
  int limit = 240000,
}) => YoutubeMetadataService(
  const _Settings(),
  EngineManager(runner, _Executables(available)),
  runner,
  timeout: const Duration(seconds: 42),
  maxOutputBytes: limit,
);
final _link = YoutubeLink.parse('https://youtube.com/watch?v=$_id&list=$_list');

void main() {
  test('interpreta vídeo, playlist, misto, Shorts, Live e Music', () {
    for (final link in [
      'https://youtube.com/watch?v=$_id',
      'http://youtu.be/$_id?t=1',
      'https://www.youtube.com/shorts/$_id',
      'https://www.youtube.com/live/$_id',
      'https://music.youtube.com/watch?v=$_id',
    ]) {
      expect(
        YoutubeLink.parse(link).target(QueryKind.video).toString(),
        'https://www.youtube.com/watch?v=$_id',
      );
    }
    expect(_link.isMixed, isTrue);
    expect(
      _link.target(QueryKind.playlist).toString(),
      'https://www.youtube.com/playlist?list=$_list',
    );
    expect(
      YoutubeLink.parse('https://youtube.com/playlist?list=$_list').videoId,
      isNull,
    );
  });

  test('recusa domínios falsos, protocolos locais e parâmetros maliciosos', () {
    for (final host in [
      'youtube.com.evil.invalid',
      'notyoutube.com',
      'evil.invalid',
    ]) {
      expect(
        () => YoutubeLink.parse('https://$host/watch?v=$_id'),
        throwsA(
          isA<LinkFailure>().having(
            (error) => error.problem,
            'tipo',
            LinkProblem.domain,
          ),
        ),
      );
    }
    for (final link in [
      '',
      '--exec=cmd',
      'file:///C:/dados',
      'https://user@youtube.com/watch?v=$_id',
      'https://youtube.com:444/watch?v=$_id',
      'https://youtube.com/watch?v=$_id%26--help',
      'https://youtube.com/watch?v=$_id&v=$_id',
      'https://youtu.be/%2F$_id',
      'https://youtube.com/watch?v=%00',
      'https://youtube.com/playlist?list=%0APL',
    ]) {
      expect(() => YoutubeLink.parse(link), throwsA(isA<LinkFailure>()));
    }
    final parsed = YoutubeLink.parse(
      'https://youtube.com/watch?v=$_id&ignored=--exec',
    );
    expect(parsed.target(QueryKind.video).queryParameters, {'v': _id});
  });

  test(
    'interpreta formatos, legendas e campos ausentes e isola argumentos',
    () async {
      final runner = _Runner(
        text: jsonEncode({
          'id': _id,
          'title': 'Raça Negra 🎵',
          'duration': 2.3,
          'formats': [
            {'format_id': '1', 'ext': 'mp4', 'height': 1080, 'vcodec': 'avc1'},
          ],
          'subtitles': {'pt-BR': []},
          'automatic_captions': {'en': []},
        }),
      );
      final result = await _service(
        runner,
      ).query(_link, QueryKind.video, ProcessCancellation());
      final data = result.items.single.video;
      expect(data.title, 'Raça Negra 🎵');
      expect(data.channel, isNull);
      expect(data.durationMs, 2300);
      expect(data.heights, [1080]);
      expect(data.officialLanguages, ['pt-BR']);
      expect(data.automaticLanguages, ['en']);
      final request = runner.requests.single;
      expect(request.timeout, const Duration(seconds: 42));
      expect(request.outputLimit, 0);
      expect(
        request.arguments,
        containsAll([
          '--skip-download',
          '--simulate',
          '--no-playlist',
          '--no-plugin-dirs',
          '--ignore-config',
        ]),
      );
      expect(request.arguments.last, 'https://www.youtube.com/watch?v=$_id');
    },
  );

  test(
    'captura playlist maior que 64 KiB e preserva posições sem ID',
    () async {
      final entries = [
        for (var index = 0; index < 1250; index++)
          if (index == 9)
            null
          else
            {
              'id': _id,
              'title': 'Título 🎵 / posição $index',
              'playlist_index': index + 1,
            },
      ];
      final raw = jsonEncode({
        'id': _list,
        'title': 'Álbum',
        'playlist_count': entries.length,
        'entries': entries,
      });
      expect(utf8.encode(raw).length, greaterThan(65536));
      final runner = _Runner(text: raw);
      final result = await _service(
        runner,
      ).query(_link, QueryKind.playlist, ProcessCancellation());
      expect(result.knownCount, 1250);
      expect(result.items.length, 1250);
      expect(result.items[9].position, 10);
      expect(result.items[9].video.id, isNull);
      expect(result.items[9].video.availability, Availability.unavailable);
      expect(result.items[1249].video.title, 'Título 🎵 / posição 1249');
      expect(runner.requests.single.arguments, contains('--flat-playlist'));
    },
  );

  test('identifica itens privados ou removidos sem inventar metadados', () {
    final catalog = parseCatalog(
      jsonEncode({
        'id': _list,
        'entries': [
          {'id': _id, 'availability': 'private'},
          {'title': '[Deleted video]'},
          {'id': _id},
        ],
      }),
      QueryKind.playlist,
      10,
    );
    expect(catalog.items.map((item) => item.video.availability), [
      Availability.unavailable,
      Availability.unavailable,
      Availability.unknown,
    ]);
    expect(catalog.items[1].video.id, isNull);
    expect(catalog.items.last.video.formats, isNull);
  });

  test('reconstrói posições esparsas usando índices sem alterar contagens', () {
    final catalog = parseCatalog(
      jsonEncode({
        'id': _list,
        'playlist_count': 7,
        'requested_entries': [2, 3, 5, 7],
        'entries': [
          {'id': _id, 'playlist_index': 2, 'n_entries': 4},
          null,
          {'playlist_index': 5, 'title': '[Deleted video]', 'n_entries': 4},
          {'id': _id, 'playlist_index': 7, 'availability': 'private'},
        ],
      }),
      QueryKind.playlist,
      7,
    );
    expect(catalog.knownCount, 7);
    expect(catalog.omittedPositions, 3);
    expect(catalog.items.map((item) => item.position), [1, 2, 3, 4, 5, 6, 7]);
    expect(catalog.items[0].video.id, isNull);
    expect(catalog.items[0].video.availability, Availability.unknown);
    expect(catalog.items[2].video.availability, Availability.unavailable);
    expect(catalog.items[4].video.title, '[Deleted video]');
    expect(catalog.items[6].video.availability, Availability.unavailable);
  });

  test('total zero explícito e contagem extraída sem total são diferentes', () {
    final empty = parseCatalog(
      '{"id":"PL","playlist_count":0,"entries":[]}',
      QueryKind.playlist,
      9,
    );
    expect(empty.knownCount, 0);
    expect(empty.items, isEmpty);
    final unknown = parseCatalog(
      '{"id":"PL","n_entries":1,"entries":[null]}',
      QueryKind.playlist,
      9,
    );
    expect(unknown.knownCount, isNull);
    expect(unknown.items, hasLength(1));
  });

  test(
    'rejeita listas parciais, índices repetidos ou fora da contagem e campos divergentes',
    () {
      for (final payload in [
        '{"playlist_count":4,"n_entries":2,"entries":[null,{"playlist_index":3}]}',
        '{"playlist_count":0,"entries":[null]}',
        '{"playlist_count":3,"entries":[{"playlist_index":1},{"playlist_index":1},null]}',
        '{"playlist_count":2,"entries":[{"playlist_index":3}]}',
        '{"entries":[{"playlist_index":0}]}',
        '{"entries":[{"playlist_index":-1}]}',
        '{"playlist_count":2,"entries":[{"playlist_count":1},null]}',
        '{"n_entries":1,"entries":[{"n_entries":2},null]}',
        '{"requested_entries":[2],"entries":[{"playlist_index":1}]}',
      ]) {
        final json = '{"id":"PL",${payload.substring(1)}';
        expect(
          () => parseCatalog(json, QueryKind.playlist, 9),
          throwsA(_queryFailure(QueryProblem.incomplete)),
          reason: payload,
        );
      }
      expect(
        () => parseCatalog(
          '{"id":"PL","entries":[{"playlist_index":100}]}',
          QueryKind.playlist,
          9,
        ),
        throwsA(_queryFailure(QueryProblem.limit)),
      );
    },
  );

  test('bloqueio global descarta até um JSON completo', () async {
    final runner = _Runner(
      text: '{"id":"$_list","playlist_count":0,"entries":[]}',
      error: 'ERROR: Sign in to confirm you are not a bot',
    );
    await expectLater(
      _service(runner).query(_link, QueryKind.playlist, ProcessCancellation()),
      throwsA(_queryFailure(QueryProblem.robot)),
    );
  });

  test(
    'rejeita JSON inválido, truncado, contagem divergente e limite de itens',
    () {
      expect(
        () => parseCatalog('{bad}', QueryKind.playlist, 3),
        throwsA(_queryFailure(QueryProblem.invalidJson)),
      );
      expect(
        () => parseCatalog('{"entries":[', QueryKind.playlist, 3),
        throwsA(_queryFailure(QueryProblem.incomplete)),
      );
      expect(
        () => parseCatalog(
          '{"id":"PL","playlist_count":3,"entries":[null]}',
          QueryKind.playlist,
          3,
        ),
        throwsA(_queryFailure(QueryProblem.incomplete)),
      );
      expect(
        () => parseCatalog(
          '{"id":"PL","entries":[null,null]}',
          QueryKind.playlist,
          1,
        ),
        throwsA(_queryFailure(QueryProblem.limit)),
      );
    },
  );

  test(
    'interrompe ao atingir o limite de bytes e descarta a resposta',
    () async {
      final runner = _Runner(text: 'x' * 200);
      await expectLater(
        _service(
          runner,
          limit: 32,
        ).query(_link, QueryKind.video, ProcessCancellation()),
        throwsA(_queryFailure(QueryProblem.limit)),
      );
      expect(runner.stopped, isTrue);
    },
  );

  test(
    'distingue ausência do motor, falha de início, timeout e cancelamento',
    () async {
      for (final entry in {
        ProcessOutcome.timedOut: QueryProblem.timeout,
        ProcessOutcome.startFailed: QueryProblem.start,
        ProcessOutcome.cancelled: QueryProblem.cancelled,
      }.entries) {
        await expectLater(
          _service(
            _Runner(outcome: entry.key),
          ).query(_link, QueryKind.video, ProcessCancellation()),
          throwsA(_queryFailure(entry.value)),
        );
      }
      final cancelled = ProcessCancellation();
      final runner = _Runner(cancelFrom: cancelled);
      await expectLater(
        _service(runner).query(_link, QueryKind.playlist, cancelled),
        throwsA(_queryFailure(QueryProblem.cancelled)),
      );
      expect(runner.stopped, isTrue);
      await expectLater(
        _service(
          _Runner(),
          available: false,
        ).query(_link, QueryKind.video, ProcessCancellation()),
        throwsA(_queryFailure(QueryProblem.missingEngine)),
      );
    },
  );

  test(
    'classifica bloqueios globais antes da indisponibilidade sem tentar novamente',
    () async {
      for (final entry in {
        'ERROR: unable to download: HTTP Error 429': QueryProblem.rateLimit,
        'ERROR: Sign in to confirm you are not a bot': QueryProblem.robot,
        'ERROR: Sign in to view this private playlist':
            QueryProblem.authentication,
        'ERROR: network connection lost': QueryProblem.network,
        'ERROR: This playlist is unavailable': QueryProblem.playlistUnavailable,
      }.entries) {
        final runner = _Runner(error: entry.key, code: 1);
        await expectLater(
          _service(
            runner,
          ).query(_link, QueryKind.playlist, ProcessCancellation()),
          throwsA(_queryFailure(entry.value)),
        );
        expect(runner.requests, hasLength(1));
        expect(
          runner.requests.single.arguments,
          containsAllInOrder(['--retries', '0', '--extractor-retries', '0']),
        );
      }
      expect(
        classifyDiagnostic(
          'ERROR: This video is unavailable',
          QueryKind.video,
          1,
        ),
        QueryProblem.videoUnavailable,
      );
      expect(
        classifyDiagnostic('WARNING: video unavailable', QueryKind.playlist, 0),
        isNull,
      );
    },
  );
}
