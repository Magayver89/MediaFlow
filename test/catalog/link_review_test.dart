import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/domain/catalog/link_review.dart';
import 'package:mediaflow/domain/catalog/youtube_link.dart';

void main() {
  test('normaliza URLs, rastreio e escopos distintos', () {
    final review = LinkReview.parse('''
https://youtu.be/aBcDeFg1234?si=sintetico
https://www.youtube.com/shorts/aBcDeFg1234
https://www.youtube.com/watch?v=aBcDeFg1234&list=PL123
https://www.youtube.com/playlist?list=PL123
https://m.youtube.com/playlist?list=PL456
https://www.youtube.com/live/aBcDeFg1235
''');
    expect(review.invalid, 0);
    expect(review.duplicates, 1);
    expect(review.links.map((link) => (link.videoId, link.playlistId)), [
      ('aBcDeFg1234', null),
      ('aBcDeFg1234', 'PL123'),
      (null, 'PL123'),
      (null, 'PL456'),
      ('aBcDeFg1235', null),
    ]);
    expect(
      uniqueLinkQueries([
        (link: review.links[0], kind: QueryKind.video),
        (link: review.links[1], kind: QueryKind.video),
        (link: review.links[2], kind: QueryKind.playlist),
      ]).map((query) => query.kind),
      [QueryKind.video, QueryKind.playlist],
    );
  });

  test('recusa texto, domínio, credencial, porta e parâmetros ambíguos', () {
    final review = LinkReview.parse('''
marcador-sintetico-privado
https://youtube.com.example.org/watch?v=aBcDeFg1234
https://usuario:segredo@youtube.com/watch?v=aBcDeFg1234
https://youtube.com:8443/watch?v=aBcDeFg1234
https://youtube.com/watch?v=aBcDeFg1234&v=aBcDeFg1235
ftp://youtube.com/watch?v=aBcDeFg1234
''');
    expect(review.invalid, 6);
    expect(review.links, isEmpty);
    expect(
      LinkReview.parse('a' * (LinkReview.maxLength + 1)).excessive,
      isTrue,
    );
    expect(LinkReview.parse('a\n' * LinkReview.maxLines).excessive, isTrue);
  });
}
