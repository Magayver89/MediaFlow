final class QueueLimits {
  const QueueLimits({this.downloads = 1, this.processing = 1})
    : assert(downloads >= 1 && downloads <= 5),
      assert(processing >= 1 && processing <= 5);

  final int downloads;
  final int processing;

  factory QueueLimits.read(Object? downloads, Object? processing) {
    int limit(Object? value) =>
        value is int && value >= 1 && value <= 5 ? value : 1;
    return QueueLimits(
      downloads: limit(downloads),
      processing: limit(processing),
    );
  }

  /// Só há evidência de uma sessão por adaptador. A fila usa múltiplas
  /// conversões em CPU quando o usuário escolhe explicitamente esse encoder.
  QueueLimits effective({
    required bool cpuOnly,
    required int logicalProcessors,
  }) {
    final capacity = logicalProcessors ~/ 2;
    final effective = cpuOnly ? processing.clamp(1, capacity.clamp(1, 5)) : 1;
    return QueueLimits(downloads: downloads, processing: effective);
  }
}
