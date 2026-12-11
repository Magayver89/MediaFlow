import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database_startup.dart';
import '../../data/sqlite/sqlite_download_library.dart';
import '../../domain/persistence/download_library.dart';
import '../../services/execution/windows_publication.dart';
import '../../data/sqlite/sqlite_media_maintenance.dart';
import '../catalog/catalog_providers.dart';
import 'execution_controller.dart';

final downloadLibraryProvider = Provider<DownloadLibrary>(
  (ref) =>
      SqliteDownloadLibrary(ref.watch(infrastructureSettingsProvider).location),
);
final libraryEntriesProvider = FutureProvider.autoDispose((ref) {
  ref.watch(executionTasksProvider);
  ref.watch(librarySynchronizationProvider);
  return ref.watch(downloadLibraryProvider).entries();
}, retry: (_, _) => null);
final librarySynchronizationProvider =
    FutureProvider.autoDispose<LibrarySyncResult>((ref) async {
      final result = await ref.watch(mediaMaintenanceProvider).synchronize();
      if (ref.mounted && result.removed > 0) {
        ref.invalidate(workspaceProvider);
        ref.invalidate(executionTasksProvider);
      }
      return result;
    }, retry: (_, _) => null);
final _inactiveLibraryProvider = FutureProvider.autoDispose((ref) {
  ref.watch(librarySynchronizationProvider);
  return ref.watch(downloadLibraryProvider).entries(inactive: true);
}, retry: (_, _) => null);
final libraryFileStateProvider = FutureProvider.autoDispose
    .family<LibraryFileState, LibraryFile>(
      (ref, file) => inspectLibraryFile(file),
      retry: (_, _) => null,
    );

class DownloadsPage extends ConsumerStatefulWidget {
  const DownloadsPage({super.key});

  @override
  ConsumerState<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends ConsumerState<DownloadsPage> {
  String _search = '';
  String _format = '';
  String _mode = '';
  bool _inactive = false;

  @override
  Widget build(BuildContext context) {
    final entries = ref.watch(
      _inactive ? _inactiveLibraryProvider : libraryEntriesProvider,
    );
    final sync = ref.watch(librarySynchronizationProvider);
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Biblioteca de downloads',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              TextField(
                decoration: const InputDecoration(
                  labelText: 'Pesquisar na biblioteca',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (value) =>
                    setState(() => _search = value.trim().toLowerCase()),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final option in ['', 'mp4', 'mp3', 'webm', 'mkv'])
                    ChoiceChip(
                      label: Text(
                        option.isEmpty
                            ? 'Todos os formatos'
                            : option.toUpperCase(),
                      ),
                      selected: _format == option,
                      onSelected: (_) => setState(() => _format = option),
                    ),
                  DropdownButton<String>(
                    value: _mode,
                    onChanged: (value) => setState(() => _mode = value ?? ''),
                    items: const [
                      DropdownMenuItem(
                        value: '',
                        child: Text('Todos os modos'),
                      ),
                      DropdownMenuItem(
                        value: 'original',
                        child: Text('Original'),
                      ),
                      DropdownMenuItem(value: 'mp4', child: Text('Saída MP4')),
                      DropdownMenuItem(value: 'mp3', child: Text('Saída MP3')),
                    ],
                  ),
                  IconButton(
                    tooltip: 'Atualizar biblioteca',
                    icon: const Icon(Icons.refresh),
                    onPressed: () {
                      ref.invalidate(librarySynchronizationProvider);
                      ref.invalidate(libraryEntriesProvider);
                      ref.invalidate(libraryFileStateProvider);
                    },
                  ),
                  FilterChip(
                    label: const Text('Histórico de ausentes'),
                    selected: _inactive,
                    onSelected: (value) => setState(() => _inactive = value),
                  ),
                ],
              ),
              if (sync.value case final result?)
                Text(
                  result.busy
                      ? 'Sincronização aguarda o término da execução.'
                      : '${result.verified} verificados · ${result.available} presentes · ${result.removed} ausentes removidos',
                ),
              if (sync.hasError)
                const Text('Não foi possível sincronizar a biblioteca.'),
              const SizedBox(height: 8),
            ],
          ),
        ),
        entries.when(
          skipLoadingOnRefresh: true,
          loading: () => const SliverToBoxAdapter(
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (_, _) => const SliverToBoxAdapter(
            child: Text('Não foi possível abrir a biblioteca local.'),
          ),
          data: (entries) {
            final shown = entries
                .where(
                  (entry) =>
                      (_format.isEmpty || entry.file.format == _format) &&
                      (_mode.isEmpty || entry.mode == _mode) &&
                      (_search.isEmpty ||
                          [
                            entry.title,
                            entry.channel,
                            entry.playlist,
                            entry.videoId,
                          ].nonNulls.any(
                            (value) => value.toLowerCase().contains(_search),
                          )),
                )
                .toList();
            if (shown.isEmpty) {
              return SliverToBoxAdapter(
                child: Text(
                  entries.isEmpty
                      ? 'Nenhum arquivo publicado.'
                      : 'Nenhum arquivo corresponde aos filtros.',
                ),
              );
            }
            return SliverList.builder(
              itemCount: shown.length,
              itemBuilder: (_, index) => _LibraryTile(
                key: ValueKey(shown[index].id),
                entry: shown[index],
                inactive: _inactive,
              ),
            );
          },
        ),
      ],
    );
  }
}

