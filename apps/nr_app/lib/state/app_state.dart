import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:nr_core/nr_core.dart';

import '../data/backend.dart';
import '../data/db.dart';
import '../data/penyimpanan_aman.dart';
import '../domain/hash_pin.dart';
import 'data_lapangan.dart';

enum Fase { memuat, aktivasi, buatPin, masukPin, terkunci, utama }

/// Informasi perangkat yang dikirim saat aktivasi & sinkron.
class InfoPerangkat {
  const InfoPerangkat({required this.model, required this.versiApp});
  final String model;
  final String versiApp;
}

/// Seluruh aturan sesi aplikasi lapangan (dokumen v3.2, aturan akun & sesi):
/// * aktivasi sekali dengan kode/QR dari admin, terikat ke satu HP;
/// * PIN 6 angka membuka aplikasi tanpa internet;
/// * salah PIN 5x -> terkunci sampai admin menerbitkan kode baru; data TIDAK dihapus;
/// * pencatatan tidak pernah diblokir karena belum sinkron, hanya diberi peringatan;
/// * satu orang boleh punya beberapa peran HP (menu gabungan, keputusan Rilis 1).
class AppState extends ChangeNotifier {
  AppState({
    required this.db,
    required this.aman,
    required this.backend,
    required this.info,
    this.hashPin = const HashPin(),
    DateTime Function()? jam,
    DbLokal Function()? bukaDbLatihan,
  }) : _jam = jam ?? DateTime.now,
       _bukaDbLatihan = bukaDbLatihan ?? (() => DbLokal(NativeDatabase.memory()));

  final DbLokal db;
  final PenyimpananAman aman;
  final Backend backend;
  final InfoPerangkat info;
  final HashPin hashPin;
  final DateTime Function() _jam;
  final DbLokal Function() _bukaDbLatihan;

  Fase fase = Fase.memuat;
  SesiData? sesi;
  Parameter parameter = const Parameter();
  bool sibuk = false;
  bool sedangSinkron = false;
  String? galat;
  bool perluUpdate = false;
  bool jamMencurigakan = false;
  DateTime? _terakhirAktif;

  DataLapangan? _data;
  DataLapangan? _dataLatihan;
  DbLokal? _dbLatihan;

  /// Mode latihan: basis data terpisah, berlabel LATIHAN, tidak pernah tersinkron.
  bool get latihan => _dataLatihan != null;

  /// Data yang sedang dipakai layar (latihan atau sungguhan).
  DataLapangan get data => _dataLatihan ?? _data!;

  DateTime sekarang() => _jam();

  /// Semua peran HP orang ini (urutan enum).
  List<Peran> get peranSemua {
    final p = sesi?.peran;
    if (p == null || p.isEmpty) return const [];
    final set = {for (final k in p.split(',')) Peran.dariKode(k)};
    return Peran.values.where(set.contains).toList();
  }

  /// Peran utama (pertama) — untuk tampilan singkat.
  Peran? get peran => peranSemua.firstOrNull;

  Set<Izin> get izin => izinGabungan(peranSemua, Kanal.aplikasi);
  bool punya(Izin i) => izin.contains(i);

  int get sisaPercobaanPin => parameter.pinMaksGagal - (sesi?.gagalPin ?? 0);

  StatusSinkron get statusSinkronSaatIni => statusSinkron(terakhir: sesi?.terakhirSinkron, sekarang: _jam(), p: parameter);

  /// Hari sejak sinkron terakhir (null bila belum pernah).
  int? get hariTanpaSinkron {
    final t = sesi?.terakhirSinkron;
    return t == null ? null : _jam().difference(t).inDays;
  }

  void _ubah(void Function() f) {
    f();
    notifyListeners();
  }

  Future<void> _siapkanData() async {
    final s = sesi;
    if (s == null) return;
    if (_data?.penggunaId != s.penggunaId) {
      _data?.removeListener(notifyListeners);
      _data = DataLapangan(db: db, backend: backend, penggunaId: s.penggunaId, jam: _jam)..addListener(notifyListeners);
    }
    await _data!.muat();
  }

  Future<void> mulai() async {
    sesi = await db.bacaSesi();
    parameter = Parameter.dariMap(await db.bacaParameter());
    await _siapkanData();
    final s = sesi;
    _ubah(() {
      if (s == null) {
        fase = Fase.aktivasi;
      } else if (s.gagalPin >= parameter.pinMaksGagal) {
        fase = Fase.terkunci;
      } else if (s.pinHash == null) {
        fase = Fase.buatPin;
      } else {
        fase = Fase.masukPin;
      }
    });
  }

