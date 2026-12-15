import '../catalog/artifact_validation.dart';
import '../catalog/native_output.dart';
import '../catalog/planning.dart';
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
  processingQueued('Aguardando processamento'),
  paused('Pausado'),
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
    processingQueued ||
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
  paused('Fila pausada.'),
  stopped('Fila interrompida pelo usuário.'),
  unavailable('O vídeo está indisponível.'),
  network('Falha de rede.'),
  rateLimit('O serviço limitou o acesso a este vídeo (HTTP 429).'),
  providerLimit(
    'O serviço suspendeu as solicitações. Aguarde o período informado.',
  ),
  transient('Falha temporária na resposta do serviço.'),
  authentication('O serviço exige autenticação.'),
  accessSourceChanged(
    'A fonte de acesso mudou. Teste o acesso e autorize a fonte atual para este lote.',
  ),
  sessionExpired(
    'A sessão expirou. Revise a fonte autorizada e teste o acesso.',
  ),
  accessDenied('O provedor recusou o acesso.'),
  captcha('O provedor exige CAPTCHA.'),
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
    'Novas execuções estão suspensas. Há uma publicação que precisa de reconciliação.',
  ),
  io('O armazenamento retornou um erro.');

  const ExecutionIssue(this.label);
  final String label;
  bool get stopsBatch => switch (this) {
    providerLimit ||
    authentication ||
    accessSourceChanged ||
    sessionExpired ||
    accessDenied ||
    captcha ||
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
    providerLimit ||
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
    accessSourceChanged ||
    sessionExpired ||
    accessDenied ||
    captcha ||
    robot ||
    rateLimit => true,
    _ => false,
  };
}

final class ExecutionFailure implements Exception {
  const ExecutionFailure(this.issue, [this.detail, this.retryNotBefore]);
  final ExecutionIssue issue;
  final String? detail;
  final DateTime? retryNotBefore;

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
    this.output,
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
  final OutputOptions? output;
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

typedef PublicationRecovery = ({
  ExecutionPlan plan,
  int attempt,
  int? batch,
  PublicationIntent intent,
  String stagePath,
  String stageIdentity,
});

abstract interface class ExecutionRecoveryRepository {
  Future<List<PublicationRecovery>> pendingPublications();
  Future<void> confirmRecovered(PublicationRecovery candidate);
  Future<void> reopenRecovered(PublicationRecovery candidate);
}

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
