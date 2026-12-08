import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/features/settings/diagnostics_panel.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/infrastructure/infrastructure_diagnostics.dart';
import 'package:mediaflow/services/infrastructure/windows_storage_probe.dart';
import 'package:mediaflow/services/process/process_runner.dart';

final class _PendingDiagnostics implements InfrastructureDiagnostics {
  final result = Completer<InfrastructureReport>();
  ProcessCancellation? cancellation;

  @override
  Future<void> configure(InfrastructurePath key, String? path) async {}

  @override
  Future<InfrastructureReport> inspect({ProcessCancellation? cancellation}) {
    this.cancellation = cancellation;
    return result.future;
  }
}

void main() {
  testWidgets(
    'diagnóstico pendente mantém a interface responsiva e exibe ausência real',
    (tester) async {
      final service = _PendingDiagnostics();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            infrastructureDiagnosticsProvider.overrideWithValue(service),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: DiagnosticsPanel()),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Executar diagnóstico'));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      service.result.complete(
        InfrastructureReport(
          database: (
            path: r'C:\Data\mediaflow.db',
            sqliteVersion: '3.53.0',
            schemaVersion: 1,
            problem: null,
          ),
          settings: InfrastructureSettings(),
          engines: [
            (
              kind: EngineKind.ytDlp,
              state: EngineState.missing,
              path: null,
              version: null,
            ),
          ],
          storage: (
            state: StorageState.notConfigured,
            path: null,
            availableBytes: null,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Ambiente requer atenção'), findsOneWidget);
      expect(find.text('Componente ausente'), findsOneWidget);
      expect(find.text('Executar novamente'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('sair do painel cancela as sondagens em andamento', (
    tester,
  ) async {
    final service = _PendingDiagnostics();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          infrastructureDiagnosticsProvider.overrideWithValue(service),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: DiagnosticsPanel()),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Executar diagnóstico'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(service.cancellation?.isCancelled, isTrue);
    service.result.completeError(StateError('cancelado'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