  /// Aktivasi pertama, ganti HP, atau membuka kunci dengan kode/QR baru dari admin.
  /// [noHp] wajib untuk kode jarak jauh (dikirim admin lewat WhatsApp).
  Future<void> aktivasi(String kode, {String? noHp}) async {
    _ubah(() {
      sibuk = true;
      galat = null;
    });
    try {
      final idInstalasi = await aman.ambilAtauBuat(PenyimpananAman.idInstalasi, byte: 16);
      final h = await backend.aktivasi(
        kode: kode.trim(),
        idPerangkat: idInstalasi,
        noHp: (noHp == null || noHp.trim().isEmpty) ? null : noHp.trim(),
        model: info.model,
        versiApp: info.versiApp,
      );
      final lama = await db.bacaSesi();
      if (lama != null && lama.penggunaId != h.penggunaId && await db.jumlahBelumTerkirim() > 0) {
        // Jangan mencampur data dua orang di satu HP sebelum data lama terkirim.
        throw const GalatBackend('data_lama_belum_terkirim');
      }
      if (lama != null && lama.penggunaId != h.penggunaId) {
        await db.hapusSemua();
      }
      await aman.tulis(PenyimpananAman.rahasiaPerangkat, h.rahasia);
      await backend.masuk(email: h.email, rahasia: h.rahasia, perangkatId: h.perangkatId);
      final p = await backend.saya();
      final peranHp = [
        for (final k in p.peran)
          if (Peran.dariKode(k).kanal == Kanal.aplikasi) k,
      ];
      await db.simpanParameter(p.parameter);
      await db.simpanSesi(
        SesiCompanion.insert(
          penggunaId: h.penggunaId,
          nama: p.nama,
          peran: peranHp.join(','),
          izin: Value([for (final i in izinGabungan(peranHp.map(Peran.dariKode), Kanal.aplikasi)) i.kode].join(',')),
          wilayah: Value(p.wilayah),
          email: h.email,
          perangkatId: h.perangkatId,
          // Pengguna yang sama (lupa PIN / terkunci) wajib membuat PIN baru.
          pinHash: const Value(null),
          pinGaram: const Value(null),
          pinIterasi: const Value(null),
          gagalPin: const Value(0),
          nonaktif: const Value(false),
          terakhirSinkron: Value(_jam()),
          diaktifkanPada: _jam(),
        ),
      );
      sesi = await db.bacaSesi();
      parameter = Parameter.dariMap(p.parameter);
      await _siapkanData();
      try {
        await _data!.sinkron(); // tarik harga & petani selagi ada sinyal
      } on GalatBackend {
        // tidak menghalangi aktivasi
      }
      _ubah(() => fase = Fase.buatPin);
    } on GalatBackend catch (e) {
      _ubah(
        () => galat = e.kode == 'data_lama_belum_terkirim'
            ? 'Masih ada data pengguna sebelumnya yang belum terkirim. Sinkronkan dulu dengan akun lama.'
            : pesanGalat(e.kode),
      );
    } finally {
      _ubah(() => sibuk = false);
    }
  }

  /// Mengembalikan masalah PIN bila ditolak, atau null bila tersimpan.
  Future<MasalahPin?> simpanPin(String pin) async {
    final masalah = periksaPinBaru(pin);
    if (masalah != null) return masalah;
    await _tulisPin(pin);
    _masuk();
    return null;
  }

  Future<void> _tulisPin(String pin) async {
    final garam = byteAcak(16);
    final hash = await hashPin.hitung(pin, garam);
    await db.ubahSesi(SesiCompanion(pinHash: Value(hash), pinGaram: Value(garam), pinIterasi: Value(hashPin.iterasi), gagalPin: const Value(0)));
    sesi = await db.bacaSesi();
  }

  /// Ganti PIN dari halaman Akun: wajib PIN lama. Mengembalikan pesan galat atau null.
  Future<String?> gantiPin(String lama, String baru) async {
    final s = sesi!;
    if (!await hashPin.cocok(lama, s.pinGaram!, s.pinHash!, s.pinIterasi!)) return 'PIN lama salah.';
    final m = periksaPinBaru(baru);
    if (m == MasalahPin.bukanEnamAngka) return 'PIN harus 6 angka.';
    if (m == MasalahPin.terlaluMudah) return 'PIN terlalu mudah ditebak. Hindari angka sama atau berurutan.';
    if (lama == baru) return 'PIN baru harus berbeda dari PIN lama.';
    await _tulisPin(baru);
    notifyListeners();
    return null;
  }

