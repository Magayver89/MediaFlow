import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/sqlite_catalog_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_workspace_repository.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/thumbnail_url.dart';
import 'package:mediaflow/domain/catalog/youtube_link.dart';
import 'package:mediaflow/features/catalog/catalog_thumbnail.dart';
import 'package:mediaflow/services/catalog/thumbnail_source.dart';
import 'package:mediaflow/services/catalog/youtube_metadata_service.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

const _id = 'aBcDeFg1234';
const _image = 'https://i.ytimg.com/vi/$_id/hqdefault.jpg';
const _marker = 'MARCADOR_SINTETICO_R2';
const _rejected = [
  'http://i.ytimg.com/vi/file.jpg',
  'https://i.ytimg.com.evil.invalid/vi/file.jpg',
  'https://i.ytimg.com@evil.invalid/vi/file.jpg',
  'https://name:$_marker@i.ytimg.com/vi/file.jpg',
  'https://i.ytimg.com:443/vi/file.jpg',
  'https://localhost/vi/file.jpg',
  'https://127.0.0.1/vi/file.jpg',
  'https://[::1]/vi/file.jpg',
  'https://i.ytimg.com./vi/file.jpg',
  'https://i.ytimg.com/../file.jpg',
  'https://i.ytimg.com/vi/%2f%2f127.0.0.1.jpg',
  'https://i.ytimg.com//127.0.0.1.jpg',
  r'https://i.ytimg.com\@127.0.0.1/vi/file.jpg',
  'file:///fixture/private.png',
  '/vi/file.jpg',
  'não é uma URL',
];

