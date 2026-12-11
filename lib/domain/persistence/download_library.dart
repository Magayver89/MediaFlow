enum LibraryFileState {
  available('Disponível'),
  missing('Ausente'),
  changed('Alterado'),
  replaced('Substituído'),
  unavailable('Unidade indisponível'),
  permissionDenied('Acesso negado'),
  uncertain('Publicação pendente de reconciliação'),
  unknown('Identidade desconhecida');

  const LibraryFileState(this.label);
  final String label;
}

typedef LibraryFile = ({
  String path,
  String format,
  int bytes,
  String? physicalKey,
  String? sha256,
  bool superseded,
});

typedef LibraryEntry = ({
  int id,
  int jobId,
  String videoId,
  String title,
  String? channel,
  String? playlist,
  String requested,
  String mode,
  String? videoCodec,
  String? audioCodec,
  String? encoder,
  bool streamCopy,
  int? durationMs,
  int? height,
  int? bitrate,
  int createdAt,
  LibraryFile file,
});

typedef LibraryAttempt = ({
  int number,
  String status,
  int startedAt,
  String? encoder,
});

abstract interface class DownloadLibrary {
  Future<List<LibraryEntry>> entries({bool inactive = false});
  Future<List<LibraryAttempt>> attempts(int jobId);
}
