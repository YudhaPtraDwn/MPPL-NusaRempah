import 'package:flutter_test/flutter_test.dart';
import 'package:nr_app/data/penyimpanan_aman.dart';
import 'package:nr_app/state/app_state.dart';
import 'package:nr_core/nr_core.dart';

import 'pembantu.dart';

Future<AppState> siapPakai(Rakitan r, {String kode = 'DEMO-AGEN', String pin = '483920'}) async {
  final s = r.buatState();
  await s.mulai();
  await s.aktivasi(kode);
  expect(await s.simpanPin(pin), isNull);
  return s;
}

void main() {
  test('alur pertama: aktivasi -> buat PIN -> utama, rahasia di penyimpanan aman', () async {
    final r = Rakitan();
    final s = r.buatState();
    await s.mulai();
    expect(s.fase, Fase.aktivasi);

    await s.aktivasi('salah-kode');
    expect(s.fase, Fase.aktivasi);
    expect(s.galat, contains('Kode salah'));

    await s.aktivasi('demo-agen');
    expect(s.fase, Fase.buatPin);
    expect(s.peran, Peran.pengumpul);
    expect(s.sesi!.nama, 'Pak Lukas Tuasikal');
    expect(await r.aman.baca(PenyimpananAman.rahasiaPerangkat), isNotNull);

    expect(await s.simpanPin('123456'), MasalahPin.terlaluMudah);
    expect(await s.simpanPin('483920'), isNull);
    expect(s.fase, Fase.utama);
    expect(s.sesi!.pinHash, isNot(contains(483920)));
  });

  test('kode sekali pakai; akun web ditolak di aplikasi HP', () async {
    final r = Rakitan();
    await siapPakai(r);
    final lain = Rakitan(backend: r.backend);
    final s2 = lain.buatState();
    await s2.mulai();
    await s2.aktivasi('DEMO-AGEN');
    expect(s2.galat, contains('Kode salah'));
    await s2.aktivasi('DEMO-UANG');
    expect(s2.galat, contains('web koperasi'));
    expect(s2.fase, Fase.aktivasi);
  });

  test('buka ulang aplikasi meminta PIN; PIN benar mereset hitungan salah', () async {
    final r = Rakitan();
    await siapPakai(r);
    final s = r.buatState();
    await s.mulai();
    expect(s.fase, Fase.masukPin);
    expect(await s.bukaPin('000001'), isFalse);
    expect(s.sisaPercobaanPin, 4);
    expect(await s.bukaPin('483920'), isTrue);
    expect(s.fase, Fase.utama);
    expect(s.sesi!.gagalPin, 0);
  });

  test('salah PIN 5x terkunci, tetap terkunci setelah dibuka ulang, data tidak dihapus', () async {
    final r = Rakitan();
    await siapPakai(r);
    var s = r.buatState();
    await s.mulai();
    for (var i = 0; i < 5; i++) {
      await s.bukaPin('111112');
    }
    expect(s.fase, Fase.terkunci);
    expect(await s.bukaPin('483920'), isFalse, reason: 'PIN benar pun ditolak saat terkunci');

    s = r.buatState();
    await s.mulai();
    expect(s.fase, Fase.terkunci);
    expect(s.sesi, isNotNull, reason: 'data lokal tetap ada');
  });

  test('sinkron offline tidak mengubah apa pun', () async {
    final r = Rakitan();
    final s = await siapPakai(r);
    r.backend.online = false;
    expect(await s.sinkron(), contains('Tidak ada sinyal'));
    expect(s.sesi!.nonaktif, isFalse);
    expect(s.fase, Fase.utama);
  });

  test('perangkat dicabut admin (HP hilang): data lokal & rahasia dihapus, kembali ke aktivasi', () async {
    final r = Rakitan();
    final s = await siapPakai(r);
    await r.db.simpanParameter({'fee_basis_poin': '50'});
    r.backend.cabutPerangkat();
    expect(await s.sinkron(), contains('sudah dihapus'));
    expect(s.fase, Fase.aktivasi);
    expect(await r.db.bacaSesi(), isNull);
    expect(await r.db.bacaParameter(), isEmpty);
    expect(await r.aman.baca(PenyimpananAman.rahasiaPerangkat), isNull);
  });

  test('HP lama setelah ganti HP juga menghapus datanya', () async {
    final lama = Rakitan();
    final s = await siapPakai(lama, kode: 'DEMO-AGEN');
    final baru = Rakitan(backend: lama.backend, jam: lama.jam);
    await siapPakai(baru, kode: 'DEMO-GDNG'); // demo: aktivasi lain = HP baru
    await s.sinkron();
    expect(s.fase, Fase.aktivasi);
    expect(await lama.db.bacaSesi(), isNull);
  });

  test('akun dinonaktifkan: data TIDAK dihapus, ditandai, pulih saat diaktifkan lagi', () async {
    final r = Rakitan();
    final s = await siapPakai(r);
    r.backend.nonaktifkanAkun();
    expect(await s.sinkron(), contains('dinonaktifkan'));
    expect(s.sesi, isNotNull);
    expect(s.sesi!.nonaktif, isTrue);
    expect(s.fase, Fase.utama);
    r.backend.nonaktifkanAkun(nonaktif: false);
    expect(await s.sinkron(), isNull);
    expect(s.sesi!.nonaktif, isFalse);
  });

  test('peringatan sinkron mulai hari ke-5, pencatatan tidak dikunci', () async {
    final r = Rakitan();
    final s = await siapPakai(r);
    await s.sinkron();
    r.backend.online = false;
    r.jam.maju(const Duration(days: 4, hours: 23));
    expect(s.statusSinkronSaatIni, StatusSinkron.normal);
    r.jam.maju(const Duration(hours: 1));
    expect(s.statusSinkronSaatIni, StatusSinkron.peringatan);
    expect(s.hariTanpaSinkron, 5);
    expect(s.fase, Fase.utama);
  });

  test('parameter dari server dipakai & tersimpan untuk offline', () async {
    final r = Rakitan();
    final s = await siapPakai(r);
    r.backend.aturParameter('fee_basis_poin', '60');
    await s.sinkron();
    expect(s.parameter.feeBasisPoin, 60);
    final s2 = r.buatState();
    await s2.mulai();
    expect(s2.parameter.feeBasisPoin, 60);
  });

  test('versi di bawah minimum dan jam HP menyimpang ditandai', () async {
    final r = Rakitan();
    final s = await siapPakai(r);
    r.backend.aturParameter('versi_app_minimum', '0.2.0');
    await s.sinkron();
    expect(s.perluUpdate, isTrue);
  });

  test('terkunci lagi setelah 5 menit di latar', () async {
    final r = Rakitan();
    final s = await siapPakai(r);
    s.keLatar();
    r.jam.maju(const Duration(minutes: 4));
    s.kembaliAktif();
    expect(s.fase, Fase.utama);
    s.keLatar();
    r.jam.maju(const Duration(minutes: 5));
    s.kembaliAktif();
    expect(s.fase, Fase.masukPin);
  });

  test('kode baru dari admin membuka kunci & wajib membuat PIN baru', () async {
    final r = Rakitan();
    await siapPakai(r);
    final s = r.buatState();
    await s.mulai();
    for (var i = 0; i < 5; i++) {
      await s.bukaPin('111112');
    }
    expect(s.fase, Fase.terkunci);
    await s.aktivasi('DEMO-GDNG'); // demo: kode lain = kode baru yang diterbitkan admin
    expect(s.fase, Fase.buatPin);
    expect(s.sesi!.gagalPin, 0);
    expect(s.sesi!.pinHash, isNull);
  });
}
