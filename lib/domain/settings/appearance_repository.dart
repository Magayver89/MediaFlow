import 'appearance_preference.dart';

abstract interface class AppearanceRepository {
  Future<AppearancePreference> read();
  Future<void> save(AppearancePreference preference);
}
