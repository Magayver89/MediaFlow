import 'dart:ffi' as ffi;
import 'dart:convert';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/desktop_platform.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/domain/settings/desktop_preference.dart';
import 'package:path/path.dart' as p;

void registerP07NativeTests() {
  final release = Platform.environment['MEDIAFLOW_P07_RELEASE'];
  testWidgets(
    'P07 Release preserva o lease ao minimizar e libera ao sair',
    (tester) async {
      await tester.runAsync(() async {
        final root = await Directory.systemTemp.createTemp(
          'mediaflow-p07-release-',
        );
        final local = p.join(root.path, 'local');
        final roaming = await Directory(p.join(root.path, 'roaming')).create();
        final data = p.join(local, 'MediaFlow', 'data');
        final settings = SqliteInfrastructureSettings(
          p.join(data, 'mediaflow.db'),
        );
        expect((await settings.initialize()).problem, isNull);
        await settings.saveDesktopPreference(DesktopPreference.minimize, true);
        final process = await Process.start(
          release!,
          const [],
          workingDirectory: p.dirname(release),
          environment: {'LOCALAPPDATA': local, 'APPDATA': roaming.path},
        );
        final stdout = process.stdout.drain<void>();
        final stderr = process.stderr.drain<void>();
        final lockFile = File(p.join(data, 'execution.lock'));
        Future<bool> blocked(int from, int to) async {
          final lock = await lockFile.open(mode: FileMode.append);
          try {
            await lock.lock(FileLock.exclusive, from, to);
            return false;
          } on FileSystemException {
            return true;
          } finally {
            await lock.close();
          }
        }

        try {
          _CurrentWindow? window;
          for (var attempt = 0; attempt < 160 && window == null; attempt++) {
            final candidate = _CurrentWindow(process.pid);
            if (candidate.found && await blocked(3, 4)) {
              window = candidate;
            } else {
              await Future<void>.delayed(const Duration(milliseconds: 75));
            }
          }
          expect(window, isNotNull);
          window!.message(0x0112, 0, parameter: 0xf020); // SC_MINIMIZE
          await Future<void>.delayed(const Duration(milliseconds: 350));
          expect(!window.visible || window.minimized, isTrue);
          expect(await blocked(2, 3), isTrue);
          expect(await blocked(0, 3), isTrue);
          window.message(0x0010, 0);
          expect(
            await process.exitCode.timeout(const Duration(seconds: 10)),
            0,
          );
          expect(await blocked(2, 3), isFalse);
          expect(await blocked(3, 4), isFalse);
        } finally {
          process.kill();
          await process.exitCode;
          await Future.wait([stdout, stderr]);
          await root.delete(recursive: true);
        }
      });
    },
    skip: release == null,
  );

  testWidgets('P07 executa bandeja Win32 na janela do processo isolado', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Text('Fixture P07')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final window = _CurrentWindow(pid);
      expect(window.found, isTrue);
      final platform = WindowsDesktopPlatform();
      final events = <DesktopEvent>[];
      platform.listen((event, _) => events.add(event));
      try {
        expect(await platform.send('hide'), isFalse);
        expect(window.visible, isTrue);
        expect(await platform.send('configure', {'enabled': true}), isTrue);
        expect(await platform.send('notify', 'Evento sintético'), isFalse);
        expect(
          await platform.send('menu', {
            'summary': '2 baixando · 1 processando · 3 aguardando',
            'pause': true,
            'stop': true,
          }),
          isTrue,
        );

        final visibleSample = await _idleSample();
        final hidden = await platform.send('hide');
        expect(window.visible, !hidden);
        final hiddenSample = hidden ? await _idleSample() : null;
        if (hidden) {
          window.message(0x8000 + 17, 0x0400); // NIN_SELECT
          await Future<void>.delayed(const Duration(milliseconds: 125));
          expect(window.visible, isTrue);
          expect(await platform.send('hide'), isTrue);
          window.recreateTaskbar();
          await Future<void>.delayed(const Duration(milliseconds: 125));
          window.message(0x8000 + 17, 0x0400);
          await Future<void>.delayed(const Duration(milliseconds: 125));
          expect(window.visible, isTrue);
        }
        window.message(0x0010, 0); // WM_CLOSE pede confirmação ao Dart.
        await Future<void>.delayed(const Duration(milliseconds: 125));
        expect(
          events.where((event) => event == DesktopEvent.close),
          hasLength(1),
        );
        expect(window.visible, isTrue);
        expect(
          events.where((event) => event == DesktopEvent.clipboard),
          isEmpty,
        );
        expect(
          await platform.send('configure', {
            'enabled': true,
            'notifications': true,
          }),
          isTrue,
        );
        final notification = await platform.send(
          'notify',
          'Ensaio sintético da notificação MediaFlow.',
        );
        if (hidden) expect(notification, isTrue);
        // NIN_BALLOONUSERCLICK direcionado somente ao HWND em teste.
        window.message(0x8000 + 17, 0x0405);
        await Future<void>.delayed(const Duration(milliseconds: 125));
        expect(
          events.where((event) => event == DesktopEvent.openDownloads),
          hasLength(1),
        );
        // ignore: avoid_print
        print('P07 notification accepted by shell: $notification');
        // O agente hospedado pode não ter Explorer na estação do runner.
        // Nesse caso é verificado o fallback, com a janela visível.
        // ignore: avoid_print
        print(
          'P07 tray: ${hidden ? 'registro e restauração' : 'fallback visível'}',
        );
        // ignore: avoid_print
        print(
          'P07 metrics: ${jsonEncode({'visible': visibleSample, 'hidden': hiddenSample, 'clipboardEnabled': false})}',
        );
      } finally {
        await platform.send('configure', {'enabled': false});
        platform.listen(null);
      }
    });
  });
}

