import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../domain/catalog/link_review.dart';
import '../../domain/catalog/youtube_link.dart';

class LinkReviewDialog extends StatefulWidget {
  const LinkReviewDialog({super.key, this.initialText = ''});

  final String initialText;

  @override
  State<LinkReviewDialog> createState() => _LinkReviewDialogState();
}

class _LinkReviewDialogState extends State<LinkReviewDialog> {
  late final _input = TextEditingController(text: widget.initialText);
  LinkReview? _review;
  final _selected = <YoutubeLink, QueryKind?>{};

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _reviewLinks() {
    setState(() {
      final review = _review = LinkReview.parse(_input.text);
      _selected
        ..clear()
        ..addEntries(
          review.links.map(
            (link) => MapEntry(
              link,
              link.isMixed
                  ? null
                  : link.videoId == null
                  ? QueryKind.playlist
                  : QueryKind.video,
            ),
          ),
        );
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final review = _review;
    final chosen = [
      for (final link in review?.links ?? const <YoutubeLink>[])
        if (_selected[link] case final kind?) (link: link, kind: kind),
    ];
    final queries = uniqueLinkQueries(chosen);
    String count(int value, String label) =>
        '$value $label${value == 1 ? '' : 's'}';
    return AlertDialog(
      title: const Text('Vários links'),
      scrollable: true,
      content: SizedBox(
        width: 510,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              autofocus: true,
              controller: _input,
              minLines: 3,
              maxLines: 5,
              maxLength: LinkReview.maxLength,
              maxLengthEnforcement: MaxLengthEnforcement.none,
              inputFormatters: [
                TextInputFormatter.withFunction((oldValue, newValue) {
                  if (newValue.text.length <= LinkReview.maxLength) {
                    return newValue;
                  }
                  setState(() => _review = LinkReview.parse(newValue.text));
                  return oldValue;
                }),
              ],
              decoration: const InputDecoration(
                labelText: 'Links do YouTube',
                hintText: 'Um link por linha',
                alignLabelWithHint: true,
              ),
              onChanged: (_) {
                if (_review != null) setState(() => _review = null);
              },
            ),
            if (review != null) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  review.excessive
                      ? 'Use até ${LinkReview.maxLines} linhas e '
                            '${LinkReview.maxLength} caracteres.'
                      : [
                          count(review.links.length, 'válido'),
                          count(review.invalid, 'inválido'),
                          count(
                            review.duplicates + chosen.length - queries.length,
                            'duplicado',
                          ),
                        ].join(' · '),
                ),
              ),
              for (final link in review.links) ...[
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _selected.containsKey(link),
                  title: Text(
                    link.canonical,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onChanged: (checked) => setState(() {
                    if (checked == true) {
                      _selected[link] = link.isMixed
                          ? null
                          : link.videoId != null
                          ? QueryKind.video
                          : QueryKind.playlist;
                    } else {
                      _selected.remove(link);
                    }
                  }),
                ),
                if (link.isMixed && _selected.containsKey(link))
                  DropdownButtonFormField<QueryKind>(
                    key: ValueKey(link.canonical),
                    initialValue: _selected[link],
                    decoration: const InputDecoration(
                      labelText: 'Escopo da consulta',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: QueryKind.video,
                        child: Text('Apenas o vídeo'),
                      ),
                      DropdownMenuItem(
                        value: QueryKind.playlist,
                        child: Text('Playlist completa'),
                      ),
                    ],
                    onChanged: (kind) => setState(() => _selected[link] = kind),
                  ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: colors.onSurface),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        OutlinedButton(
          style: OutlinedButton.styleFrom(foregroundColor: colors.onSurface),
          onPressed: _reviewLinks,
          child: const Text('Revisar links'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: colors.secondary,
            foregroundColor: colors.onSecondary,
          ),
          onPressed:
              review == null || queries.isEmpty || _selected.containsValue(null)
              ? null
              : () => Navigator.pop(context, queries),
          child: const Text('Consultar selecionados'),
        ),
      ],
    );
  }
}
