import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/catalog/metadata.dart';
import '../../domain/catalog/planning.dart';
import '../../domain/catalog/subtitle_selection.dart';
import '../../domain/execution/execution.dart';
import '../../domain/persistence/download_library.dart';
import '../../services/execution/subtitle_service.dart';
import '../../services/process/process_runner.dart';
import 'execution_controller.dart';
import 'subtitle_providers.dart';

class SubtitleDialog extends ConsumerStatefulWidget {
  const SubtitleDialog({
    super.key,
    required this.videoId,
    required this.title,
    this.destination = '',
    this.media,
    this.initialLanguage,
    this.initialFormat,
    this.initialAutomatic = false,
  });
  final String videoId;
  final String title;
  final String destination;
  final LibraryEntry? media;
  final String? initialLanguage;
  final SubtitleFormat? initialFormat;
  final bool initialAutomatic;

  @override
  ConsumerState<SubtitleDialog> createState() => _SubtitleDialogState();
}

class _SubtitleDialogState extends ConsumerState<SubtitleDialog> {
  late final _destination = TextEditingController(
    text: widget.media == null
        ? widget.destination
        : p.windows.dirname(widget.media!.file.path),
  );
  ProcessCancellation? _active;
  VideoMetadata? _details;
  late var _format = widget.initialFormat ?? SubtitleFormat.srt;
  var _mode = SubtitleMode.separate;
  late var _auto = widget.initialAutomatic;
  late String? _language = widget.initialLanguage;
  String? _message;

  Future<void> _chooseFolder() async {
    try {
      final selected = await const MethodChannel(
        'mediaflow/windows_paths',
      ).invokeMethod<String>('pickDirectory');
      if (mounted && selected != null) _destination.text = selected;
    } catch (_) {
      if (mounted) setState(() => _message = 'Informe a pasta de destino.');
    }
  }

  Future<void> _query() => _work((service, signal) async {
    final detail = await service.available(widget.videoId, signal);
    if (!mounted || signal.isCancelled) return;
    setState(() {
      _details = detail;
      if (subtitleTracks(detail).isEmpty) {
        _message = 'O vídeo não possui legendas disponíveis.';
      }
    });
  });

  Future<void> _download() async {
    if (_details == null) return;
    final media = widget.media;
    if (_mode != SubtitleMode.separate) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Acrescentar faixa ao MP4?'),
          content: const Text(
            'O MediaFlow vai verificar a mídia atual, publicar a nova versão e preservar a anterior como backup.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Voltar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Autorizar nova versão'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
    }
    await _work((service, signal) async {
      final options = OutputOptions(
        subtitles: true,
        allowAutomatic: _auto,
        language: _language,
        subtitleFormat: _format,
        subtitleMode: _mode,
      );
      final result = _mode == SubtitleMode.separate || media == null
          ? await service.downloadOnly(
              videoId: widget.videoId,
              title: widget.title,
              destination: WindowsPath.parse(
                _destination.text.trim(),
                localOnly: true,
              ),
              options: options,
              signal: signal,
              mediaArtifactId: media?.id,
            )
          : await service.embedExisting(media, options, signal);
      if (!mounted) return;
      ref.invalidate(subtitleEntriesProvider);
      ref.invalidate(executionTasksProvider);
      setState(
        () => _message = switch (result) {
          SubtitleResult.separate => 'Arquivo de legenda publicado.',
          SubtitleResult.embedded => 'Faixa de legenda publicada no MP4.',
          SubtitleResult.both => 'Faixa MP4 e arquivo de legenda publicados.',
          SubtitleResult.embeddedWithSidecarIssue =>
            'Faixa MP4 publicada. O arquivo de legenda ficou pendente.',
          SubtitleResult.unavailable =>
            'Idioma ou origem da legenda indisponível.',
        },
      );
    });
  }

  Future<void> _work(
    Future<void> Function(SubtitleService, ProcessCancellation) task,
  ) async {
    if (_active != null) return;
    final signal = ProcessCancellation();
    setState(() {
      _active = signal;
      _message = null;
    });
    try {
      await task(ref.read(subtitleServiceProvider), signal);
    } on ExecutionFailure catch (error) {
      if (mounted) setState(() => _message = 'Legenda: ${error.issue.label}');
    } on FormatException {
      if (mounted) {
        setState(
          () =>
              _message = 'Informe uma pasta Windows absoluta em unidade local.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'Não foi possível concluir a operação da legenda.',
        );
      }
    } finally {
      if (mounted) {
        ref.invalidate(subtitleEntriesProvider);
        setState(() => _active = null);
      }
    }
  }

