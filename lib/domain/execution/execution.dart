import '../catalog/artifact_validation.dart';
import '../catalog/native_output.dart';
import '../persistence/job_repository.dart';
import '../../core/windows_path.dart';
import 'conversion_preferences.dart';

const supportedMp3Bitrates = {
  8,
  16,
  24,
  32,
  40,
  48,
  56,
  64,
  80,
  96,
  112,
  128,
  144,
  160,
  192,
  224,
  256,
  320,
};

enum ExecutionStage {
  waiting('Aguardando'),
  querying('Consultando'),
  downloading('Baixando'),
  downloadingVideo('Baixando vídeo'),
  downloadingAudio('Baixando áudio'),
  merging('Unificando'),
  converting('Convertendo'),
  validating('Validando'),
  publishing('Publicando'),
  done('Concluído'),
  failed('Falhou'),
  cancelled('Cancelado'),
  interrupted('Interrompido'),
  blocked('Bloqueado');

  const ExecutionStage(this.label);
  final String label;
  bool get running => switch (this) {
    querying ||
    downloading ||
    downloadingVideo ||
    downloadingAudio ||
    merging ||
    converting ||
    validating ||
    publishing => true,
    _ => false,
  };
}

enum ExecutionIssue {
  unavailableTask(
    'A tarefa já está em execução ou não possui um plano válido.',
  ),
  busy('Outra instância está executando uma seleção.'),
  unsupportedDestination(
    'A publicação exige um destino NTFS local, sem links ou redirecionamentos.',
  ),
  missingEngine(
    'Um motor necessário está ausente ou não está disponível. Confira Configurações.',
  ),
  start('Não foi possível iniciar o motor.'),
  interrupted('O download foi interrompido.'),
  timeout('O processo excedeu o tempo limite.'),
  cancelled('Execução cancelada.'),
  unavailable('O vídeo está indisponível.'),
  network('Falha de rede.'),
  rateLimit('O serviço limitou o acesso a este vídeo (HTTP 429).'),
  authentication('O serviço exige autenticação.'),
  robot('O serviço exige verificação humana.'),
  noFormat(
    'Não existe formato de origem compatível com a qualidade solicitada.',
  ),
  unsupportedBitrate(
    'O encoder MP3 não aceita a taxa escolhida. Registre um plano com uma taxa compatível.',
  ),
  conversion(
    'Falha ao converter a mídia. Os arquivos de origem disponíveis foram preservados.',
  ),
  nativeMerge(
    'Falha ao unificar sem conversão. Os arquivos de origem disponíveis foram preservados.',
  ),
  encoderUnavailable(
    'O encoder escolhido não passou na verificação. Confira Desempenho e conversão.',
  ),
  hardwareEncoding(
    'A codificação por hardware falhou. As faixas originais foram preservadas.',
  ),
  validation('A estrutura da mídia não pôde ser validada.'),
  diskFull('Espaço insuficiente no destino.'),
  storageUnavailable('A unidade de armazenamento está indisponível.'),
  permission('Permissão negada ou arquivo em uso.'),
  conflict('O destino está em conflito ou foi reservado por outra tarefa.'),
  changed(
    'A identidade do arquivo mudou. Revise o plano antes de tentar novamente.',
  ),
  reuse('A origem de reaproveitamento não pôde ser validada. Revise o plano.'),
  preservedSource(
    'As origens preservadas não puderam ser comprovadas. Revise o planejamento.',
  ),
  database('A confirmação no SQLite falhou. O estado requer revisão.'),
  uncertain(
    'A publicação precisa de reconciliação. Consulte os arquivos preservados.',
  ),
  io('O armazenamento retornou um erro.');

  const ExecutionIssue(this.label);
  final String label;
  bool get stopsBatch => switch (this) {
    authentication ||
    robot ||
    network ||
    missingEngine ||
    diskFull ||
    storageUnavailable ||
    database ||
    uncertain => true,
    _ => false,
  };
  bool get blocks => switch (this) {
    unavailableTask ||
    busy ||
    unsupportedDestination ||
    storageUnavailable ||
    conflict ||
    changed ||
    reuse ||
    preservedSource ||
    database ||
    uncertain ||
    permission ||
    unsupportedBitrate ||
    authentication ||
    robot ||
    rateLimit => true,
    _ => false,
  };
}

final class ExecutionFailure implements Exception {
  const ExecutionFailure(this.issue, [this.detail]);
  final ExecutionIssue issue;
  final String? detail;