void main() {
  test('miniaturas normalizam o CDN sem repassar query nem fragmento', () {
    expect(
      approvedThumbnailUrl(
        'https://I.YTIMG.COM/vi/$_id/hqdefault.jpg?sig=$_marker#ref',
      ),
      Uri.parse(_image),
    );
    expect(
      approvedThumbnailUrl('https://i3.ytimg.com/vi_webp/$_id/default.webp'),
      isA<Uri>(),
    );
    for (final url in _rejected) {
      expect(approvedThumbnailUrl(url), isNull, reason: url);
    }
    expect(approvedThumbnailUrl(null), isNull);
    expect(approvedThumbnailUrl({'url': _image}), isNull);
  });

  test('consulta de vídeo e playlist compartilham a política', () {
    final invalid = {'id': _id, 'title': 'Vídeo', 'thumbnail': _rejected[5]};
    final payload = {
      ...invalid,
      'thumbnails': [
        {'url': '$_image?token=$_marker'},
        {'url': _rejected[2]},
      ],
    };
    final video = parseCatalog(jsonEncode(payload), QueryKind.video, 5);
    expect(video.items.single.video.thumbnail, Uri.parse(_image));
    final playlist = parseCatalog(
      jsonEncode({
        'id': 'playlist',
        'entries': [payload, invalid],
      }),
      QueryKind.playlist,
      5,
    );
    expect(playlist.items.map((item) => item.video.thumbnail), [
      Uri.parse(_image),
      null,
    ]);
  });

  test(
    'SQLite antigo e adulterado mantém metadados sem miniaturas inseguras',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'mediaflow-r2-thumbnail-',
      );
      addTearDown(() => root.delete(recursive: true));
      final file = File(p.join(root.path, 'catalog.db'));
      final catalog = SqliteCatalogRepository(file.path);
      final workspace = SqliteWorkspaceRepository(file.path);
      final rows = await catalog.saveMetadata(
        CatalogResult([
          (
            position: 1,
            video: VideoMetadata(
              id: _id,
              title: 'Título seguro',
              thumbnail: Uri.parse('$_image?token=$_marker'),
            ),
          ),
          (
            position: 2,
            video: const VideoMetadata(
              id: 'aBcDeFg1235',
              title: 'Outro título',
            ),
          ),
          (
            position: 3,
            video: const VideoMetadata(
              id: 'aBcDeFg1236',
              title: 'Título legado',
            ),
          ),
        ], playlistId: 'playlist'),
      );
      await workspace.append(rows);

      final store = MediaDatabase.open(file);
      try {
        expect(
          store.connection
              .select(
                'SELECT metadata FROM workspace_rows WHERE original_position=1',
              )
              .single['metadata'],
          isNot(contains(_marker)),
        );
        for (final (id, title, unsafe) in [
          (_id, 'Título seguro', 'https://127.0.0.1/$_marker'),
          ('aBcDeFg1235', 'Outro título', {'thumbnail': _marker}),
          ('aBcDeFg1236', 'Título legado', 'https://[inválida'),
        ]) {
          final record = jsonEncode({
            'title': title,
            'availability': 'available',
            'thumbnail': unsafe,
          });
          for (final table in [
            'workspace_rows',
            'catalog_details',
            'catalog_playlist_slots',
          ]) {
            store.connection.execute(
              'UPDATE $table SET metadata=? WHERE youtube_id=?',
              [record, id],
            );
          }
        }
      } finally {
        store.close();
      }

      final restored = (await workspace.load()).rows;
      expect(restored.map((row) => row.video.title), [
        'Título seguro',
        'Outro título',
        'Título legado',
      ]);
      expect(restored.map((row) => row.video.thumbnail), [null, null, null]);
      final merged = await catalog.saveMetadata(
        const CatalogResult([(position: 1, video: VideoMetadata(id: _id))]),
      );
      expect(merged.items.single.video.title, 'Título seguro');
      expect(merged.items.single.video.thumbnail, isNull);
    },
  );

  test('HTTP usa somente URI canônica e recusa redirecionamentos', () async {
    final http = _Client(
      _Response(
        HttpStatus.temporaryRedirect,
        location: 'https://127.0.0.1/$_marker',
      ),
    );
    final source = ThumbnailSource(openClient: () => http);
    for (final url in _rejected) {
      expect(await source.fetch(url), isNull);
    }
    expect(http.urls, isEmpty);
    expect(await source.fetch('$_image?token=$_marker#fragment'), isNull);
    expect(http.urls, [Uri.parse(_image)]);
    expect(http.request.followRedirects, isFalse);
    expect(http.findProxy!(Uri.parse(_image)), 'DIRECT');
    expect(http.closed, isTrue);
  });

  test('HTTP recebe imagem válida com limites e respeita cancelamento', () async {
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a54sAAAAASUVORK5CYII=',
    );
    final ok = _Client(_Response(HttpStatus.ok, body: bytes));
    expect(await ThumbnailSource(openClient: () => ok).fetch(_image), bytes);
    final oversize = _Client(_Response(HttpStatus.ok, length: 6 * 1024 * 1024));
    expect(
      await ThumbnailSource(openClient: () => oversize).fetch(_image),
      isNull,
    );
    final wrongType = _Client(
      _Response(HttpStatus.ok, body: utf8.encode('<html>fixture</html>')),
    );
    expect(
      await ThumbnailSource(openClient: () => wrongType).fetch(_image),
      isNull,
    );
    final stop = ProcessCancellation()..cancel();
    final cancelled = _Client(_Response(HttpStatus.ok, body: bytes));
    expect(
      await ThumbnailSource(
        openClient: () => cancelled,
      ).fetch(_image, cancellation: stop),
      isNull,
    );
    expect(cancelled.urls, isEmpty);
  });

  testWidgets('miniatura inválida usa o placeholder sem criar imagem HTTP', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: CatalogThumbnail(Uri.parse(_rejected[5]))),
    );
    expect(find.byIcon(Icons.movie_outlined), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });
}

final class _Client implements HttpClient {
  _Client(_Response response) : request = _Request(response);

  final _Request request;
  final urls = <Uri>[];
  bool closed = false;

  @override
  Duration? connectionTimeout;

  @override
  String Function(Uri)? findProxy;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    urls.add(url);
    return request;
  }

  @override
  void close({bool force = false}) => closed = force;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Request implements HttpClientRequest {
  _Request(this._response);

  final _Response _response;

  @override
  bool followRedirects = true;

  @override
  Future<HttpClientResponse> close() async => _response;

  // The anonymous path has no access to headers or a cookie jar.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, {List<int>? body, int? length, this.location})
    : _body = body ?? const [],
      contentLength = length ?? body?.length ?? 0;

  final List<int> _body;
  final String? location;

  @override
  final int statusCode;

  @override
  final int contentLength;

  @override
  HttpHeaders get headers => _Headers(location);

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(_body).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Headers implements HttpHeaders {
  _Headers(this.location);

  final String? location;

  @override
  String? value(String name) =>
      name == HttpHeaders.locationHeader ? location : null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