  @override
  void dispose() {
    _active?.cancel();
    _destination.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = _details;
    final busy = _active != null;
    final choices = video == null
        ? const <SubtitleTrack>[]
        : subtitleTracks(video);
    final enabled = <String, String>{
      for (final track in choices.where((track) => !track.automatic))
        track.language: '${track.language} · oficial',
      if (_auto)
        for (final track in choices.where((track) => track.automatic))
          if (!choices.any(
            (other) =>
                !other.automatic &&
                other.language.toLowerCase() == track.language.toLowerCase(),
          ))
            track.language: '${track.language} · automática',
    };
    final savedUnavailable =
        _language != null && !enabled.containsKey(_language);
    return AlertDialog(
      title: Text('Legendas de ${widget.title}'),
      content: SizedBox(
        width: 490,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_mode == SubtitleMode.separate)
                TextField(
                  controller: _destination,
                  enabled: !busy,
                  decoration: InputDecoration(
                    labelText: 'Pasta da legenda',
                    suffixIcon: IconButton(
                      onPressed: busy ? null : _chooseFolder,
                      icon: const Icon(Icons.folder_open),
                      tooltip: 'Escolher pasta',
                    ),
                  ),
                ),
              if (video != null) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Permitir legendas automáticas'),
                  value: _auto,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => _auto = value),
                ),
                DropdownButtonFormField<String>(
                  key: ValueKey((_language, _auto)),
                  initialValue: _language ?? '',
                  decoration: const InputDecoration(labelText: 'Idioma'),
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text('Preferência de idioma'),
                    ),
                    if (savedUnavailable)
                      DropdownMenuItem(
                        value: _language,
                        child: Text('$_language · indisponível'),
                      ),
                    for (final choice in enabled.entries)
                      DropdownMenuItem(
                        value: choice.key,
                        child: Text(choice.value),
                      ),
                  ],
                  onChanged: busy
                      ? null
                      : (value) => setState(
                          () => _language = value == '' ? null : value,
                        ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<SubtitleFormat>(
                  initialValue: _format,
                  decoration: const InputDecoration(
                    labelText: 'Formato de legenda',
                  ),
                  items: [
                    for (final format in SubtitleFormat.values)
                      DropdownMenuItem(
                        value: format,
                        child: Text(format.name.toUpperCase()),
                      ),
                  ],
                  onChanged: busy
                      ? null
                      : (value) => setState(() => _format = value!),
                ),
                if (widget.media?.mode == 'mp4') ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<SubtitleMode>(
                    initialValue: _mode,
                    decoration: const InputDecoration(labelText: 'Publicação'),
                    items: const [
                      DropdownMenuItem(
                        value: SubtitleMode.separate,
                        child: Text('Arquivo separado'),
                      ),
                      DropdownMenuItem(
                        value: SubtitleMode.embedded,
                        child: Text('Faixa no MP4'),
                      ),
                      DropdownMenuItem(
                        value: SubtitleMode.both,
                        child: Text('Arquivo separado e faixa no MP4'),
                      ),
                    ],
                    onChanged: busy
                        ? null
                        : (value) => setState(() => _mode = value!),
                  ),
                ],
              ],
              if (busy)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(),
                ),
              if (_message case final message?)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(liveRegion: true, child: Text(message)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? _active!.cancel : () => Navigator.pop(context),
          child: Text(busy ? 'Cancelar operação' : 'Fechar'),
        ),
        OutlinedButton(
          onPressed: busy ? null : _query,
          child: const Text('Consultar idiomas'),
        ),
        FilledButton(
          onPressed: busy || enabled.isEmpty || savedUnavailable
              ? null
              : _download,
          child: Text(
            _mode == SubtitleMode.separate
                ? 'Baixar só legenda'
                : 'Publicar legenda',
          ),
        ),
      ],
    );
  }
}
