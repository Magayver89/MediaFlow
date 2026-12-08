# Ícones
O [SVG aprovado](../logos/mediaflow.svg) é a fonte do ícone do Windows. O comando abaixo gera o ícone a partir da raiz, após `flutter pub get --enforce-lockfile`.

```powershell
flutter test --no-pub scripts/generate_windows_icon_test.dart
```

O gerador produz `windows/runner/resources/app_icon.ico` com imagens transparentes de 16, 20, 24, 32, 40, 48, 64, 128 e 256 pixels. O runner incorpora esse arquivo por meio de `Runner.rc`. O ICO é gerado localmente e no CI e fica fora do Git.
