import 'dart:io';

import 'package:nr_core/nr_core.dart';
import 'package:test/test.dart';

import '../tool/gen_sql.dart';

void main() {
  test('migrasi data acuan sinkron dengan matriks izin & parameter Dart', () {
    final diBerkas = File(berkasMigrasi).readAsStringSync().replaceAll('\r\n', '\n');
    expect(diBerkas, sqlDataAcuan(), reason: 'Jalankan: dart run tool/gen_sql.dart (lalu buat migrasi baru bila sudah terpasang di produksi)');
  });

  test('setiap kunci parameter punya metadata', () {
    expect(metaParameter.map((m) => m.kunci).toList(), Parameter.kunci);
  });
}
