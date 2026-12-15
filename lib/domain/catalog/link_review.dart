import 'youtube_link.dart';

typedef LinkQuery = ({YoutubeLink link, QueryKind kind});

final class LinkReview {
  const LinkReview._(this.links, this.invalid, this.duplicates, this.excessive);

  static const maxLength = 16384;
  static const maxLines = 64;

  final List<YoutubeLink> links;
  final int invalid;
  final int duplicates;
  final bool excessive;

  factory LinkReview.parse(String input) {
    if (input.length > maxLength) {
      return const LinkReview._([], 0, 0, true);
    }
    final lines = input.split(RegExp(r'\r\n?|\n'));
    if (lines.length > maxLines) {
      return const LinkReview._([], 0, 0, true);
    }
    final links = <String, YoutubeLink>{};
    var invalid = 0;
    var duplicates = 0;
    for (final line in lines) {
      if (line.trim().isEmpty) continue;
      try {
        final link = YoutubeLink.parse(line);
        final key = link.canonical;
        if (links.containsKey(key)) {
          duplicates++;
        } else {
          links[key] = link;
        }
      } on LinkFailure {
        invalid++;
      }
    }
    return LinkReview._(
      List.unmodifiable(links.values),
      invalid,
      duplicates,
      false,
    );
  }
}

List<LinkQuery> uniqueLinkQueries(Iterable<LinkQuery> queries) {
  final seen = <Uri>{};
  return [
    for (final query in queries)
      if (seen.add(query.link.target(query.kind))) query,
  ];
}
