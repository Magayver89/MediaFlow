import 'dart:typed_data';

enum AccessMode {
  anonymous('Sem autenticação'),
  firefox('Navegador autorizado'),
  cookieFile('Arquivo local autorizado');

  const AccessMode(this.label);
  final String label;
}

enum AccessProblem {
  unavailableProfile('O perfil autorizado do Firefox está indisponível.'),
  unavailableFile('O arquivo autorizado está indisponível.'),
  invalidFile(
    'O arquivo fornecido não corresponde ao formato Netscape suportado.',
  ),
  permission('Sem permissão para usar a fonte autorizada.'),
  changed(
    'A fonte autorizada mudou. Teste o acesso e autorize a mudança para o lote.',
  ),
  protectedReference(
    'A referência protegida está indisponível para este usuário Windows.',
  );

  const AccessProblem(this.label);
  final String label;
}

final class AccessFailure implements Exception {
  const AccessFailure(this.problem);
  final AccessProblem problem;
}

typedef StoredAccess = ({
  AccessMode mode,
  int revision,
  Uint8List? sealedReference,
});

abstract interface class AccessRepository {
  Future<StoredAccess> load({int? batch});
  Future<void> save(AccessMode mode, Uint8List? sealedReference);
  Future<void> reauthorizeBatch(int batch, int testedRevision);
}

abstract interface class ReferenceVault {
  Uint8List protect(String value);
  String reveal(Uint8List value);
}

typedef AccessStaging = ({
  String folder,
  String folderIdentity,
  String fileIdentity,
});

abstract interface class AccessStagingRepository {
  Future<void> registerStaging(AccessStaging staging);
  Future<List<AccessStaging>> privateStaging();
  Future<void> forgetStaging(AccessStaging staging);
}
