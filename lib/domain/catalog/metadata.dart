import 'native_output.dart';

enum Availability { available, unavailable, unknown }

typedef MediaFormat = ({
  String? id,
  String? extension,
  int? height,
  bool audio,
  bool video,
});

final class VideoMetadata {
  const VideoMetadata({
    this.id,
    this.title,
    this.channel,
    this.durationMs,
    this.thumbnail,
    this.availability = Availability.unknown,
    this.formats,
    this.native,
    this.artist,
    this.officialLanguages,
    this.automaticLanguages,
  });

  final String? id;
  final String? title;
  final String? channel;
  final int? durationMs;
  final Uri? thumbnail;
  final Availability availability;
  final List<MediaFormat>? formats;
  final NativeCatalog? native;
  final String? artist;
  final List<String>? officialLanguages;
  final List<String>? automaticLanguages;

  List<int>? get heights =>
      formats
          ?.where((f) => f.video && f.height != null)
          .map((f) => f.height!)
          .toSet()
          .toList()
        ?..sort();

  VideoMetadata withPrevious(VideoMetadata? previous) {
    if (previous == null || id != previous.id) return this;
    return VideoMetadata(
      id: id,
      title: title ?? previous.title,
      channel: channel ?? previous.channel,
      durationMs: durationMs ?? previous.durationMs,
      thumbnail: thumbnail ?? previous.thumbnail,
      availability: availability == Availability.unknown
          ? previous.availability
          : availability,
      formats: formats ?? previous.formats,
      native: native ?? previous.native,
      artist: artist ?? previous.artist,
      officialLanguages: officialLanguages ?? previous.officialLanguages,
      automaticLanguages: automaticLanguages ?? previous.automaticLanguages,
    );
  }
}

typedef CatalogItem = ({int position, VideoMetadata video});

final class CatalogResult {
  const CatalogResult(
    this.items, {
    this.playlistId,
    this.title,
    this.knownCount,
    this.omittedPositions = 0,
  });
  final List<CatalogItem> items;
  final String? playlistId;
  final String? title;
  final int? knownCount;
  final int omittedPositions;
}