  /// Membuka aplikasi dengan PIN (offline). Mengembalikan true bila benar.
  Future<bool> bukaPin(String pin) async {
    final s = sesi!;
    final penjaga = PenjagaPin(maksGagal: parameter.pinMaksGagal, gagal: s.gagalPin);
    if (penjaga.terkunci) {
      _ubah(() => fase = Fase.terkunci);
      return false;
    }
    final benar = await hashPin.cocok(pin, s.pinGaram!, s.pinHash!, s.pinIterasi!);
    penjaga.catat(benar: benar);
    await db.ubahSesi(SesiCompanion(gagalPin: Value(penjaga.gagal)));
    sesi = await db.bacaSesi();
    if (benar) {
      _masuk();
    } else if (penjaga.terkunci) {
      _ubah(() => fase = Fase.terkunci);
    } else {
      notifyListeners();
    }
    return benar;
  }

  void _masuk() {
    _terakhirAktif = _jam();
    _ubah(() => fase = Fase.utama);
    sinkron(); // tidak ditunggu: aplikasi tetap bisa dipakai tanpa sinyal
  }

  /// Dipanggil saat aplikasi kembali dari latar. Terkunci lagi setelah 5 menit.
  void kembaliAktif() {
    if (fase == Fase.utama && _terakhirAktif != null && _jam().difference(_terakhirAktif!) >= const Duration(minutes: 5)) {
      _ubah(() => fase = Fase.masukPin);
    }
    _terakhirAktif = _jam();
  }

  void keLatar() => _terakhirAktif = _jam();

  void kunciSekarang() => _ubah(() => fase = Fase.masukPin);

  /// Sinkron: login dengan rahasia perangkat, lapor versi/jam/jumlah tertunda,
  /// kirim antrean, tarik data terbaru. Mengembalikan pesan galat atau null.
  Future<String?> sinkron() async {
    // Satu sinkron pada satu waktu; panggilan berikutnya menunggu lalu sinkron lagi
    // (data baru mungkin tercatat selama sinkron sebelumnya berjalan).
    while (_berjalan != null) {
      await _berjalan;
    }
    final f = _sinkronSekali();
    _berjalan = f;
    try {
      return await f;
    } finally {
      if (identical(_berjalan, f)) _berjalan = null;
    }
  }

  Future<String?>? _berjalan;

  Future<String?> _sinkronSekali() async {
    final s = sesi;
    if (s == null || latihan) return null;
    final rahasia = await aman.baca(PenyimpananAman.rahasiaPerangkat);
    if (rahasia == null) return null;
    _ubah(() => sedangSinkron = true);
    try {
      await backend.masuk(email: s.email, rahasia: rahasia, perangkatId: s.perangkatId);
      final h = await backend.laporSinkron(versiApp: info.versiApp, jamPerangkat: _jam(), tertunda: await db.jumlahBelumTerkirim());
      await db.simpanParameter(h.parameter);
      parameter = Parameter.dariMap(h.parameter);
      perluUpdate = h.perluUpdate;
      jamMencurigakan = h.jamMencurigakan;
      await _data!.sinkron();
      await db.ubahSesi(SesiCompanion(terakhirSinkron: Value(_jam()), nonaktif: const Value(false)));
      sesi = await db.bacaSesi();
      return null;
    } on GalatBackend catch (e) {
      if (!e.aksesDitutup) return pesanGalat(e.kode);
      // Bedakan HP dicabut (hapus data) dari akun nonaktif (simpan & kirim data tertunda).
      final String status;
      try {
        status = await backend.statusPerangkat(s.perangkatId);
      } on GalatBackend catch (e2) {
        return pesanGalat(e2.kode);
      }
      if (status == 'dicabut') {
        await hapusDataLokal();
        galat = pesanGalat('perangkat_dicabut');
        return galat;
      }
      await db.ubahSesi(const SesiCompanion(nonaktif: Value(true)));
      sesi = await db.bacaSesi();
      try {
        // Data yang dicatat sebelum dinonaktifkan tetap diterima server.
        await _data!.sinkron(hanyaKirim: true);
      } on GalatBackend {
        // dicoba lagi pada sinkron berikutnya
      }
      return pesanGalat(e.kode);
    } finally {
      _ubah(() => sedangSinkron = false);
    }
  }

  /// "Keluar dari HP ini": hanya bila semua data sudah terkirim. Server mencabut
  /// perangkat ini, lalu semua data lokal dihapus. Mengembalikan pesan galat atau null.
  Future<String?> keluarDariHp() async {
    final s = sesi!;
    if (latihan) await keluarLatihan();
    final n = await db.jumlahBelumTerkirim();
    if (n > 0) return pesanGalat('masih_ada_data_tertunda');
    final rahasia = await aman.baca(PenyimpananAman.rahasiaPerangkat);
    try {
      if (rahasia != null) {
        await backend.masuk(email: s.email, rahasia: rahasia, perangkatId: s.perangkatId);
        await backend.keluarPerangkat(n);
      }
    } on GalatBackend catch (e) {
      if (!e.aksesDitutup) return pesanGalat(e.kode);
      // Akses sudah ditutup admin: cukup hapus data lokal.
    }
    await hapusDataLokal();
    return null;
  }

