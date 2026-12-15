import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/settings/desktop_preference.dart';
import 'database_startup.dart';

/// Enabled only after the process holds the profile's operational lease.
final desktopSessionEnabledProvider = Provider<bool>((ref) => false);

final clipboardOwnerProvider = NotifierProvider<ClipboardOwner, bool>(
  ClipboardOwner.new,
);

class ClipboardOwner extends Notifier<bool> {
  @override
  bool build() => false;

  void acquired() => state = true;
}

final desktopPreferencesProvider =
    AsyncNotifierProvider<DesktopPreferences, Set<DesktopPreference>>(
      DesktopPreferences.new,
      retry: (_, _) => null,
    );

class DesktopPreferences extends AsyncNotifier<Set<DesktopPreference>> {
  bool _saving = false;

  @override
  Future<Set<DesktopPreference>> build() =>
      ref.watch(infrastructureSettingsProvider).loadDesktopPreferences();

  Future<void> save(DesktopPreference option, bool enabled) async {
    if (_saving || state.asData == null) return;
    if (option == DesktopPreference.clipboard &&
        !ref.read(clipboardOwnerProvider)) {
      throw StateError('O monitor pertence a outra janela.');
    }
    final previous = state.requireValue;
    final next = {...previous};
    enabled ? next.add(option) : next.remove(option);
    _saving = true;
    state = AsyncData(Set.unmodifiable(next));
    try {
      await ref
          .read(infrastructureSettingsProvider)
          .saveDesktopPreference(option, enabled);
    } catch (_) {
      if (ref.mounted && (option != DesktopPreference.clipboard || enabled)) {
        state = AsyncData(previous);
      }
      rethrow;
    } finally {
      _saving = false;
    }
  }
}
