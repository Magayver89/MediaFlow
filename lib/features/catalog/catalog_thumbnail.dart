import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../domain/catalog/thumbnail_url.dart';
import '../../services/catalog/thumbnail_source.dart';

class CatalogThumbnail extends StatelessWidget {
  const CatalogThumbnail(this.address, {super.key});

  final Uri? address;

  @override
  Widget build(BuildContext context) {
    const placeholder = Icon(Icons.movie_outlined, size: 18);
    final uri = approvedThumbnailUrl(address);
    if (uri == null) return placeholder;
    return Image(
      image: ResizeImage(
        _ThumbnailImage(uri),
        width: (48 * MediaQuery.devicePixelRatioOf(context)).ceil(),
      ),
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => placeholder,
    );
  }
}

final class _ThumbnailImage extends ImageProvider<_ThumbnailImage> {
  const _ThumbnailImage(this._address);

  final Uri _address;

  @override
  Future<_ThumbnailImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _ThumbnailImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: key._decode(decode),
    scale: 1,
    debugLabel: 'Miniatura do YouTube',
  );

  Future<ui.Codec> _decode(ImageDecoderCallback decode) async {
    try {
      final bytes = await const ThumbnailSource().fetch(_address);
      if (bytes == null) throw StateError('Miniatura indisponível.');
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      throw StateError('Miniatura indisponível.');
    }
  }

  @override
  bool operator ==(Object other) =>
      other is _ThumbnailImage && other._address == _address;

  @override
  int get hashCode => _address.hashCode;
}
