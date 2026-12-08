import 'dart:io';

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/catalog/catalog_repository.dart';
import '../../domain/catalog/metadata.dart';
import '../../domain/catalog/planning.dart';
import 'artifact_observation.dart';
import 'local_media_validation.dart';
import 'windows_planning_paths.dart';

final class DownloadPlanner {
  const DownloadPlanner(this._repository, this._paths, this._validator);
  final CatalogRepository _repository;
  final PlanningPaths _paths;
  final MediaValidation _validator;

  Future<List<PlannedItem>> preview(
    PlanningRequest request, {
    bool all = false,
  }) async {
    final items = request.catalog.items
        .where((item) => all || request.selected.contains(item.position))
        .toList();
    if (items.isEmpty) return [];
    final records = await _repository.planningRecords(
      items.map((item) => item.video.id).nonNulls.toSet(),
    );
    final byVideo = <String, List<PlannedHistory>>{};
    for (final history in records.history) {
      (byVideo[history.videoId] ??= []).add(history);
    }
    final byIdentity = <(String, String), List<ActiveReservation>>{};
    final reserved = <String>{};
    for (final job in records.active) {
      (byIdentity[(job.videoId, job.outputIdentity)] ??= []).add(job);
      if (job.fileKey != null) reserved.add(job.fileKey!);
      if (job.physicalFileKey != null) reserved.add(job.physicalFileKey!);
    }
    final playlistId = request.catalog.playlistId;
    final String? folder;
    String folderKey;
    bool sameFolder;
    try {
      final candidate = request.folderName ?? request.catalog.title;
      if (playlistId != null && candidate == null) {
        throw const FormatException('Informe o nome da pasta da playlist.');
      }
      folder = playlistId == null
          ? null
          : safeWindowsName(candidate!, explicit: request.folderName != null);
      final (target, key) = await _paths.directory(request.destination, folder);
      folderKey = key;
      sameFolder = records.folders.any(
        (prior) =>
            prior.playlistId != playlistId &&
            {folderKey, target.identity}.contains(prior.folderKey),
      );
    } on FormatException catch (error) {
      return [
        for (final item in items)
          _result(request, item, PlanState.pathIssue, notice: error.message),
      ];
    } on FileSystemException {
      return [
        for (final item in items)
          _result(
            request,
            item,
            PlanState.pathIssue,
            notice: 'A pasta de destino está inacessível.',
          ),
      ];
    }

    final results = <PlannedItem>[];
    final selectedPaths = <String, List<int>>{};
    Future<PlannedItem> inspect(CatalogItem item) async {
      final decision =
          request.decisions[item.position]?.choice ?? ConflictChoice.none;
      if (!selectable(item)) {
        return _result(request, item, PlanState.unavailable);
      }
      if (decision == ConflictChoice.ignore ||
          request.folderDecision == ConflictChoice.ignore) {
        return _result(request, item, PlanState.ignored);
      }
      final originalTitle = item.video.title;
      try {
        if (originalTitle == null) {
          throw const FormatException('O título original está indisponível.');
        }
        final options = request.individual[item.position] ?? request.global;
        final rename = decision == ConflictChoice.rename;
        final stem = rename
            ? request.decisions[item.position]?.name
            : originalTitle;
        if (stem == null) {
          throw const FormatException('Informe o novo nome sem a extensão.');
        }
        final path = await _paths.file(
          request.destination,
          folder,
          stem,
          options.profile.format,
          explicit: rename,
        );
        final keys = {path.directoryKey, path.directory.identity};
        final notice = [
          if (folder != null &&
              folder != request.catalog.title &&
              request.folderName == null)
            'Nome da pasta ajustado para o Windows.',
          if (path.adjusted) 'Título ajustado para o Windows.',
        ].join(' ');
        ArtifactStamp? replacementStamp;
        ArtifactStamp? reuseStamp;
        PlannedItem row(
          PlanState state, {
          WindowsPath? reuse,
          String? warning,
        }) => _result(
          request,
          item,
          state,
          path: path,
          reuse: reuse,
          replacementStamp: replacementStamp,
          reuseStamp: reuseStamp,
          notice: warning ?? (notice.isEmpty ? null : notice),
        );
        if (playlistId != null &&
            sameFolder &&
            request.folderDecision != ConflictChoice.replace) {
          return row(
            PlanState.conflict,
            warning:
                'Esta pasta já está associada a outra playlist. Resolva o conflito da pasta.',
          );
        }
        final contenders =
            byIdentity[(item.video.id!, options.identity)] ?? const [];
        if (contenders.any(
          (job) =>
              keys.contains(job.destinationKey) ||
              keys.contains(job.destination.identity),
        )) {
          return row(PlanState.queued);
        }
        if (reserved.contains(path.fileKey) ||
            reserved.contains(path.physicalFileKey)) {
          return row(
            PlanState.conflict,
            warning: 'Outra tarefa já reservou este arquivo.',
          );
        }

        var previous = PlanState.fresh;
        WindowsPath? reuse;
        for (final history in byVideo[item.video.id!] ?? <PlannedHistory>[]) {
          if (history.outputIdentity != options.identity) continue;
          final same =
              keys.contains(history.destinationKey) ||
              keys.contains(history.destination.identity);
          final artifact = history.artifact;
          final validity = artifact == null
              ? ArtifactValidity.missing
              : history.ambiguous
              ? ArtifactValidity.unknown
              : await _validator.verify(history);
          if (same) {
            if (validity == ArtifactValidity.valid) return row(PlanState.valid);
            if (previous == PlanState.fresh) {
              previous = switch (validity) {
                ArtifactValidity.missing => PlanState.missing,
                ArtifactValidity.invalid => PlanState.invalid,
                _ => PlanState.unknown,
              };
            }
          } else if (validity == ArtifactValidity.valid && reuse == null) {
            if (request.reuse.contains(item.position)) {
              final observation = await observeArtifact(artifact!);
              if (observation == null ||
                  (history.sha256 != null &&
                      observation.sha256 != history.sha256) ||
                  (history.physicalKey != null &&
                      observation.physicalKey != history.physicalKey)) {
                continue;
              }
              reuseStamp = observation;
            }
            reuse = artifact;
          }
        }
        if (request.reuse.contains(item.position) && reuse == null) {
          return row(
            PlanState.unknown,
            warning:
                'A origem autorizada para reaproveitamento não pôde ser validada.',
          );
        }
        if (path.fileExists && decision != ConflictChoice.replace) {
          return row(
            PlanState.conflict,
            warning:
                'Já existe um arquivo com este nome. Decida como tratar o conflito.',
          );
        }
        if (path.fileExists) {
          replacementStamp = await observeArtifact(path.file);
          if (replacementStamp == null ||
              replacementStamp.physicalKey != path.physicalFileKey) {
            return row(
              PlanState.conflict,
              warning:
                  'O arquivo mudou durante a leitura. Confira o destino e revise o plano novamente.',
            );
          }
        }
        if (previous == PlanState.unknown &&
            decision != ConflictChoice.replace &&
            !rename) {
          return row(
            previous,
            warning: 'O arquivo anterior não pôde ser validado.',
          );
        }
        if (!all && request.selected.contains(item.position)) {
          for (final key in {path.fileKey, ?path.physicalFileKey}) {
            (selectedPaths[key] ??= []).add(item.position);
          }
        }
        if (reuse != null) return row(PlanState.reusable, reuse: reuse);
        return row(previous == PlanState.unknown ? PlanState.fresh : previous);
      } on FormatException catch (error) {
        return _result(
          request,
          item,
          PlanState.pathIssue,
          notice: error.message,
        );
      } on FileSystemException {
        return _result(
          request,
          item,
          PlanState.pathIssue,
          notice: 'Não foi possível inspecionar o destino planejado.',
        );
      }
    }

    // Limita operações simultâneas de disco e sondas, inclusive ao verificar listas grandes.
    const parallel = 8;
    for (var start = 0; start < items.length; start += parallel) {
      results.addAll(
        await Future.wait(items.skip(start).take(parallel).map(inspect)),
      );
    }
    final collisions = selectedPaths.values
        .where((matches) => matches.length > 1)
        .expand((matches) => matches)
        .toSet();
    return [
      for (final plan in results)
        if (collisions.contains(plan.item.position))
          _result(
            request,
            plan.item,
            PlanState.conflict,
            notice:
                'Dois itens selecionados usam o mesmo arquivo. Renomeie ou ignore um deles.',
          )
        else
          plan,
    ];
  }