  @override
  String toString() =>
      'ExecutionFailure(${issue.name}${detail == null ? '' : ', $detail'})';
}

final class ExecutionPlan {
  const ExecutionPlan({
    required this.id,
    required this.videoId,
    required this.title,
    required this.profile,
    required this.directory,
    required this.directoryKey,
    required this.file,
    required this.fileKey,
    required this.playlistId,
    required this.subtitlesPending,
    this.replacement,
    this.reuseSource,
    this.reuseObservation,
    this.native,
  });

  final int id;
  final String videoId;
  final String title;
  final OutputProfile profile;
  final WindowsPath directory;
  final String directoryKey;
  final WindowsPath file;
  final String fileKey;
  final String? playlistId;
  final bool subtitlesPending;
  final ArtifactStamp? replacement;
  final WindowsPath? reuseSource;
  final ArtifactStamp? reuseObservation;
  final NativePlan? native;
}

typedef ExecutionTask = ({
  int id,
  String title,
  String? playlistId,
  String? playlistTitle,
  int? position,
  String? channel,
  int? durationMs,
  String profile,
  String? plannedPath,
  String? publishedPath,
  String? stagingPath,
  int? height,
  int? bitrate,
  ExecutionStage stage,
  ExecutionIssue? issue,
  String? detail,
  List<String> warnings,
  bool runnable,
  bool subtitlesPending,
  int? retryAttempt,
  String? encoder,
  String? device,
  bool requiresReconciliation,
});

typedef ExecutionProgress = ({
  int jobId,
  ExecutionStage stage,
  int? bytes,
  int? total,
  double? speed,
  int? secondsRemaining,
  double? fraction,
  ConversionProgress? conversion,
});

typedef PublicationIntent = ({
  WindowsPath staging,
  WindowsPath path,
  ArtifactStamp observation,
  MediaExpectation media,
  String? backup,
});

typedef ExecutionResult = ({ExecutionStage stage, ExecutionIssue? issue});

typedef SourceTrack = ({
  String formatId,
  ArtifactStamp stamp,
  int durationMs,
  int? height,
  String? videoCodec,
  String? audioCodec,
});

typedef PreservedSources = ({
  WindowsPath staging,
  SourceTrack primary,
  SourceTrack? companion,
  String? artist,
  String? album,
  String? year,
});

typedef ExecutionClaim = ({
  ExecutionPlan plan,
  int attempt,
  PreservedSources? sources,
  ConversionPreferences conversion,
});

abstract interface class ExecutionRepository {
  Future<List<ExecutionTask>> tasks();
  Future<ExecutionClaim?> claim(
    int jobId, {
    int? retryAttempt,
    ConversionPreferences? batchConversion,
  });
  Future<void> recordEncoder(
    int jobId,
    int attempt,
    String encoder,
    String? device,
    String outcome,
  );
  Future<void> recordSources(
    ExecutionPlan plan,
    int attempt,
    PreservedSources sources,
  );
  Future<void> phase(
    int jobId,
    int attempt,
    ExecutionStage phase, {
    String? staging,
  });
  Future<void> assertReservation(
    ExecutionPlan plan,
    int attempt,
    String? physicalKey,
  );
  Future<void> prepare(
    ExecutionPlan plan,
    int attempt,
    PublicationIntent intent,
  );
  Future<void> complete(
    ExecutionPlan plan,
    int attempt,
    PublicationIntent intent,
    List<String> warnings,
  );
  Future<void> finish(
    int jobId,
    int attempt,
    ExecutionIssue issue, {
    bool uncertain = false,
    String? detail,
  });
}

abstract interface class ExecutionStagingLog {
  Future<void> recordStageIdentity(int attempt, String identity);
  Future<void> finishStaging(
    int attempt, {
    required bool removed,
    String? warning,
  });
}

ArtifactStamp? readArtifactStamp(Object? json) {
  if (json is! Map) return null;
  final key = json['physicalKey'];
  final digest = json['sha256'];
  final bytes = json['bytes'];
  final modified = json['modifiedMicros'];
  if (key is! String ||
      !key.startsWith('file-id:') ||
      digest is! String ||
      !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest) ||
      bytes is! int ||
      bytes < 0 ||
      modified is! int) {
    return null;
  }
  return (
    physicalKey: key,
    sha256: digest,
    bytes: bytes,
    modifiedMicros: modified,
  );
}