  /// Menghapus semua data lokal & rahasia perangkat, kembali ke layar aktivasi.
  Future<void> hapusDataLokal() async {
    await keluarLatihan();
    await db.hapusSemua();
    await aman.hapus(PenyimpananAman.rahasiaPerangkat);
    _data?.removeListener(notifyListeners);
    _data = null;
    sesi = null;
    parameter = const Parameter();
    perluUpdate = false;
    jamMencurigakan = false;
    _ubah(() => fase = Fase.aktivasi);
  }

  // ---------------------------------------------------------------------------
  // Mode latihan (dokumen Bagian 5: DB terpisah, label LATIHAN, tidak tersinkron)
  // ---------------------------------------------------------------------------

  Future<void> masukLatihan() async {
    if (latihan) return;
    final dbl = _bukaDbLatihan();
    final s = sesi!;
    await dbl.simpanCermin('tarik', jsonEncode(dataLatihan(_jam())), _jam());
    _dbLatihan = dbl;
    _dataLatihan = DataLapangan(db: dbl, backend: null, penggunaId: s.penggunaId, latihan: true, jam: _jam)..addListener(notifyListeners);
    await _dataLatihan!.muat();
    notifyListeners();
  }

  Future<void> keluarLatihan() async {
    final d = _dataLatihan;
    if (d == null) return;
    d.removeListener(notifyListeners);
    _dataLatihan = null;
    await _dbLatihan?.close();
    _dbLatihan = null;
    notifyListeners();
  }
}

/// Data contoh mode latihan: harga contoh mockup (usulan) & petani fiktif.
Map<String, dynamic> dataLatihan(DateTime sekarang) {
  String tgl(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  final dari = tgl(sekarang.subtract(const Duration(days: 30)));
  final sampai = tgl(sekarang.add(const Duration(days: 60)));
  Map<String, dynamic> petani(String id, String nama, String desa, String kom, double ha) => {
    'id': id,
    'kode': 'LATIHAN-${id.substring(id.length - 3)}',
    'nama': nama,
    'desa': desa,
    'no_hp': null,
    'status': 'aktif',
    'lahan': [
      {'id': '$id-l', 'komoditas': kom, 'luas_ha': ha},
    ],
  };
  return {
    'waktu_server': sekarang.toUtc().toIso8601String(),
    'harga': [
      {
        'id': -1,
        'komoditas': 'cengkeh',
        'versi': 1,
        'wilayah_id': null,
        'harga_a': 110000,
        'harga_b': 100000,
        'harga_c': 85000,
        'berlaku_dari': dari,
        'berlaku_sampai': sampai,
      },
      {
        'id': -2,
        'komoditas': 'pala',
        'versi': 1,
        'wilayah_id': null,
        'harga_a': 90000,
        'harga_b': 80000,
        'harga_c': 70000,
        'berlaku_dari': dari,
        'berlaku_sampai': sampai,
      },
    ],
    'petani': [
      petani('00000000-0000-4000-8000-000000000001', 'Petani Contoh Satu', 'Desa Latihan', 'cengkeh', 1.5),
      petani('00000000-0000-4000-8000-000000000002', 'Petani Contoh Dua', 'Desa Latihan', 'pala', 0.8),
      petani('00000000-0000-4000-8000-000000000003', 'Petani Contoh Tiga', 'Desa Percobaan', 'cengkeh', 2),
    ],
    'transaksi': [
      {
        'id': '00000000-0000-4000-8000-0000000000a1',
        'kode_struk': 'LATIHAN001',
        'pengumpul_id': '00000000-0000-4000-8000-0000000000f1',
        'pengumpul': 'Pengumpul Contoh',
        'petani': 'Petani Contoh Satu',
        'komoditas': 'cengkeh',
        'kelas': 'A',
        'berat_gram': 25000,
        'waktu_perangkat': sekarang.toUtc().toIso8601String(),
      },
      {
        'id': '00000000-0000-4000-8000-0000000000a2',
        'kode_struk': 'LATIHAN002',
        'pengumpul_id': '00000000-0000-4000-8000-0000000000f1',
        'pengumpul': 'Pengumpul Contoh',
        'petani': 'Petani Contoh Tiga',
        'komoditas': 'cengkeh',
        'kelas': 'A',
        'berat_gram': 18000,
        'waktu_perangkat': sekarang.toUtc().toIso8601String(),
      },
    ],
    'koreksi': [],
    'stok': [
      {'komoditas': 'cengkeh', 'kelas': 'A', 'berat_gram': 120000},
      {'komoditas': 'cengkeh', 'kelas': 'B', 'berat_gram': 45000},
    ],
    'penerimaan': [],
    'opname': [],
    'saldo_awal_ada': true,
  };
}