  Future<QueueResult> confirm(
    PlanningRequest request,
    List<PlannedItem> reviewed,
  ) async {
    const registrable = {
      PlanState.fresh,
      PlanState.invalid,
      PlanState.missing,
      PlanState.reusable,
    };
    final old = {
      for (final plan in reviewed)
        if (registrable.contains(plan.state))
          plan.item.position: (
            plan.file?.identity,
            plan.fileKey,
            plan.physicalFileKey,
            plan.replacementStamp,
            plan.useReuse ? plan.reusable?.identity : null,
            plan.reuseStamp,
          ),
    };
    final current = await preview(request);
    final verified = [
      for (final plan in current)
        if (!registrable.contains(plan.state) ||
            (old.containsKey(plan.item.position) &&
                old[plan.item.position] ==
                    (
                      plan.file?.identity,
                      plan.fileKey,
                      plan.physicalFileKey,
                      plan.replacementStamp,
                      plan.useReuse ? plan.reusable?.identity : null,
                      plan.reuseStamp,
                    )))
          plan
        else
          _result(
            request,
            plan.item,
            PlanState.pathIssue,
            notice: 'O destino ou a origem mudou depois da prévia.',
          ),
    ];
    return _repository.register(request, verified);
  }

  PlannedItem _result(
    PlanningRequest request,
    CatalogItem item,
    PlanState state, {
    PlannedPath? path,
    WindowsPath? reuse,
    ArtifactStamp? replacementStamp,
    ArtifactStamp? reuseStamp,
    String? notice,
  }) => (
    item: item,
    options: request.individual[item.position] ?? request.global,
    state: state,
    destination: path?.directory,
    file: path?.file,
    destinationKey: path?.directoryKey,
    fileKey: path?.fileKey,
    physicalFileKey: path?.physicalFileKey,
    replacementStamp: replacementStamp,
    reuseStamp: reuseStamp,
    folderKey: path?.directoryKey,
    decision:
        request.decisions[item.position] ??
        (choice: ConflictChoice.none, name: null),
    reusable: reuse,
    useReuse: reuse != null && request.reuse.contains(item.position),
    notice: notice,
  );
}
