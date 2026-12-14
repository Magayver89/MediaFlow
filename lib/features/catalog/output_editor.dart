import 'package:flutter/material.dart';

import '../../domain/catalog/metadata.dart';
import '../../domain/catalog/planning.dart';
import '../../domain/catalog/subtitle_selection.dart';
import '../../domain/execution/execution.dart';
import '../../domain/persistence/job_repository.dart';

class OutputEditor extends StatefulWidget {
  const OutputEditor({
    super.key,
    required this.options,
    required this.onApply,
    this.videos = const [],
    this.onReset,
  });
  final OutputOptions options;
  final List<VideoMetadata> videos;
  final ValueChanged<OutputOptions> onApply;
  final VoidCallback? onReset;

  @override
  State<OutputEditor> createState() => _OutputEditorState();
}

class _OutputEditorState extends State<OutputEditor> {
  late var _format = widget.options.profile.format;
  late var _quality = widget.options.profile.quality ?? VideoQuality.original;
  late var _rate = widget.options.profile.bitrate ?? 192;
  late var _custom = !{128, 192, 320}.contains(_rate);
  late var _enabled = widget.options.subtitles;
  late var _automatic = widget.options.allowAutomatic;
  late var _language = widget.options.language;
  late var _subtitle = widget.options.subtitleFormat;
  late var _mode = widget.options.subtitleMode;
  String? _error;

  void _apply() {
    if (_format == 'mp3' && !supportedMp3Bitrates.contains(_rate)) {
      setState(
        () => _error = 'Taxa incompatível. Escolha uma das taxas abaixo.',
      );
      return;
    }
    widget.onApply(
      OutputOptions(
        profile: switch (_format) {
          'mp3' => OutputProfile.audio(_rate),
          'original' => OutputProfile.original(_quality),
          _ => OutputProfile.video(_quality),
        },
        subtitles: _enabled,
        allowAutomatic: _automatic,
        language: _language,
        subtitleFormat: _subtitle,
        subtitleMode: _mode,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tracks = widget.videos.expand(subtitleTracks).toList();
    final available = <String, String>{
      if (_automatic)
        for (final track in tracks.where((track) => track.automatic))
          track.language: '${track.language} · automática',
      for (final track in tracks.where((track) => !track.automatic))
        track.language: '${track.language} · oficial',
    };
    final languages = available.keys.toList()..sort();
    final opts = OutputOptions(profile: OutputProfile.video(_quality));
    final resolution = widget.videos.length == 1
        ? opts.resolutionFor(widget.videos.single)
        : null;
    final formatsKnown =
        widget.videos.length == 1 && widget.videos.single.formats != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _choose(
          'Formato de saída',
          _format,
          {'original': 'Original — sem conversão', 'mp4': 'MP4', 'mp3': 'MP3'},
          (value) {
            setState(() {
              _format = value;
              if (value != 'mp4') _mode = SubtitleMode.separate;
            });
          },
        ),
        if (_format == 'original') ...[
          const Text(
            'Preserva os codecs disponibilizados pelo YouTube. O arquivo único mantém seus bytes e as faixas separadas são unificadas sem recodificação.',
          ),
          const SizedBox(height: 14),
        ],
        if (_format != 'mp3') ...[
          _choose('Qualidade', _quality, const {
            VideoQuality.original: 'Melhor disponível',
            VideoQuality.high: 'Alta (até 1080p)',
            VideoQuality.medium: 'Média (até 720p)',
            VideoQuality.low: 'Baixa (até 480p)',
          }, (value) => setState(() => _quality = value)),
          Text(
            resolution != null
                ? 'Resolução disponível para este perfil: ${resolution}p'
                : formatsKnown
                ? 'Nenhuma resolução conhecida dentro deste limite.'
                : 'A resolução efetiva depende dos detalhes do vídeo.',
          ),
        ] else ...[
          _choose(
            'Taxa MP3',
            _custom ? 0 : _rate,
            const {
              320: '320 kbps',
              192: '192 kbps',
              128: '128 kbps',
              0: 'Personalizada',
            },
            (value) => setState(() {
              _custom = value == 0;
              if (!_custom) _rate = value;
              _error = null;
            }),
          ),
          if (_custom)
            TextFormField(
              initialValue: _rate > 0 ? _rate.toString() : '',
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Taxa em kbps (8 a 320)',
                helperText: 'Taxas aceitas: ${supportedMp3Bitrates.join(', ')}',
                helperMaxLines: 3,
                errorText: _error,
              ),
              onChanged: (value) => setState(() {
                _rate = int.tryParse(value) ?? 0;
                _error = null;
              }),
            ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Legendas'),
          value: _enabled,
          onChanged: (value) => setState(() => _enabled = value),
        ),
        if (_enabled) ...[
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Permitir automáticas quando faltar legenda oficial',
            ),
            value: _automatic,
            onChanged: (value) => setState(() {
              _automatic = value ?? false;
            }),
          ),
          _choose(
            'Idioma',
            _language ?? '',
            {
              '': 'Português preferencial',
              if (_language != null && !available.containsKey(_language))
                _language!: '$_language · indisponível',
              for (final language in languages) language: available[language]!,
            },
            (value) => setState(() => _language = value.isEmpty ? null : value),
          ),
          if (languages.isEmpty)
            const Text('Idiomas disponíveis ainda desconhecidos.'),
          _choose(
            'Formato da legenda',
            _subtitle,
            const {SubtitleFormat.srt: 'SRT', SubtitleFormat.vtt: 'VTT'},
            (value) => setState(() => _subtitle = value),
          ),
          _choose('Destino da legenda', _mode, {
            SubtitleMode.separate: 'Arquivo separado',
            if (_format == 'mp4') ...{
              SubtitleMode.embedded: 'Faixa no MP4',
              SubtitleMode.both: 'Arquivo separado e faixa no MP4',
            },
          }, (value) => setState(() => _mode = value)),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: _apply,
              child: const Text('Aplicar opções'),
            ),
            if (widget.onReset != null)
              TextButton(
                onPressed: widget.onReset,
                child: const Text('Usar opções globais'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _choose<T>(
    String label,
    T current,
    Map<T, String> choices,
    ValueChanged<T> change,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: DropdownButtonFormField<T>(
      initialValue: current,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final entry in choices.entries)
          DropdownMenuItem(
            value: entry.key,
            child: Text(entry.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (value) {
        if (value != null) change(value);
      },
    ),
  );
}
