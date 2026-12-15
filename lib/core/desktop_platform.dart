import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum DesktopEvent {
  clipboard,
  focus,
  openDownloads,
  pause,
  resume,
  stop,
  close,
}

abstract interface class DesktopPlatform {
  void listen(void Function(DesktopEvent, String?)? observer);
  Future<bool> send(String method, [Object? arguments]);
}

final desktopPlatformProvider = Provider<DesktopPlatform>(
  (ref) => WindowsDesktopPlatform(),
);

final class WindowsDesktopPlatform implements DesktopPlatform {
  static const _channel = MethodChannel('mediaflow/desktop');

  @override
  void listen(void Function(DesktopEvent, String?)? observer) {
    _channel.setMethodCallHandler(
      observer == null
          ? null
          : (call) async {
              final event = DesktopEvent.values
                  .where((event) => event.name == call.method)
                  .firstOrNull;
              if (event != null) {
                observer(
                  event,
                  call.arguments is String ? call.arguments : null,
                );
              }
            },
    );
  }

  @override
  Future<bool> send(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<bool>(method, arguments) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