class _LibraryTile extends ConsumerWidget {
  const _LibraryTile({super.key, required this.entry, required this.inactive});
  final LibraryEntry entry;
  final bool inactive;

  Future<void> _open(
    BuildContext context,
    WidgetRef ref, {
    bool folder = false,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await inspectLibraryFile(
        entry.file,
        open: true,
        folder: folder,
      );
      if (!context.mounted) return;
      ref.invalidate(libraryFileStateProvider(entry.file));
      if (result != LibraryFileState.available) {
        messenger.showSnackBar(SnackBar(content: Text(result.label)));
      }
    } catch (_) {
      if (context.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('O Windows não pôde abrir o caminho.')),
        );
      }
    }
  }

  Future<void> _details(BuildContext context, WidgetRef ref) async {
    final library = ref.read(downloadLibraryProvider);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(entry.title),
        content: SizedBox(
          width: 540,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText('ID YouTube: ${entry.videoId}'),
                SelectableText(entry.file.path),
                const SizedBox(height: 12),
                const Text('Tentativas registradas'),
                FutureBuilder(
                  future: library.attempts(entry.jobId),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Text('Falha ao consultar tentativas.');
                    }
                    final attempts = snapshot.data;
                    if (attempts == null) {
                      return const CircularProgressIndicator();
                    }
                    if (attempts.isEmpty) {
                      return const Text('Nenhuma tentativa registrada.');
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final attempt in attempts)
                          Text(
                            [
                              'Tentativa ${attempt.number}',
                              _statusLabel(attempt.status),
                              _date(context, attempt.startedAt),
                              ?attempt.encoder,
                            ].join(' · '),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = inactive
        ? const AsyncData(LibraryFileState.missing)
        : ref.watch(libraryFileStateProvider(entry.file));
    final state = status.value;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(entry.title, style: Theme.of(context).textTheme.titleMedium),
            Text(
              [
                ?entry.channel,
                ?entry.playlist,
                entry.file.format.toUpperCase(),
                _processing(entry),
                ?entry.videoCodec,
                ?entry.audioCodec,
                'Solicitada: ${_requested(entry.requested)}',
                if (entry.height != null) '${entry.height}p efetivos',
                if (entry.bitrate != null) '${entry.bitrate} kbps efetivos',
                if (entry.durationMs != null) _duration(entry.durationMs!),
                '${(entry.file.bytes / 1048576).toStringAsFixed(2)} MiB',
                _date(context, entry.createdAt),
              ].join(' · '),
            ),
            Text(
              state?.label ??
                  (status.hasError
                      ? LibraryFileState.unknown.label
                      : 'Verificando arquivo…'),
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => _details(context, ref),
                  child: const Text('Detalhes'),
                ),
                TextButton(
                  onPressed: state == LibraryFileState.available
                      ? () => _open(context, ref)
                      : null,
                  child: const Text('Abrir arquivo'),
                ),
                TextButton(
                  onPressed: state == LibraryFileState.available
                      ? () => _open(context, ref, folder: true)
                      : null,
                  child: const Text('Abrir pasta'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _duration(int ms) {
  final seconds = ms ~/ 1000;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

String _requested(String value) => switch (value) {
  'original' => 'Melhor disponível',
  'high' => 'Alta',
  'medium' => 'Média',
  'low' => 'Baixa',
  _ => '$value kbps',
};

String _processing(LibraryEntry entry) => switch (entry.mode) {
  'original' =>
    entry.streamCopy ? 'Original, com unificação' : 'Original, sem conversão',
  'mp4' => switch (entry.encoder) {
    'copy' => 'MP4 por remux',
    'libx264' => 'MP4 por CPU',
    'h264_qsv' || 'h264_nvenc' || 'h264_amf' => 'MP4 por GPU',
    _ => 'Processamento MP4 desconhecido',
  },
  _ => 'MP3',
};

String _statusLabel(String value) => switch (value) {
  'downloading' => 'Em execução',
  'succeeded' => 'Concluída',
  'failed' => 'Falhou',
  'cancelled' => 'Cancelada',
  'unavailable' => 'Indisponível',
  'interrupted' => 'Interrompida',
  _ => 'Estado desconhecido',
};

String _date(BuildContext context, int timestamp) => MaterialLocalizations.of(
  context,
).formatCompactDate(DateTime.fromMillisecondsSinceEpoch(timestamp));
