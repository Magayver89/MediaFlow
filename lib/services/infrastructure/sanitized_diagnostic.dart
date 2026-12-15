import 'dart:convert';

import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/execution/queue_limits.dart';
import '../../domain/infrastructure/access_configuration.dart';
import '../../domain/infrastructure/technical_log.dart';
import '../execution/windows_publication.dart';
import 'infrastructure_diagnostics.dart';
import 'application_update_journal.dart';
import 'windows_storage_probe.dart';

String? diagnosticVersion(String? value) {
  if (value == null || value.length > 48) return null;
  return RegExp(
        r'^v?\d{1,4}\.\d{1,4}(?:\.\d{1,4})?(?:\+\d{1,8}|-essentials_build(?:-www\.gyan\.dev)?)?$',
      ).hasMatch(value)
      ? value
      : null;
}

String renderSanitizedDiagnostic(
  InfrastructureReport report,
  List<TechnicalLog> logs, {
  required bool queueActive,
  required bool publicationUncertain,
  String? appVersion,
  AccessMode? accessMode,
  QueueLimits? limits,
  DateTime? providerDeadline,
  ApplicationUpdatePhase? updatePhase,
}) {
  final schema = report.database.schemaVersion;
  final storage = report.storage;
  final version = diagnosticVersion(appVersion);
  return [
    'Diagnóstico sanitizado do MediaFlow',
    if (version != null) 'Versão do aplicativo $version',
    if (schema != null)
      'SQLite · esquema $schema'
    else
      'SQLite · diagnóstico indisponível',
    if (diagnosticVersion(report.database.sqliteVersion) case final sqlite?)
      'Motor SQLite $sqlite',
    if (accessMode != null) 'Modo de acesso · ${accessMode.label}',
    if (limits != null)
      'Fila · ${limits.downloads} downloads e ${limits.processing} conversões configurados',
    if (providerDeadline != null)
      'Prazo do provedor · ${providerDeadline.toUtc().toIso8601String()}',
    if (updatePhase != null)
      switch (updatePhase) {
        ApplicationUpdatePhase.idle => 'Atualizações · sem atividade',
        ApplicationUpdatePhase.preparing => 'Atualizações · preparando',
        ApplicationUpdatePhase.validated => 'Atualizações · pacote validado',
        ApplicationUpdatePhase.waiting =>
          'Atualizações · aguardando fechamento',
        ApplicationUpdatePhase.health => 'Atualizações · verificação de saúde',
        ApplicationUpdatePhase.migrating =>
          'Atualizações · verificando evolução do banco em cópia',
        ApplicationUpdatePhase.opening =>
          'Atualizações · verificando abertura operacional',
        ApplicationUpdatePhase.openingFailed =>
          'Atualizações · abertura pendente de recuperação',
        ApplicationUpdatePhase.confirmed => 'Atualizações · versão confirmada',
        ApplicationUpdatePhase.rolledBack =>
          'Atualizações · versão anterior restaurada',
        ApplicationUpdatePhase.recovery =>
          'Atualizações · recuperação pendente',
      },
    queueActive ? 'Fila em execução' : 'Fila sem execução local',
    publicationUncertain
        ? 'Publicação pendente de reconciliação'
        : 'Publicações verificadas',
    for (final engine in report.engines)
      [
        engine.kind.label,
        engine.state.description,
        ?diagnosticVersion(engine.version),
      ].join(' · '),
    if (storage != null)
      switch (storage.state) {
        StorageState.notConfigured => 'Destino sem configuração',
        StorageState.writable => 'Destino disponível para gravação',
        StorageState.missing => 'Destino ausente',
        StorageState.denied => 'Gravação no destino sem permissão',
        StorageState.unavailable => 'Destino indisponível',
      },
    if (storage?.availableBytes case final int bytes)
      'Espaço disponível · ${bytes ~/ (1024 * 1024)} MiB',
    '',
    'Registros técnicos',
    for (final event in logs) renderTechnicalLog(event),
  ].join('\n');
}

Future<void> writeSanitizedDiagnostic(String location, String text) async {
  final path = WindowsPath.parse(location, localOnly: true);
  if (p.windows.extension(path.value).toLowerCase() != '.txt') {
    throw const FormatException(
      'Selecione um arquivo de texto novo com extensão .txt.',
    );
  }
  await withPinnedUpdateDirectory(
    WindowsPath.parse(p.windows.dirname(path.value), localOnly: true),
    (_) => writeNewLocalFile(path, Stream.value(utf8.encode('$text\n'))),
  );
}
