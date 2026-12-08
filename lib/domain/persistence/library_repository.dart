typedef VideoRecord = ({
  String id,
  String? title,
  String? channel,
  int? durationMs,
});
typedef PlaylistRecord = ({String id, String? title});
typedef PlaylistItem = ({int position, String videoId});

abstract interface class LibraryRepository {
  void saveVideo(VideoRecord video);
  VideoRecord? findVideo(String id);
  void savePlaylist(PlaylistRecord playlist, List<PlaylistItem> items);
  PlaylistRecord? findPlaylist(String id);
  List<PlaylistItem> listPlaylistItems(String playlistId);
}
