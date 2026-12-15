import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nr_app/data/db.dart';
import 'package:nr_app/data/penyimpanan_aman.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('nr_db_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('basis data lokal terenkripsi: tidak terbaca tanpa kunci atau dengan kunci salah', () async {
    final berkas = File('${dir.path}/uji.db');
    final kunci = heksAcak(32);

    final db = DbLokal(bukaTerenkripsi(berkas, kunci));
    await db.simpanSesi(
      SesiCompanion.insert(
        penggunaId: 'p-1',
        nama: 'Pak Lukas Tuasikal',
        peran: 'pengumpul',
        email: 'x@pengguna.nusarempah.invalid',
        perangkatId: 'd-1',
        diaktifkanPada: DateTime(2027, 12, 13),
      ),
    );
    await db.close();

    final mentah = berkas.readAsBytesSync();
    expect(String.fromCharCodes(mentah.take(15)), isNot('SQLite format 3'), reason: 'header SQLite polos');
    expect(String.fromCharCodes(mentah).contains('Pak Lukas'), isFalse, reason: 'nama terbaca di berkas');

    // Tanpa kunci.
    final tanpa = sqlite3.open(berkas.path);
    expect(() => tanpa.select('select count(*) from sqlite_master'), throwsA(isA<SqliteException>()));
    tanpa.close();

    // Kunci salah.
    final salah = sqlite3.open(berkas.path);
    expect(() => pasangKunci(salah, heksAcak(32)), throwsA(isA<SqliteException>()));
    salah.close();

    // Kunci benar.
    final db2 = DbLokal(bukaTerenkripsi(berkas, kunci));
    expect((await db2.bacaSesi())?.nama, 'Pak Lukas Tuasikal');
    await db2.close();
  });

  test('kunci DB wajib 32 byte heks', () {
    final db = sqlite3.openInMemory();
    expect(() => pasangKunci(db, 'pendek'), throwsArgumentError);
    expect(() => pasangKunci(db, "${'a' * 62}'x"), throwsArgumentError, reason: 'cegah injeksi pragma');
    db.close();
  });

  test('antrean: idKlien unik (kiriman ulang tidak menggandakan data)', () async {
    final db = DbLokal(DatabaseConnection(NativeDatabase.memory()).executor);
    final waktu = DateTime(2027, 12, 13, 9);
    await db.into(db.antrean).insert(AntreanCompanion.insert(idKlien: 'trx-1', jenis: 'transaksi', isi: '{}', dibuat: waktu));
    expect(
      () => db.into(db.antrean).insert(AntreanCompanion.insert(idKlien: 'trx-1', jenis: 'transaksi', isi: '{}', dibuat: waktu)),
      throwsA(isA<SqliteException>()),
    );
    expect(await db.jumlahBelumTerkirim(), 1);
    await db.close();
  });
}
