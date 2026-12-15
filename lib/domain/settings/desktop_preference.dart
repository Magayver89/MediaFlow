enum DesktopPreference {
  clipboard('Monitorar links copiados'),
  minimize('Minimizar para a bandeja'),
  notifications('Notificações de downloads');

  const DesktopPreference(this.label);

  final String label;
  String get key => 'desktop.$name';
}
