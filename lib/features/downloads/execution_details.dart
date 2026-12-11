import 'package:flutter/material.dart';
import '../../domain/execution/execution.dart';

class ExecutionDetails extends StatelessWidget {
  const ExecutionDetails({
    super.key,
    required this.task,
    required this.progress,
    required this.authorized,
    this.cancel,
    this.retry,
  });
  final ExecutionTask? task;
  final ExecutionProgress? progress;
  final bool authorized;
  final VoidCallback? cancel;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) {
    final task = this.task;
    final stage = progress?.stage ?? task?.stage;
    final orphan = progress == null && !authorized && stage?.running == true;
    final conversion = progress?.conversion;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          [
            ?task?.profile,
            if (orphan)
              'Ativa em outra instância ou interrompida'
            else if (stage == ExecutionStage.waiting)
              authorized
                  ? 'Aguardando execução autorizada'
                  : 'Aguardando autorização'
            else
              ?(stage == ExecutionStage.merging &&
                      task?.profile.startsWith('Original') == true
                  ? 'Unificando sem conversão'
                  : stage?.label),
            if (task?.height case final height?) '${height}p efetivos',
            if (task?.bitrate case final bitrate?) '$bitrate kbps efetivos',
            if (task?.subtitlesPending == true) 'Legendas pendentes para a P05',
          ].join(' · '),
        ),
        if ((task?.publishedPath ?? task?.plannedPath) case final path?)
          SelectableText(path),
        if (task?.publishedPath != null) const Text('Arquivo publicado'),
        if (progress case final progress?) ...[
          LinearProgressIndicator(
            value: progress.stage == ExecutionStage.done
                ? 1
                : progress.fraction,
          ),
          Text(
            [
              if (progress.fraction != null)
                '${(progress.fraction! * 100).floor()}% da etapa',
              if (progress.bytes != null) _bytes(progress.bytes!),
              if (progress.total != null) 'de ${_bytes(progress.total!)}',
              if (progress.speed != null)
                '${_bytes(progress.speed!.round())}/s',
              if (progress.secondsRemaining != null)
                'ETA ${progress.secondsRemaining}s',
            ].join(' · '),
          ),
        ],
        if (conversion != null)
          Text(
            [
              _encoder(conversion.encoder),
              ?conversion.gpu,
              ?conversion.profile?.label,
              if (conversion.fps != null)
                '${conversion.fps!.toStringAsFixed(1)} FPS',
              if (conversion.speed != null)
                '${conversion.speed!.toStringAsFixed(2)}×',
              '${conversion.elapsedSeconds}s decorridos',
              if (conversion.etaSeconds != null)
                'ETA ${conversion.etaSeconds}s',
            ].join(' · '),
          )
        else if (task?.encoder case final encoder?)
          Text([_encoder(encoder), ?task?.device].join(' · ')),
        if (progress == null && task?.issue != null)
          Text([task!.issue!.label, ?task.detail].join(' · ')),
        if (progress == null && task != null)
          for (final warning in task.warnings) Text(warning),
        if (task?.requiresReconciliation == true)
          const Text(
            'Publicação incerta. Requer reconciliação antes de nova execução.',
          ),
        if (progress == null &&
            (orphan || task?.issue != null) &&
            task?.stagingPath != null)
          SelectableText('Pasta da tentativa: ${task!.stagingPath}'),
        Wrap(
          spacing: 8,
          children: [
            if (cancel != null)
              TextButton(
                onPressed: cancel,
                child: const Text('Cancelar execução atual'),
              ),
            if (retry != null)
              TextButton(
                onPressed: retry,
                child: Text(
                  task?.profile.startsWith('Original') == true
                      ? 'Tentar unificar novamente'
                      : 'Tentar converter novamente',
                ),
              ),
          ],
        ),
      ],
    );
  }
}

String _bytes(int value) => '${(value / 1048576).toStringAsFixed(1)} MiB';
String _encoder(String codec) => switch (codec) {
  'copy' => 'Remux de vídeo',
  'libx264' || 'libmp3lame' => 'Codificação por CPU · $codec',
  'h264_nvenc' || 'h264_qsv' || 'h264_amf' => 'Codificação por GPU · $codec',
  _ => codec,
};
