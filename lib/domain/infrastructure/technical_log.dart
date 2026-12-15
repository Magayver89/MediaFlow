enum LogLevel {
  info('INFO'),
  warn('WARN'),
  error('ERROR');

  const LogLevel(this.label);
  final String label;
}

enum LogComponent {
  application('MediaFlow'),
  access('Acesso'),
  ytDlp('yt-dlp'),
  ffmpeg('FFmpeg'),
  ffprobe('FFprobe'),
  deno('Deno'),
  updates('Atualizações');

  const LogComponent(this.label);
  final String label;
}

enum LogOperation {
  process('Processo local'),
  accessTest('Teste de acesso'),
  configuration('Configuração'),
  diagnostics('Diagnóstico'),
  lookup('Consulta de versão'),
  verifyPackage('Verificação do pacote'),
  activate('Ativação'),
  rollback('Restauração'),
  recover('Recuperação'),
  dispatch('Despacho');

  const LogOperation(this.label);
  final String label;
}

enum LogOutcome {
  succeeded('Concluído'),
  failed('Falhou'),
  cancelled('Cancelado'),
  timeout('Tempo esgotado'),
  engineUnavailable('Motor indisponível'),
  authentication('Autenticação exigida'),
  expired('Sessão expirada'),
  humanVerification('Verificação humana exigida'),
  limited('Bloqueio do provedor'),
  network('Falha de rede'),
  integrity('Integridade inválida'),
  busy('Execução ativa'),
  uncertainty('Reconciliação pendente'),
  unavailable('Indisponível'),
  sourceChanged('Fonte alterada'),
  consultationOnly('Consulta concluída, sessão não comprovada');

  const LogOutcome(this.label);
  final String label;
}

typedef TechnicalLog = ({
  DateTime recordedAt,
  LogLevel level,
  LogComponent component,
  LogOperation operation,
  LogOutcome outcome,
  int? durationMs,
  int? exitCode,
  QueueLogEvent? queueEvent,
});

enum QueueLogEvent {
  authorized('Lote autorizado'),
  started('Lote iniciado'),
  done('Tarefa concluída'),
  failed('Tarefa falhou'),
  blocked('Tarefa bloqueada'),
  cancelled('Tarefa cancelada'),
  paused('Execução pausada'),
  interrupted('Execução interrompida'),
  drained('Lote finalizado'),
  suspended('Lote suspenso'),
  recovered('Tentativa recuperada'),
  providerBackoff('Espera do provedor'),
  transientRetry('Nova tentativa'),
  itemResumed('Tarefa retomada'),
  itemPaused('Tarefa pausada'),
  itemInterrupted('Tarefa interrompida'),
  requestedPause('Pausa solicitada'),
  requestedCancel('Cancelamento solicitado'),
  requestedInterrupted('Interrupção solicitada');

  const QueueLogEvent(this.label);
  final String label;
}

String renderTechnicalLog(TechnicalLog event) => [
  event.recordedAt.toLocal().toIso8601String(),
  event.level.label,
  event.component.label,
  event.operation.label,
  if (event.queueEvent case final queue?) queue.label,
  event.outcome.label,
  if (event.durationMs != null) '${event.durationMs} ms',
  if (event.exitCode != null) 'Código ${event.exitCode}',
].join(' · ');
