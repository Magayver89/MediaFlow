import '../../domain/persistence/library_repository.dart';
import 'media_database.dart';

final class SqliteLibraryRepository implements LibraryRepository {
  SqliteLibraryRepository(this._database);
  final MediaDatabase _database;

  @override
  void saveVideo(VideoRecord video) {
    _database.connection.execute(
      '''
      INSERT INTO videos(youtube_id, title, channel, duration_ms) VALUES (?, ?, ?, ?)
      ON CONFLICT(youtube_id) DO UPDATE SET title=coalesce(excluded.title, videos.title),
        channel=coalesce(excluded.channel, videos.channel),
        duration_ms=coalesce(excluded.duration_ms, videos.duration_ms)
    ''',
      [video.id, video.title, video.channel, video.durationMs],
    );
  }

  @override
  VideoRecord? findVideo(String id) {
    final rows = _database.connection.select(
      'SELECT * FROM videos WHERE youtube_id = ?',
      [id],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return (
      id: row['youtube_id'] as String,
      title: row['title'] as String?,
      channel: row['channel'] as String?,
      durationMs: row['duration_ms'] as int?,
    );
  }

  @override
  void savePlaylist(PlaylistRecord playlist, List<PlaylistItem> items) {
    final db = _database.connection;
    _database.transaction(() {
      db.execute(
        '''
        INSERT INTO playlists(playlist_id, title) VALUES (?, ?)
        ON CONFLICT(playlist_id) DO UPDATE SET title=excluded.title
      ''',
        [playlist.id, playlist.title],
      );
      db.execute('DELETE FROM playlist_items WHERE playlist_id = ?', [
        playlist.id,
      ]);
      final insert = db.prepare(
        'INSERT INTO playlist_items(playlist_id, position, youtube_id) VALUES (?, ?, ?)',
      );
      try {
        for (final item in items) {
          insert.execute([playlist.id, item.position, item.videoId]);
        }
      } finally {
        insert.close();
      }
    });
  }

  @override
  PlaylistRecord? findPlaylist(String id) {
    final rows = _database.connection.select(
      'SELECT title FROM playlists WHERE playlist_id = ?',
      [id],
    );
    return rows.isEmpty
        ? null
        : (id: id, title: rows.single['title'] as String?);
  }

  @override
  List<PlaylistItem> listPlaylistItems(String playlistId) => [
    for (final row in _database.connection.select(
      'SELECT position, youtube_id FROM playlist_items WHERE playlist_id = ? ORDER BY position',
      [playlistId],
    ))
      (position: row['position'] as int, videoId: row['youtube_id'] as String),
  ];
}
