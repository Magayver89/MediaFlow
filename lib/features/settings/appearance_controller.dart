import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/file_appearance_repository.dart';
import '../../domain/settings/appearance_preference.dart';
import '../../domain/settings/appearance_repository.dart';

final appearanceRepositoryProvider = Provider<AppearanceRepository>(
  (ref) => FileAppearanceRepository.windows(),
);

typedef AppearanceState = ({AppearancePreference preference, bool saving});

final appearanceProvider =
    AsyncNotifierProvider<AppearanceController, AppearanceState>(
      AppearanceController.new,
      retry: (_, _) => null,
    );

class AppearanceController extends AsyncNotifier<AppearanceState> {
  @override
  Future<AppearanceState> build() async {
    final repository = ref.watch(appearanceRepositoryProvider);
    return (preference: await repository.read(), saving: false);
  }

  Future<void> save(AppearancePreference preference) async {
    final current = state.asData?.value;
    if (current == null || current.saving || current.preference == preference) {
      return;
    }

    state = AsyncData((preference: current.preference, saving: true));
    try {
      await ref.read(appearanceRepositoryProvider).save(preference);
      if (ref.mounted) {
        state = AsyncData((preference: preference, saving: false));
      }
    } catch (_) {
      if (ref.mounted) {
        state = AsyncData(current);
      }
      rethrow;
    }
  }
}
