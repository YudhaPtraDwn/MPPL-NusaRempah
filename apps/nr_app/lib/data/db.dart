import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' as s3;

part 'db.g.dart';

/// Sesi perangkat ini (selalu satu baris, id = 1).
class Sesi extends Table {
  IntColumn get id => integer().withDefault(const Constant(1))();
  TextColumn get penggunaId => text()();
  TextColumn get nama => text()();

  /// Semua peran HP orang ini, dipisah koma (multi-peran: menu gabungan).
  TextColumn get peran => text()();

  /// Gabungan izin semua peran di kanal aplikasi, dipisah koma.
  TextColumn get izin => text().withDefault(const Constant(''))();
  TextColumn get wilayah => text().nullable()();
  TextColumn get email => text()();
  TextColumn get perangkatId => text()();
  BlobColumn get pinHash => blob().nullable()();
  BlobColumn get pinGaram => blob().nullable()();
  IntColumn get pinIterasi => integer().nullable()();
  IntColumn get gagalPin => integer().withDefault(const Constant(0))();

  /// Akun dinonaktifkan admin: pencatatan baru berhenti, data tertunda tetap dikirim.
  BoolColumn get nonaktif => boolean().withDefault(const Constant(false))();
  DateTimeColumn get terakhirSinkron => dateTime().nullable()();
  DateTimeColumn get diaktifkanPada => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Salinan parameter server terakhir (dipakai saat offline).
class ParameterLokal extends Table {
  TextColumn get kunci => text()();
  TextColumn get nilai => text()();

  @override
  Set<Column> get primaryKey => {kunci};
}

/// Antrean kirim (outbox). `idKlien` membuat kiriman ulang aman (idempoten)
/// bila sinyal putus di tengah jalan. Status: tertunda -> terkirim | ditolak.
class Antrean extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get idKlien => text().unique()();
  TextColumn get jenis => text()();
  TextColumn get isi => text()();
  DateTimeColumn get dibuat => dateTime()();
  DateTimeColumn get terkirim => dateTime().nullable()();
  TextColumn get status => text().withDefault(const Constant('tertunda'))();
  TextColumn get galat => text().nullable()();
}

/// Salinan data server terakhir (hasil api_v1.tarik_data) untuk dipakai offline.
class Cermin extends Table {
  TextColumn get kunci => text()();
  TextColumn get isi => text()();
  DateTimeColumn get diperbarui => dateTime()();

  @override
  Set<Column> get primaryKey => {kunci};
}

@DriftDatabase(tables: [Sesi, ParameterLokal, Antrean, Cermin])
class DbLokal extends _$DbLokal {
  DbLokal(super.e);

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, dari, ke) async {
      if (dari < 2) {
        await m.addColumn(sesi, sesi.izin);
        await m.addColumn(antrean, antrean.status);
        await m.addColumn(antrean, antrean.galat);
        await m.createTable(cermin);
      }
    },
  );

  Future<SesiData?> bacaSesi() => (select(sesi)..where((s) => s.id.equals(1))).getSingleOrNull();

  Future<void> simpanSesi(SesiCompanion c) => into(sesi).insertOnConflictUpdate(c.copyWith(id: const Value(1)));

  Future<void> ubahSesi(SesiCompanion c) => (update(sesi)..where((s) => s.id.equals(1))).write(c);

  Future<Map<String, String>> bacaParameter() async => {for (final p in await select(parameterLokal).get()) p.kunci: p.nilai};

  Future<void> simpanParameter(Map<String, String> m) => batch((b) {
    b.insertAllOnConflictUpdate(parameterLokal, [for (final e in m.entries) ParameterLokalCompanion.insert(kunci: e.key, nilai: e.value)]);
  });

  /// Perangkat dicabut (hilang/diganti): hapus semua data lokal (dokumen v3.1 Bagian 7).
  /// VACUUM membuang halaman lama supaya sisa data tidak tertinggal di berkas.
  Future<void> hapusSemua() async {
    await transaction(() async {
      await delete(antrean).go();
      await delete(cermin).go();
      await delete(parameterLokal).go();
      await delete(sesi).go();
    });
    await customStatement('VACUUM');
  }

  Future<int> jumlahBelumTerkirim() async {
    final n = antrean.id.count();
    return (await (selectOnly(antrean)
              ..addColumns([n])
              ..where(antrean.status.equals('tertunda')))
            .getSingle())
        .read(n)!;
  }

  Future<void> tambahAntrean(String idKlien, String jenis, String isi, DateTime waktu) =>
      into(antrean).insert(AntreanCompanion.insert(idKlien: idKlien, jenis: jenis, isi: isi, dibuat: waktu));

  /// Semua item yang belum diterima server atau ditolak (untuk ditampilkan).
  Future<List<AntreanData>> bacaAntrean() => (select(antrean)..orderBy([(a) => OrderingTerm.asc(a.id)])).get();

  Future<List<AntreanData>> antreanTertunda({int batas = 100}) =>
      (select(antrean)
            ..where((a) => a.status.equals('tertunda'))
            ..orderBy([(a) => OrderingTerm.asc(a.id)])
            ..limit(batas))
          .get();

  Future<void> tandaiAntrean(String idKlien, String status, {String? galat, DateTime? waktu}) =>
      (update(antrean)..where((a) => a.idKlien.equals(idKlien))).write(AntreanCompanion(status: Value(status), galat: Value(galat), terkirim: Value(waktu)));

  /// Item terkirim sudah ada di cermin server: tidak perlu disimpan lagi.
  Future<void> buangTerkirim() => (delete(antrean)..where((a) => a.status.equals('terkirim'))).go();

  Future<void> hapusAntrean(String idKlien) => (delete(antrean)..where((a) => a.idKlien.equals(idKlien))).go();

  Future<String?> bacaCermin(String kunci) async => (await (select(cermin)..where((c) => c.kunci.equals(kunci))).getSingleOrNull())?.isi;

  Future<void> simpanCermin(String kunci, String isi, DateTime waktu) =>
      into(cermin).insertOnConflictUpdate(CerminCompanion.insert(kunci: kunci, isi: isi, diperbarui: waktu));
}

/// Membuka basis data terenkripsi (SQLite3MultipleCiphers, ChaCha20-Poly1305).
/// Gagal keras bila pustaka tanpa enkripsi yang termuat, atau kunci salah.
QueryExecutor bukaTerenkripsi(File berkas, String kunciHeks) {
  return NativeDatabase.createInBackground(berkas, setup: (db) => pasangKunci(db, kunciHeks));
}

void pasangKunci(s3.Database db, String kunciHeks) {
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(kunciHeks)) {
    throw ArgumentError('kunci DB harus 32 byte heks');
  }
  // Kunci harus perintah pertama sebelum halaman apa pun dibaca.
  db.execute("pragma hexkey = '$kunciHeks'");
  // SQLite biasa diam-diam mengabaikan pragma hexkey; fungsi ini hanya ada di
  // SQLite3MultipleCiphers, jadi pemuatan pustaka yang salah langsung ketahuan.
  try {
    db.select('select sqlite3mc_version() as v');
  } on s3.SqliteException catch (e) {
    if (e.message.contains('no such function')) throw StateError('SQLite tanpa enkripsi termuat');
    rethrow;
  }
  // Membaca skema memastikan kunci benar (kunci salah -> "file is not a database").
  db.select('select count(*) from sqlite_master');
}
