import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/domain/catalog/planning.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';
import 'package:mediaflow/features/catalog/output_editor.dart';

void main() {
  testWidgets('rejeita taxa MP3 incompatível antes de aplicar o plano', (
    tester,
  ) async {
    final applied = <OutputOptions>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OutputEditor(
            options: OutputOptions(profile: OutputProfile.audio(225)),
            onApply: applied.add,
          ),
        ),
      ),
    );
    final apply = find.text('Aplicar opções');
    await tester.tap(apply);
    await tester.pump();
    expect(applied, isEmpty);
    expect(find.textContaining('Taxa incompatível'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '224');
    await tester.tap(apply);
    expect(applied.single.profile.bitrate, 224);
  });
}