Future<Map<String, int>> _idleSample() async {
  final kernel = ffi.DynamicLibrary.open('kernel32.dll');
  final process = kernel.lookupFunction<ffi.IntPtr Function(), int Function()>(
    'GetCurrentProcess',
  )();
  final times = kernel
      .lookupFunction<
        ffi.Int32 Function(
          ffi.IntPtr,
          ffi.Pointer<ffi.Uint64>,
          ffi.Pointer<ffi.Uint64>,
          ffi.Pointer<ffi.Uint64>,
          ffi.Pointer<ffi.Uint64>,
        ),
        int Function(
          int,
          ffi.Pointer<ffi.Uint64>,
          ffi.Pointer<ffi.Uint64>,
          ffi.Pointer<ffi.Uint64>,
          ffi.Pointer<ffi.Uint64>,
        )
      >('GetProcessTimes');
  final values = calloc<ffi.Uint64>(4);
  int read() {
    expect(
      times(process, values, values + 1, values + 2, values + 3),
      isNonZero,
    );
    return values[2] + values[3];
  }

  try {
    final first = read();
    final clock = Stopwatch()..start();
    await Future<void>.delayed(const Duration(seconds: 1));
    return {
      'wallMs': clock.elapsedMilliseconds,
      'processCpuMs': (read() - first) ~/ 10000,
      'rssBytes': ProcessInfo.currentRss,
    };
  } finally {
    calloc.free(values);
  }
}

typedef _EnumProc = ffi.Int32 Function(ffi.IntPtr, ffi.IntPtr);

class _CurrentWindow {
  _CurrentWindow(int targetPid) {
    final enumerate = _user
        .lookupFunction<
          ffi.Int32 Function(
            ffi.Pointer<ffi.NativeFunction<_EnumProc>>,
            ffi.IntPtr,
          ),
          int Function(ffi.Pointer<ffi.NativeFunction<_EnumProc>>, int)
        >('EnumWindows');
    final owner = _user
        .lookupFunction<
          ffi.Uint32 Function(ffi.IntPtr, ffi.Pointer<ffi.Uint32>),
          int Function(int, ffi.Pointer<ffi.Uint32>)
        >('GetWindowThreadProcessId');
    final process = calloc<ffi.Uint32>();
    final callback = ffi.NativeCallable<_EnumProc>.isolateLocal((
      int window,
      int _,
    ) {
      owner(window, process);
      if (process.value == targetPid && _visible(window) != 0) {
        _window = window;
        return 0;
      }
      return 1;
    }, exceptionalReturn: 0);
    try {
      enumerate(callback.nativeFunction, 0);
    } finally {
      callback.close();
      calloc.free(process);
    }
  }

  final _user = ffi.DynamicLibrary.open('user32.dll');
  late final _visible = _user
      .lookupFunction<ffi.Int32 Function(ffi.IntPtr), int Function(int)>(
        'IsWindowVisible',
      );
  late final _post = _user
      .lookupFunction<
        ffi.Int32 Function(ffi.IntPtr, ffi.Uint32, ffi.UintPtr, ffi.IntPtr),
        int Function(int, int, int, int)
      >('PostMessageW');
  late final _minimized = _user
      .lookupFunction<ffi.Int32 Function(ffi.IntPtr), int Function(int)>(
        'IsIconic',
      );
  int _window = 0;

  bool get found => _window != 0;
  bool get visible => _visible(_window) != 0;
  bool get minimized => _minimized(_window) != 0;

  void message(int message, int data, {int parameter = 0}) =>
      expect(_post(_window, message, parameter, data), isNonZero);

  void recreateTaskbar() {
    final register = _user
        .lookupFunction<
          ffi.Uint32 Function(ffi.Pointer<Utf16>),
          int Function(ffi.Pointer<Utf16>)
        >('RegisterWindowMessageW');
    final name = 'TaskbarCreated'.toNativeUtf16();
    try {
      // Mensagem somente para o HWND isolado, sem reiniciar o Explorer.
      message(register(name), 0);
    } finally {
      calloc.free(name);
    }
  }
}
