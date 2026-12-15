import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:nr_web/api.dart';
import 'package:nr_web/api_demo.dart';
import 'package:nr_web/peramban/peramban.dart';
import 'package:nr_web/sesi_web.dart';
import 'package:nr_web/ui/halaman_batch.dart';
import 'package:nr_web/ui/katalog_pembeli.dart';
import 'package:nr_web/ui/kerangka.dart';
import 'package:nr_web/ui/umum_web.dart';

// JPEG 1x1 piksel yang sah (untuk Image.memory di uji).
const jpeg1x1 =
    '/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////wgALCAABAAEBAREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=';

class Jam {
  DateTime t = DateTime(2026, 12, 15, 9);
  DateTime call() => t;
}

Future<SesiWeb> buka(WidgetTester t, {ApiDemo? api, Jam? jam}) async {
  t.view.physicalSize = const Size(1440, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final s = SesiWeb(api ?? ApiDemo(), jam: jam?.call, pakaiPengatur: false);
  await t.pumpWidget(AplikasiWeb(sesi: s, modeDemo: true));
  return s;
}

Future<void> masuk(WidgetTester t, String hp, [String sandi = 'rahasia-demo-1']) async {
  await t.enterText(find.byKey(const Key('hpWeb')), hp);
  await t.enterText(find.byKey(const Key('sandiWeb')), sandi);
  await t.tap(find.byKey(const Key('tombolMasuk')));
  await t.pumpAndSettle();
}

List<String> menu(WidgetTester t) => [for (final d in t.widget<NavigationRail>(find.byKey(const Key('menuWeb'))).destinations) (d.label as Text).data!];

Future<void> buka_(WidgetTester t, String judul) async {
  await t.tap(find.descendant(of: find.byKey(const Key('menuWeb')), matching: find.text(judul)));
  await t.pumpAndSettle();
}

/// Tabel lebar bisa digulir: gulir dulu sampai tombol terlihat, baru ketuk.
Future<void> ketuk(WidgetTester t, String key) async {
  // Halaman panjang (ListView) membangun isi secara malas: gulir dulu bila belum terbangun.
  if (find.byKey(Key(key)).evaluate().isEmpty) {
    await t.scrollUntilVisible(
      find.byKey(Key(key)),
      300,
      scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first,
    );
  }
  await t.ensureVisible(find.byKey(Key(key)));
  await t.pumpAndSettle();
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

Future<void> isiAlasan(WidgetTester t, [String a = 'sesuai bukti']) async {
  await t.enterText(find.byKey(const Key('alasan')), a);
  await t.tap(find.byKey(const Key('alasanOk')));
  await t.pumpAndSettle();
}

void main() {
  test('email akun web sama dengan server (62…@web.nusarempah.invalid)', () {
    expect(emailWeb('0812-0000-0001'), '6281200000001@web.nusarempah.invalid');
    expect(emailWeb('+62 812 0000 0001'), '6281200000001@web.nusarempah.invalid');
  });

  testWidgets('login salah ditolak; admin masuk dengan menu sesuai izin; Keluar', (t) async {
    await buka(t);
    await masuk(t, '081200000001', 'salah-sandi-12');
    expect(find.text('Nomor HP atau kata sandi salah.'), findsOneWidget);
    await masuk(t, '081200000001');
    expect(find.byKey(const Key('namaWeb')), findsOneWidget);
    expect(menu(t), [
      'Beranda',
      'Dasbor MOV',
      'Persetujuan',
      'Transaksi',
      'Petani',
      'Tarik persetujuan',
      'Harga',
      'Pengaduan',
      'Stok & opname',
      'Batch',
      'Permintaan pembeli',
      'Data bulanan',
      'Pengguna',
      'Monitor sinkron',
      'HP cadangan',
      'Uji pemulihan',
      'Parameter',
      'Audit',
    ]);
    expect(find.text('1 koreksi transaksi menunggu persetujuan'), findsOneWidget);
    expect(find.text('1 HP belum sinkron ≥ 5 hari'), findsOneWidget);
    expect(find.textContaining('Slip terkirim (30 hari): 0,0% dari 2 transaksi · target ≥ 95%'), findsOneWidget);
    expect(find.textContaining('Nota kertas (30 hari): 0 transaksi · aplikasi 2 · belum ada pencocokan'), findsOneWidget);
    expect(find.textContaining('Kesesuaian grading (30 hari): belum ada cek ulang mutu · target ≥ 90%'), findsOneWidget);
    await t.tap(find.byKey(const Key('keluarWeb')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('tombolMasuk')), findsOneWidget);
  });

  testWidgets('menu keuangan & pengurus berbeda (izin per peran)', (t) async {
    final s = await buka(t);
    await masuk(t, '081200000002');
    expect(menu(t), [
      'Beranda',
      'Dasbor MOV',
      'Transaksi',
      'Harga',
      'Pembayaran',
      'Fee pengumpul',
      'Pengaduan',
      'Stok & opname',
      'Batch',
      'Data bulanan',
      'Parameter',
      'Audit',
    ]);
    expect(find.text('1 opname/saldo awal menunggu tanda tangan'), findsOneWidget);
    expect(find.text('0 transaksi belum lunas lebih dari 8 hari'), findsOneWidget);
    await s.keluar();
    await t.pumpAndSettle();
    await masuk(t, '081200000003');
    expect(menu(t), ['Beranda', 'Dasbor MOV', 'Data bulanan', 'Uji pemulihan', 'Parameter', 'Audit']);
    expect(find.textContaining('Uji pemulihan cadangan belum pernah lulus'), findsOneWidget);
    expect(find.textContaining('dari 7 indikator mencapai target 3 bulan'), findsOneWidget);
  });

  testWidgets('keluar otomatis setelah 15 menit tanpa aktivitas', (t) async {
    final jam = Jam();
    final s = await buka(t, jam: jam);
    await masuk(t, '081200000001');
    jam.t = jam.t.add(const Duration(minutes: 14));
    s.periksaDiam();
    await t.pumpAndSettle();
    expect(s.profil, isNotNull);
    jam.t = jam.t.add(const Duration(minutes: 1));
    s.periksaDiam();
    await t.pumpAndSettle();
    expect(s.profil, isNull);
    expect(find.byKey(const Key('infoMasuk')), findsOneWidget);
  });

  testWidgets('aktivasi akun web: kode + nomor HP terdaftar + kata sandi baru', (t) async {
    final api = ApiDemo();
    final s0 = SesiWeb(api, pakaiPengatur: false);
    await s0.masuk('081200000001', 'rahasia-demo-1');
    final idBaru =
        ((await api.rpc('buat_pengguna', {
              'p_nama': 'Pak Ronny',
              'p_no_hp': '081299990000',
              'p_peran': ['pendamping'],
              'p_wilayah_id': 1,
            }))
            as Map)['pengguna_id'];
    final k =
        (await api.rpc('terbitkan_kode_aktivasi', {'p_pengguna_id': idBaru, 'p_kanal': 'web', 'p_metode': 'jarak_jauh', 'p_alasan': 'akun baru'})
            as Map)['kode_aktivasi'];
    await api.keluar();

    await buka(t, api: api);
    await t.tap(find.byKey(const Key('gantiModeMasuk')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('kodeWeb')), '$k');
    await t.enterText(find.byKey(const Key('hpWeb')), '081211112222');
    await t.enterText(find.byKey(const Key('sandiWeb')), 'sandi-baru-123');
    await t.enterText(find.byKey(const Key('sandiWeb2')), 'sandi-baru-123');
    await t.tap(find.byKey(const Key('tombolMasuk')));
    await t.pumpAndSettle();
    expect(find.textContaining('nomor HP tidak cocok'), findsOneWidget, reason: 'kode bocor tidak bisa dipakai nomor lain');
    await t.enterText(find.byKey(const Key('hpWeb')), '081299990000');
    await t.tap(find.byKey(const Key('tombolMasuk')));
    await t.pumpAndSettle();
    expect(find.text('Pak Ronny'), findsOneWidget);
    expect(find.text('0 pengaduan terbuka'), findsOneWidget);
  });

  testWidgets('pengguna: kombinasi peran terlarang dicegah; QR aktivasi berlaku 15 menit', (t) async {
    await buka(t);
    await masuk(t, '081200000001');
    await buka_(t, 'Pengguna');
    expect(find.text('HP baru aktif (7 hari terakhir)'), findsOneWidget);
    await t.tap(find.byKey(const Key('tambahPengguna')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('namaBaru')), 'Pak Uji');
    await t.enterText(find.byKey(const Key('hpBaru')), '081277776666');
    await t.tap(find.byKey(const Key('peran_pengumpul')));
    await t.tap(find.byKey(const Key('peran_gudang')));
    await t.pumpAndSettle();
    expect(find.textContaining('Tidak boleh Pengumpul + Petugas gudang'), findsOneWidget);
    await t.tap(find.byKey(const Key('peran_gudang')));
    await t.pumpAndSettle();
    expect(find.textContaining('wajib memilih wilayah'), findsOneWidget);

    await t.tap(find.text('Batal'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('aksi_Pak Lukas Tuasikal')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('aksi_Pak Lukas Tuasikal')));
    await t.pumpAndSettle();
    await t.tap(find.text('Tampilkan QR aktivasi HP (tatap muka)'));
    await t.pumpAndSettle();
    await isiAlasan(t, 'ganti HP rusak');
    expect(find.byKey(const Key('qrAktivasi')), findsOneWidget);
    expect(find.textContaining('Berlaku 14 menit'), findsOneWidget);
  });

  testWidgets('harga: urutan A≥B≥C dan konfirmasi kedua untuk perubahan > 15%', (t) async {
    await buka(t);
    await masuk(t, '081200000001');
    await buka_(t, 'Harga');
    await t.tap(find.byKey(const Key('terbitkanHarga')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('hargaA')), '100000');
    await t.enterText(find.byKey(const Key('hargaB')), '120000');
    await t.enterText(find.byKey(const Key('hargaC')), '80000');
    await t.enterText(find.byKey(const Key('alasanHarga')), 'Rapat pengurus 12/2026');
    await t.tap(find.byKey(const Key('simpanHarga')));
    await t.pumpAndSettle();
    expect(find.text('Harga harus A ≥ B ≥ C.'), findsOneWidget);
    await t.enterText(find.byKey(const Key('hargaA')), '140000');
    await t.enterText(find.byKey(const Key('hargaB')), '120000');
    await t.tap(find.byKey(const Key('simpanHarga')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('konfirmasiHarga')), findsOneWidget);
    await t.tap(find.byKey(const Key('konfirmasiHarga')));
    await t.tap(find.byKey(const Key('simpanHarga')));
    await t.pumpAndSettle();
    expect(find.text('v2'), findsOneWidget);
    expect(find.text('Rp140.000'), findsOneWidget);
  });

  testWidgets('pembayaran transfer: jadwal → ekspor CSV → impor mutasi bank lunas; koreksi setelah dibayar lewat keuangan', (t) async {
    final api = ApiDemo();
    final s = await buka(t, api: api);
    await masuk(t, '081200000002');
    await buka_(t, 'Pembayaran');
    expect(find.text('Tagihan belum dijadwalkan (2)'), findsOneWidget);
    await t.tap(find.byKey(const Key('pilih_K7M2Q9XA3B')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('jadwalTransfer')));
    await t.pumpAndSettle();
    await isiAlasan(t, 'Pembayaran mingguan');
    expect(find.text('Dijadwalkan (1)'), findsOneWidget);
    final kode = api.bayar.single['kode'] as String;

    await t.tap(find.byKey(const Key('eksporBayar')));
    await t.pumpAndSettle();
    final (nama, isi) = unduhanTerakhir!;
    expect(nama, startsWith('daftar-bayar-'));
    expect(isi, contains('$kode;Maria Tuhumury;BRI;0123456789;Maria Tuhumury;1375000'));

    await t.tap(find.byKey(const Key('imporMutasi')));
    await t.pumpAndSettle();
    await t.enterText(
      find.byKey(const Key('teksMutasi')),
      'Tanggal;Keterangan;Debet;Referensi\n16/12/2026;TRSF $kode MARIA;1.375.000,00;BRI-778\n16/12/2026;TRSF NRZZZZZZ;5.000,00;X\n',
    );
    await t.tap(find.byKey(const Key('jalankanImpor')));
    await t.pumpAndSettle();
    expect(find.text('1 dari 2 baris cocok dan ditandai lunas.'), findsOneWidget);
    expect(find.text('Tidak cocok: kode bayar tidak ada'), findsOneWidget);
    await t.tap(find.byKey(const Key('selesaiImpor')));
    await t.pumpAndSettle();
    expect(find.text('Dijadwalkan (0)'), findsOneWidget);
    expect(api.bayar.single['sumber_lunas'], 'impor');

    // Koreksi transaksi yang sudah lunas: admin setuju → menunggu keuangan → keuangan setuju → lebih bayar.
    await s.keluar();
    await t.pumpAndSettle();
    await masuk(t, '081200000001');
    await buka_(t, 'Persetujuan');
    await t.tap(find.text('Setujui').first);
    await t.pumpAndSettle();
    await isiAlasan(t, 'Foto timbangan jelas 12 kg');
    expect(api.koreksi.single['status'], 'menunggu_keuangan');
    await s.keluar();
    await t.pumpAndSettle();
    await masuk(t, '081200000002');
    await buka_(t, 'Pembayaran');
    expect(find.byKey(const Key('koreksiDibayar_K7M2Q9XA3B')), findsOneWidget);
    await t.tap(find.byKey(const Key('setujuiDibayar_K7M2Q9XA3B')));
    await t.pumpAndSettle();
    await isiAlasan(t, 'Selisih ditagih ke pembayaran berikut');
    await t.scrollUntilVisible(find.text('+Rp55.000'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Lebih bayar setelah koreksi'), findsOneWidget);
  });

  testWidgets('fee pengumpul: ditahan karena selisih timbang, lepas tahan, lalu bayar', (t) async {
    final api = ApiDemo();
    await buka(t, api: api);
    await masuk(t, '081200000002');
    await buka_(t, 'Fee pengumpul');
    final nama = find.textContaining('Rincian');
    expect(nama, findsOneWidget);
    expect(find.text('Rp0 (0)'), findsWidgets, reason: 'belum ada fee siap');
    await t.ensureVisible(nama);
    await t.tap(nama);
    await t.pumpAndSettle();
    expect(find.text('Ditahan (selisih 5.0%)'), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('lepasTahan_Q3W8E2R5T7')));
    await t.tap(find.byKey(const Key('lepasTahan_Q3W8E2R5T7')));
    await t.pumpAndSettle();
    await isiAlasan(t, 'Kadar air turun, wajar');
    expect(find.text('Fee struk Q3W8E2R5T7 siap dibayar.'), findsOneWidget);
    await t.pumpAndSettle(const Duration(seconds: 5));
    // 880.000 × 0,5% × 7.600/8.000 = 4.180
    expect(find.text('Rp4.180 (1)'), findsOneWidget, reason: 'kolom siap dibayar');
    expect(find.text('Rp0 (0)'), findsOneWidget, reason: 'kolom ditahan kosong');
    await t.ensureVisible(find.widgetWithText(FilledButton, 'Bayar'));
    await t.tap(find.widgetWithText(FilledButton, 'Bayar'));
    await t.pumpAndSettle();
    await isiAlasan(t, 'Transfer BRI ref 99812');
    expect(find.textContaining('Rp4.180 · '), findsOneWidget, reason: 'kolom sudah dibayar');
  });

  testWidgets('harga per wilayah: draf → terbit; papan harga gudang; panduan foto mutu', (t) async {
    await buka(t);
    await masuk(t, '081200000001');
    await buka_(t, 'Harga');
    await t.tap(find.byKey(const Key('terbitkanHarga')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wilayahHarga')));
    await t.pumpAndSettle();
    await t.tap(find.text('Leihitu (Maluku) saja').last);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('hargaA')), '112000');
    await t.enterText(find.byKey(const Key('hargaB')), '101000');
    await t.enterText(find.byKey(const Key('hargaC')), '86000');
    await t.enterText(find.byKey(const Key('alasanHarga')), 'Usulan harga Maluku');
    await t.tap(find.byKey(const Key('simpanDrafHarga')));
    await t.pumpAndSettle();
    expect(find.text('Draf menunggu terbit'), findsOneWidget);
    expect(find.text('v2'), findsNothing, reason: 'draf belum menjadi versi');

    await t.tap(find.byKey(const Key('terbitDraf_1')));
    await t.pumpAndSettle();
    await isiAlasan(t, 'Rapat pengurus 15/12');
    expect(find.text('Draf menunggu terbit'), findsNothing);
    expect(find.text('Leihitu'), findsOneWidget);
    expect(find.text('Rp112.000'), findsOneWidget);

    // Papan harga gudang Hila hari ini: harga wilayah baru berlaku besok, jadi masih harga semua wilayah.
    await t.tap(find.byKey(const Key('papanHarga')));
    await t.pumpAndSettle();
    expect(find.text('HARGA BELI KOPERASI HARI INI'), findsOneWidget);
    expect(find.text('Rp110.000/kg'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('isiPapan')), matching: find.textContaining('Semua wilayah')), findsNWidgets(2));
    final cetak = jumlahCetak;
    await t.tap(find.byKey(const Key('cetakPapan')));
    expect(jumlahCetak, cetak + 1);
    await t.tap(find.text('Tutup'));
    await t.pumpAndSettle();

    // Panduan foto: bukan gambar ditolak; JPEG diterima.
    await t.ensureVisible(find.byKey(const Key('ubahPanduan_cengkeh_A')));
    await t.pumpAndSettle(const Duration(seconds: 5)); // tunggu snackbar hilang
    await t.tap(find.byKey(const Key('ubahPanduan_cengkeh_A')));
    await t.pumpAndSettle();
    berkasUji = Uint8List.fromList(utf8.encode('bukan gambar'));
    await t.tap(find.byKey(const Key('pilihFotoPanduan')));
    await t.pumpAndSettle();
    expect(find.text('Pilih foto JPEG atau PNG.'), findsOneWidget);
    berkasUji = Uint8List.fromList(base64Decode(jpeg1x1));
    await t.tap(find.byKey(const Key('pilihFotoPanduan')));
    await t.pumpAndSettle();
    expect(find.textContaining('Foto baru'), findsOneWidget);
    await t.enterText(find.byKey(const Key('alasanPanduan')), 'Disahkan kepala mutu');
    await t.tap(find.byKey(const Key('simpanPanduan')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('simpanPanduan')), findsNothing);
    expect(find.descendant(of: find.byKey(const Key('panduan_cengkeh_A')), matching: find.byType(Image)), findsOneWidget);
  });

  testWidgets('portal petani: cek struk (sah/tidak), riwayat dengan kode struk + 4 digit HP, lapor masalah, cek status', (t) async {
    final api = ApiDemo();
    await buka(t, api: api);
    await t.tap(find.byKey(const Key('bukaPortalPetani')));
    await t.pumpAndSettle();
    // Cek struk: isi QR "NRS1:..." juga diterima; nama petani disamarkan.
    await t.enterText(find.byKey(const Key('kodeCekStruk')), 'NRS1:k7m2q9xa3b');
    await t.tap(find.byKey(const Key('tombolCekStruk')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('strukSah')), findsOneWidget);
    expect(find.text('M**** T****'), findsOneWidget);
    expect(find.textContaining('Tuhumury'), findsNothing);
    await t.enterText(find.byKey(const Key('kodeCekStruk')), 'ZZZZZZZZZZ');
    await t.tap(find.byKey(const Key('tombolCekStruk')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('strukTidakSah')), findsOneWidget);

    // Riwayat: 4 digit salah ditolak, benar -> daftar transaksi miliknya.
    await t.tap(find.byKey(const Key('tabRiwayat')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('kodeMasukPetani')), 'K7M2Q9XA3B');
    await t.enterText(find.byKey(const Key('hp4MasukPetani')), '9999');
    await t.tap(find.byKey(const Key('tombolMasukPetani')));
    await t.pumpAndSettle();
    expect(find.text('Kode struk atau 4 angka terakhir nomor HP tidak cocok.'), findsOneWidget);
    await t.enterText(find.byKey(const Key('hp4MasukPetani')), '0001');
    await t.tap(find.byKey(const Key('tombolMasukPetani')));
    await t.pumpAndSettle();
    expect(find.text('Halo, Maria Tuhumury'), findsOneWidget);
    expect(find.textContaining('Struk K7M2Q9XA3B'), findsOneWidget);
    expect(find.textContaining('Struk Q3W8E2R5T7'), findsOneWidget);

    // Lapor masalah saat masuk -> terhubung ke petani; kode AD...... dan cek status.
    await t.tap(find.byKey(const Key('tabAduan')));
    await t.pumpAndSettle();
    expect(find.text('Terhubung ke data Anda (Maria Tuhumury).'), findsOneWidget);
    await t.enterText(find.byKey(const Key('isiAduan')), 'Sudah dua minggu belum dibayar');
    await t.enterText(find.byKey(const Key('strukAduan')), 'K7M2Q9XA3B');
    await t.ensureVisible(find.byKey(const Key('kirimAduan')));
    await t.tap(find.byKey(const Key('kirimAduan')));
    await t.pumpAndSettle();
    expect(api.aduan, hasLength(1));
    final kode = api.aduan.single['kode'] as String;
    expect(kode, matches(RegExp(r'^AD[A-Z2-9]{6}$')));
    expect(api.aduan.single['petani'], 'Maria Tuhumury');
    expect(find.text('Kode pengaduan: $kode'), findsOneWidget);
    await t.enterText(find.byKey(const Key('kodeCekAduan')), kode.toLowerCase());
    await t.ensureVisible(find.byKey(const Key('tombolCekAduan')));
    await t.tap(find.byKey(const Key('tombolCekAduan')));
    await t.pumpAndSettle();
    expect(find.text('$kode · Baru diterima'), findsOneWidget);
  });

  testWidgets('ekspor CSV (P17): tiap daftar bisa diunduh, unduhan tercatat di audit, isi aman untuk Excel', (t) async {
    final api = ApiDemo();
    api.transaksi.first['petani'] = '=HYPERLINK("x")';
    await buka(t, api: api);
    await masuk(t, '081200000001');
    await buka_(t, 'Transaksi');
    unduhanTerakhir = null;
    await t.tap(find.byKey(const Key('ekspor_transaksi')));
    await t.pumpAndSettle();
    final (nama, isi) = unduhanTerakhir!;
    expect(nama, matches(RegExp(r'^transaksi-\d{4}-\d{2}-\d{2}\.csv$')));
    expect(isi, startsWith('\uFEFFWaktu;Waktu server;Struk;'));
    expect(isi.trim().split('\n'), hasLength(1 + api.transaksi.length));
    expect(isi, contains("'=HYPERLINK"), reason: 'rumus Excel dinetralkan');
    expect(find.textContaining('Unduhan tercatat di jejak audit'), findsOneWidget);
    final a = api.audit.first;
    expect(
      [a['aksi'], a['objek'], a['objek_id'], a['izin'], (a['sesudah'] as Map)['baris']],
      ['ekspor_csv', 'transaksi', 'transaksi', 'transaksi.baca_semua', api.transaksi.length],
    );

    await buka_(t, 'Petani');
    await t.tap(find.byKey(const Key('ekspor_petani')));
    await t.pumpAndSettle();
    expect(unduhanTerakhir!.$1, startsWith('petani-'));
    expect(unduhanTerakhir!.$2, contains('Kode;Nama;Desa;Pengumpul'));
    expect(api.audit.first['objek_id'], 'petani');
  });

  testWidgets('ekspor CSV ditolak server = tidak ada berkas', (t) async {
    final api = ApiDemo();
    await buka(t, api: api);
    await masuk(t, '081200000004');
    await buka_(t, 'Pengaduan');
    unduhanTerakhir = null;
    // Pendamping tidak berhak atas daftar transaksi: server menolak, tidak ada unduhan, pesan galat tampil.
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TombolEkspor(
            EksporCsv(
              api,
              'transaksi',
              kepala: const ['a'],
              baris: const [
                ['b'],
              ],
            ),
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const Key('ekspor_transaksi')));
    await t.pumpAndSettle();
    expect(unduhanTerakhir, isNull);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(api.audit.where((x) => x['aksi'] == 'ekspor_csv'), isEmpty);
  });

  testWidgets('parameter: admin mengubah tanggal akhir nota kertas (beralasan, tervalidasi); fee wajib nomor keputusan board', (t) async {
    final api = ApiDemo();
    await buka(t, api: api);
    await masuk(t, '081200000001');
    await buka_(t, 'Parameter');
    expect(find.byKey(const Key('nilaiParameter_akhir_nota_kertas')), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('ubahParameter_akhir_nota_kertas')));
    await t.tap(find.byKey(const Key('ubahParameter_akhir_nota_kertas')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('nilaiBaru')), '2027-02-30');
    await t.enterText(find.byKey(const Key('alasanParameter')), 'keputusan rapat');
    await t.tap(find.byKey(const Key('simpanParameter')));
    await t.pumpAndSettle();
    expect(find.text('Nilai tidak sah: periksa format dan batasnya.'), findsOneWidget);
    await t.enterText(find.byKey(const Key('nilaiBaru')), '2027-12-01');
    await t.tap(find.byKey(const Key('simpanParameter')));
    await t.pumpAndSettle();
    expect(api.parameter['akhir_nota_kertas'], '2027-12-01');
    expect(api.audit.first['aksi'], 'ubah_parameter');

    await t.ensureVisible(find.byKey(const Key('ubahParameter_fee_basis_poin')));
    await t.tap(find.byKey(const Key('ubahParameter_fee_basis_poin')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('nilaiBaru')), '60');
    await t.enterText(find.byKey(const Key('alasanParameter')), 'naik fee');
    await t.tap(find.byKey(const Key('simpanParameter')));
    await t.pumpAndSettle();
    expect(find.text('Parameter ini wajib disertai nomor keputusan board.'), findsOneWidget);
    await t.enterText(find.byKey(const Key('noKeputusan')), 'KB-07/2027');
    await t.tap(find.byKey(const Key('simpanParameter')));
    await t.pumpAndSettle();
    expect(api.parameter['fee_basis_poin'], '60');
    expect(find.text('No. KB-07/2027'), findsOneWidget);
  });

  testWidgets('parameter: pengurus hanya membaca', (t) async {
    await buka(t, api: ApiDemo());
    await masuk(t, '081200000003');
    await buka_(t, 'Parameter');
    expect(find.byKey(const Key('nilaiParameter_fee_basis_poin')), findsOneWidget);
    expect(find.byKey(const Key('ubahParameter_fee_basis_poin')), findsNothing);
  });

  testWidgets('nota kertas di web: transaksi kertas ditandai & dihitung terpisah, foto nota bisa dibuka, dasbor cocok', (t) async {
    final api = ApiDemo();
    final t0 = api.transaksi.first;
    api.transaksi.add({
      ...t0,
      'id': 'trx-kertas-1',
      'kode_struk': 'NOTAK3RTAS',
      'sumber': 'kertas',
      'no_nota': 'A-12',
      'total': 2000000,
      'berat_gram': 20000,
      'tanda': ['nota_kertas'],
      'diterima_gudang': false,
      'dikoreksi': false,
    });
    api.fotoNota['trx-kertas-1'] = jpeg1x1;
    api.cocokNota.addAll([true, true, false]);
    await buka(t, api: api);
    await masuk(t, '081200000003');
    expect(find.textContaining('Nota kertas (30 hari): 1 transaksi · aplikasi 2 · cocok 66,7% dari 3 dicocokkan · target ≥ 98%'), findsOneWidget);
    await t.tap(find.byKey(const Key('keluarWeb')));
    await t.pumpAndSettle();
    await masuk(t, '081200000001');
    await buka_(t, 'Transaksi');
    expect(find.textContaining('1 dari nota kertas (Rp2.000.000)'), findsOneWidget);
    expect(find.text('nota_kertas'), findsNothing, reason: 'tanda internal tidak ditampilkan mentah');
    await t.ensureVisible(find.byKey(const Key('fotoNota_NOTAK3RTAS')));
    await t.tap(find.byKey(const Key('fotoNota_NOTAK3RTAS')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('dialogFotoNota')), findsOneWidget);
    expect(find.text('Nota A-12 · struk NOTAK3RTAS'), findsOneWidget);
  });

  testWidgets('pengaduan staf: pendamping catat lisan, tindak lanjut + berulang; lewat tenggat merah; keuangan hanya jenis bayar', (t) async {
    final api = ApiDemo();
    await buka(t, api: api);
    await masuk(t, '081200000004');
    expect(menu(t), contains('Pengaduan'));
    await buka_(t, 'Pengaduan');
    await t.tap(find.byKey(const Key('catatAduan')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('isiCatat')), 'Pengumpul datang terlambat terus');
    await t.tap(find.byKey(const Key('jenisCatat')));
    await t.pumpAndSettle();
    await t.tap(find.text('Perilaku petugas').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('simpanCatat')));
    await t.pumpAndSettle(const Duration(seconds: 5));
    expect(api.aduan.single['kanal'], 'lisan');
    expect(api.aduan.single['dicatat_oleh'], 'Ibu Ana Pendamping');
    final kode = api.aduan.single['kode'] as String;
    // Tenggat dibuat lewat -> merah.
    api.aduan.single['tenggat'] = '2026-12-01';
    await buka_(t, 'Beranda');
    expect(find.text('1 pengaduan terbuka · 1 lewat tenggat 3 hari kerja'), findsOneWidget);
    await buka_(t, 'Pengaduan');
    expect(t.widget<Text>(find.byKey(Key('tenggat_$kode'))).style?.color, const Color(0xFFB3261E));
    await t.ensureVisible(find.byKey(Key('bukaAduan_$kode')));
    await t.tap(find.byKey(Key('bukaAduan_$kode')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('catatanTindak')), 'Sudah ditegur, jadwal diperbaiki');
    await t.ensureVisible(find.byKey(const Key('berulangAduan')));
    await t.tap(find.byKey(const Key('berulangAduan')));
    await t.tap(find.byKey(const Key('simpanTindak')));
    await t.pumpAndSettle(const Duration(seconds: 5));
    expect(api.aduan.single['status'], 'ditindaklanjuti');
    expect(api.aduan.single['berulang'], true);
    expect(api.aduan.single['penanggung_jawab'], 'Ibu Ana Pendamping');
    expect(find.text('berulang'), findsOneWidget);
    // Keuangan: pengaduan perilaku tidak terlihat (hanya terkait bayar).
    await t.tap(find.byKey(const Key('keluarWeb')));
    await t.pumpAndSettle();
    await masuk(t, '081200000002');
    await buka_(t, 'Pengaduan');
    expect(find.text('Belum ada pengaduan.'), findsOneWidget);
    expect(find.byKey(const Key('catatAduan')), findsNothing);
  });

  testWidgets('persetujuan koreksi: disetujui -> total transaksi berubah, tercatat di audit', (t) async {
    final api = ApiDemo();
    await buka(t, api: api);
    await masuk(t, '081200000001');
    await buka_(t, 'Persetujuan');
    expect(find.textContaining('Struk K7M2Q9XA3B'), findsOneWidget);
    await t.tap(find.byKey(const Key('setujui_K7M2Q9XA3B')));
    await t.pumpAndSettle();
    await isiAlasan(t, 'foto timbangan jelas');
    expect(find.text('Tidak ada koreksi menunggu.'), findsOneWidget);
    await buka_(t, 'Transaksi');
    expect(find.text('Rp1.320.000'), findsWidgets);
    expect(find.text('dikoreksi'), findsOneWidget);
    await buka_(t, 'Audit');
    expect(find.text('foto timbangan jelas'), findsOneWidget);
  });

  testWidgets('tidak bisa menyetujui koreksi milik sendiri (server menolak)', (t) async {
    final api = ApiDemo();
    final s = SesiWeb(api, pakaiPengatur: false);
    await s.masuk('081200000001', 'rahasia-demo-1');
    api.koreksi.first['pengaju_id'] = s.profil!.id;
    expect(
      () => api.rpc('putuskan_koreksi', {'p_id': api.koreksi.first['id'], 'p_setuju': true, 'p_alasan': 'oke saja'}),
      throwsA(isA<GalatApi>().having((e) => e.kode, 'kode', 'tidak_boleh_diri_sendiri')),
    );
  });

  testWidgets('keuangan menandatangani saldo awal -> terkunci', (t) async {
    await buka(t);
    await masuk(t, '081200000002');
    await buka_(t, 'Stok & opname');
    expect(find.text('Tanda tangani'), findsOneWidget);
    await t.tap(find.text('Tanda tangani'));
    await t.pumpAndSettle();
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Tanda tangani')));
    await t.pumpAndSettle();
    expect(find.textContaining('Terkunci · Pak Johan Keuangan'), findsOneWidget);
    expect(find.text('250 kg'), findsOneWidget);
    // Kartu stok: saldo awal yang baru dikunci muncul di riwayat keluar-masuk.
    await t.ensureVisible(find.byKey(const Key('tabelMutasi')));
    expect(find.text('Saldo awal go-live'), findsOneWidget);
    expect(find.text('+250 kg'), findsOneWidget);

    // Audit keuangan hanya bidangnya: ttd opname terlihat, tindakan pengguna tidak.
    await buka_(t, 'Audit');
    expect(find.textContaining('Hanya catatan bidang Anda'), findsOneWidget);
    expect(find.text('ttd_opname'), findsOneWidget);
    expect(find.text('buat_pengguna'), findsNothing);
  });

  testWidgets('audit admin: semua catatan terlihat', (t) async {
    await buka(t);
    await masuk(t, '081200000001');
    await buka_(t, 'Audit');
    expect(find.textContaining('Anda melihat semua catatan audit'), findsOneWidget);
  });

  testWidgets('impor petani lama: tandai kemungkinan ganda', (t) async {
    await buka(t);
    await masuk(t, '081200000001');
    await buka_(t, 'Petani');
    await t.tap(find.byKey(const Key('imporPetani')));
    await t.pumpAndSettle();
    await t.enterText(
      find.byKey(const Key('teksImpor')),
      'nama;desa;hp;komoditas;luas\nMaria Tuhumury; Hila; ; cengkeh; 1\nYosef Latumahina; Hila; 081233334444; pala; 0,5\n; Hila',
    );
    await t.tap(find.text('Wilayah').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Leihitu').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Pengumpul penanggung jawab').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Pak Lukas Tuasikal').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Impor'));
    await t.pumpAndSettle();
    await isiAlasan(t, 'migrasi buku lama');
    expect(find.textContaining('2 masuk, 1 ditandai kemungkinan ganda, 1 gagal'), findsOneWidget);
  });

  testWidgets('tarik persetujuan: pendamping menarik, HP & rekening hilang, arsip tidak bisa dibuka admin', (t) async {
    final api = ApiDemo();
    final s = await buka(t, api: api);
    final p1 = api.petani.first;
    await masuk(t, '081200000004');
    expect(menu(t), contains('Tarik persetujuan'));
    expect(menu(t), isNot(contains('Petani')));
    await buka_(t, 'Tarik persetujuan');
    await t.enterText(find.byKey(const Key('kodePetaniTarik')), 'p1-00001');
    await t.tap(find.byKey(const Key('cariPetaniTarik')));
    await t.pumpAndSettle();
    expect(find.text('Maria Tuhumury · P1-00001'), findsOneWidget);
    expect(find.textContaining('6281311110001'), findsNothing, reason: 'nomor HP tidak ditampilkan');
    await t.tap(find.byKey(const Key('tarik_P1-00001')));
    await t.pumpAndSettle();
    await isiAlasan(t, 'petani minta lewat pendamping');
    expect(find.textContaining('Persetujuan ditarik'), findsOneWidget);
    expect([p1['status'], p1['no_hp'], p1['rekening']], ['arsip', null, null]);
    expect([api.audit.first['aksi'], api.audit.first['izin']], ['tarik_persetujuan', 'petani.tarik_persetujuan']);
    await s.keluar();
    await t.pumpAndSettle();

    await masuk(t, '081200000001');
    await buka_(t, 'Petani');
    expect(find.text('Arsip'), findsOneWidget);
    await ketuk(t, 'bukaArsip_P1-00001');
    await isiAlasan(t, 'coba buka lagi');
    expect(find.textContaining('Daftarkan ulang dengan persetujuan baru'), findsOneWidget);
    expect(p1['status'], 'arsip');
  });

  testWidgets('petani: HP tersamar, arsip & buka arsip, gabung bisa dipulihkan ≤ 30 hari, retensi kontak', (t) async {
    final api = ApiDemo();
    await buka(t, api: api);
    await masuk(t, '081200000001');
    await buka_(t, 'Petani');
    final [p1, p2] = api.petani;
    final r = await api.rpc('daftar_petani', {'p_cari': null, 'p_hanya_ganda': false}) as List;
    expect((r.first as Map)['no_hp'], '+62813*****001');

    await ketuk(t, 'arsipkan_P1-00001');
    await isiAlasan(t, 'pindah ke luar pilot');
    expect(p1['status'], 'arsip');
    await ketuk(t, 'bukaArsip_P1-00001');
    await isiAlasan(t, 'kembali menjual');
    expect(p1['status'], 'aktif');

    await t.ensureVisible(find.text('Gabungkan'));
    await t.pumpAndSettle();
    await t.tap(find.text('Gabungkan'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('P1-00001 · Maria Tuhumury'));
    await t.pumpAndSettle();
    await isiAlasan(t, 'orang yang sama');
    expect([p2['status'], p2['digabung_ke']], ['arsip', p1['id']]);
    await ketuk(t, 'bukaArsip_P1-00002');
    expect(find.textContaining('Bisa dipulihkan sampai'), findsOneWidget);
    await isiAlasan(t, 'ternyata orang berbeda');
    expect([p2['status'], p2['digabung_ke']], ['aktif', null]);
    expect(api.audit.first['aksi'], 'pulihkan_gabung_petani');

    // Retensi: tidak ada yang lewat 24 bulan -> hanya pesan.
    await t.tap(find.byKey(const Key('retensiPetani')));
    await t.pumpAndSettle();
    expect(find.textContaining('Tidak ada petani yang lewat masa retensi 24 bulan'), findsOneWidget);
    p1['terakhir_aktif'] = DateTime.now().subtract(const Duration(days: 800)).toIso8601String();
    p2['terakhir_aktif'] = DateTime.now().subtract(const Duration(days: 800)).toIso8601String();
    p2['no_hp'] = null;
    await t.tap(find.byKey(const Key('retensiPetani')));
    await t.pumpAndSettle();
    expect(find.text('Samarkan kontak 1 petani?'), findsOneWidget);
    await isiAlasan(t, 'retensi berkala');
    expect([p1['no_hp'], p1['rekening'], api.audit.first['aksi']], [null, null, 'retensi_kontak']);
  });

  testWidgets('HP cadangan: tambah, target 10%, label ganda ditolak, ubah status', (t) async {
    final api = ApiDemo();
    await buka(t, api: api);
    await masuk(t, '081200000001');
    await buka_(t, 'HP cadangan');
    expect(find.textContaining('Siap 0 dari target 1'), findsOneWidget);
    expect(find.text('Kurang 1'), findsOneWidget);
    Future<void> isi(String label, String alasan) async {
      await t.enterText(find.byKey(const Key('labelCadangan')), label);
      await t.enterText(find.byKey(const Key('modelCadangan')), 'Redmi 9A');
      await t.enterText(find.byKey(const Key('alasanCadangan')), alasan);
      await t.tap(find.byKey(const Key('simpanCadangan')));
      await t.pumpAndSettle();
    }

    await t.tap(find.byKey(const Key('tambahCadangan')));
    await t.pumpAndSettle();
    await isi('CAD-01', 'pengadaan awal');
    expect(find.textContaining('Siap 1 dari target 1'), findsOneWidget);
    expect(find.text('Cukup'), findsOneWidget);
    await t.tap(find.byKey(const Key('tambahCadangan')));
    await t.pumpAndSettle();
    await isi('CAD-01', 'pengadaan kedua');
    expect(find.byKey(const Key('galatCadangan')), findsOneWidget);
    expect(find.text('Label ini sudah dipakai.'), findsOneWidget);
    await t.tap(find.text('Batal'));
    await t.pumpAndSettle();

    await ketuk(t, 'ubahCadangan_CAD-01');
    await t.tap(find.byKey(const Key('statusCadangan')));
    await t.pumpAndSettle();
    await t.tap(find.text('Dipakai').last);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('alasanCadangan')), 'ganti HP agen rusak');
    await t.tap(find.byKey(const Key('simpanCadangan')));
    await t.pumpAndSettle();
    expect(find.textContaining('Siap 0 dari target 1'), findsOneWidget);
    expect(api.audit.first['aksi'], 'simpan_perangkat_cadangan');
  });

  testWidgets('kesesuaian grading di beranda: < 90% ditandai, nama pengumpul untuk pelatihan ulang', (t) async {
    final api = ApiDemo()..cekGrading.addAll([for (var i = 0; i < 10; i++) ('Pak Lukas Tuasikal', i < 8)]);
    await buka(t, api: api);
    await masuk(t, '081200000003');
    expect(
      find.textContaining('Kesesuaian grading (30 hari): 80,0% dari 10 karung dicek · target ≥ 90% · pelatihan ulang: Pak Lukas Tuasikal'),
      findsOneWidget,
    );
  });

  testWidgets('batch di web: daftar & filter, rincian tersamar, label QR dicetak, ekspor tercatat', (t) async {
    final api = ApiDemo();
    await buka(t, api: api);
    await masuk(t, '081200000002');
    await buka_(t, 'Batch');
    expect(find.text('BX7K2M9QRA'), findsOneWidget);
    expect(find.text('BDRAF23456'), findsOneWidget);
    expect(find.text('Dikirim · selisih 4,0%'), findsOneWidget);
    expect(find.textContaining('Penolakan mutu oleh pembeli (90 hari): 8,3% dari 1 batch'), findsOneWidget);
    expect(find.textContaining('Alasan terbanyak: Kadar air 70% · Benda asing 30%'), findsOneWidget);
    expect(find.text('Tolak 8,3%'), findsOneWidget);
    await t.tap(find.byKey(const Key('filterBatch_draf')));
    await t.pumpAndSettle();
    expect(find.text('BX7K2M9QRA'), findsNothing);
    await t.tap(find.byKey(const Key('filterBatch_semua')));
    await t.pumpAndSettle();

    await ketuk(t, 'rinciBatch_BX7K2M9QRA');
    expect(find.byKey(const Key('dialogRinciBatch')), findsOneWidget);
    expect(find.text('Maria T******'), findsOneWidget);
    expect(find.text('Maria Tuhumury'), findsNothing);
    await t.tap(find.text('Tutup'));
    await t.pumpAndSettle();

    await ketuk(t, 'labelBatch_BX7K2M9QRA');
    expect(t.widget<QrImageView>(find.byKey(const Key('qrBatch'))), isNotNull);
    final cetak0 = jumlahCetak;
    await t.tap(find.byKey(const Key('cetakLabel')));
    expect(jumlahCetak, cetak0 + 1);
    await t.tap(find.text('Tutup'));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const Key('ekspor_batch')));
    await t.pumpAndSettle();
    expect(unduhanTerakhir!.$1, startsWith('batch-'));
    expect([api.audit.first['aksi'], api.audit.first['objek'], api.audit.first['izin']], ['ekspor_csv', 'batch', 'batch.baca']);
  });

  testWidgets('data bulanan (P15): biaya & cakupan, survei per kecamatan, sampel telusur acak, kunci + koreksi beralasan', (t) async {
    final api = ApiDemo();
    await buka(t, api: api);
    await masuk(t, '081200000001');
    await buka_(t, 'Data bulanan');
    final lalu = DateTime(DateTime.now().year, DateTime.now().month - 1);
    final p = '${lalu.year}-${lalu.month.toString().padLeft(2, '0')}-01';
    // Batch demo dikirim "kemarin" -> pindahkan ke bulan lalu supaya bisa diambil sampel.
    api.batch.first['tanggal_kirim'] = p.replaceFirst('-01', '-15');

    await t.enterText(find.byKey(const Key('biaya_cloud')), '4000000');
    await t.enterText(find.byKey(const Key('biaya_sms')), '150000');
    await t.enterText(find.byKey(const Key('transaksiLuar')), '0');
    await ketuk(t, 'simpanBulanan');
    expect(find.textContaining('Biaya total Rp4.150.000'), findsOneWidget);
    expect(api.bulanan[p]!['biaya'], {'cloud': 4000000, 'sms': 150000});

    await ketuk(t, 'isiSurvei_1');
    await t.enterText(find.byKey(const Key('sampelSurvei')), '40');
    await t.enterText(find.byKey(const Key('pahamSurvei')), '41');
    await t.enterText(find.byKey(const Key('pelaksanaSurvei')), 'Pendamping Pemda Malteng');
    await t.tap(find.byKey(const Key('simpanSurvei')));
    await t.pumpAndSettle();
    expect(find.textContaining('Isi jumlah sampel'), findsOneWidget);
    await t.enterText(find.byKey(const Key('pahamSurvei')), '30');
    await t.tap(find.byKey(const Key('simpanSurvei')));
    await t.pumpAndSettle();
    expect(find.textContaining('30 dari 40 petani paham dasar harga (75,0%)'), findsOneWidget);

    await ketuk(t, 'ambilSampel');
    expect(find.textContaining('Dicek 0 dari 1 batch'), findsOneWidget);
    expect(find.text('BX7K2M9QRA'), findsOneWidget);

    await ketuk(t, 'ubahDasar_biaya_per_transaksi_rp');
    await t.enterText(find.byKey(const Key('nilaiDasar')), '1000000');
    await t.enterText(find.byKey(const Key('alasan')), 'angka awal disepakati');
    await t.tap(find.byKey(const Key('simpanDasar')));
    await t.pumpAndSettle();
    expect(api.dasar['biaya_per_transaksi_rp']!['nilai'], 1000000);
    expect(api.audit.first['aksi'], 'simpan_mov_dasar');

    // Kunci: dialog konsekuensi + alasan; setelah itu isian terkunci, koreksi beralasan.
    await ketuk(t, 'kunciBulanan');
    expect(find.textContaining('uji telusur baru 0 dari 1 batch'), findsOneWidget);
    await t.enterText(find.byKey(const Key('alasan')), 'tutup buku bulanan');
    await t.tap(find.byKey(const Key('alasanOk')));
    await t.pumpAndSettle();
    expect(api.bulanan[p]!['terkunci'], true);
    expect(find.byKey(const Key('isiSurvei_1')), findsNothing);
    expect(find.byKey(const Key('ambilSampel')), findsNothing);
    expect(t.widget<TextField>(find.byKey(const Key('biaya_cloud'))).enabled, false);
    await ketuk(t, 'koreksiBulanan');
    await t.enterText(find.byKey(const Key('biaya_cloud')), '3500000');
    await ketuk(t, 'simpanBulanan');
    await t.enterText(find.byKey(const Key('alasan')), 'tagihan cloud direvisi');
    await t.tap(find.byKey(const Key('alasanOk')));
    await t.pumpAndSettle();
    expect(find.textContaining('Biaya total Rp3.650.000'), findsOneWidget);
    expect([api.audit.first['aksi'], api.audit.first['alasan']], ['koreksi_data_bulanan', 'tagihan cloud direvisi']);

    await ketuk(t, 'ekspor_data_bulanan');
    expect(unduhanTerakhir!.$1, startsWith('data-bulanan-'));
  });

  testWidgets('data bulanan: pendamping hanya mengisi survei kecamatannya, pengurus hanya membaca', (t) async {
    final api = ApiDemo();
    await buka(t, api: api);
    await masuk(t, '081200000004');
    await buka_(t, 'Data bulanan');
    expect(find.byKey(const Key('isiSurvei_1')), findsOneWidget);
    expect(find.byKey(const Key('isiSurvei_2')), findsNothing);
    expect(find.byKey(const Key('biaya_cloud')), findsNothing);
    expect(find.byKey(const Key('kunciBulanan')), findsNothing);
  });

  testWidgets('dasbor MOV (F14): 7 indikator bulan lalu dengan target 3 & 6 bulan, sumber rekonsiliasi, tren & CSV', (t) async {
    final api = ApiDemo();
    await buka(t, api: api);
    final lalu = DateTime(DateTime.now().year, DateTime.now().month - 1);
    final p = '${lalu.year}-${lalu.month.toString().padLeft(2, '0')}-01';
    api.batch.first['tanggal_kirim'] = p.replaceFirst('-01', '-15');
    api.bulanan[p] = {
      'biaya': {'cloud': 4000000},
      'transaksi_luar_sistem': 2,
    };
    await masuk(t, '081200000003');
    await buka_(t, 'Dasbor MOV');
    expect(find.text('Belum dikunci · angka bisa berubah'), findsOneWidget);
    String nilai(String k) => (t.widget(find.byKey(Key('nilai_$k'))) as Text).data!;
    expect(nilai('selisih_stok_persen'), '4,2%');
    expect(nilai('hari_bayar'), '6,5 hari');
    expect(nilai('penolakan_persen'), '8,3%');
    expect(nilai('cakupan_persen'), '0%');
    expect(nilai('telusur_persen'), '-');
    Finder di(String k, String teks) => find.descendant(of: find.byKey(Key('mov_$k')), matching: find.textContaining(teks));
    expect(di('selisih_stok_persen', 'Target 6 bulan tercapai'), findsOneWidget);
    expect(di('hari_bayar', 'Target 3 bulan tercapai'), findsOneWidget);
    expect(di('cakupan_persen', 'Belum mencapai target'), findsOneWidget);
    expect(di('telusur_persen', 'Belum ada data'), findsOneWidget);
    expect(di('selisih_stok_persen', 'Target 3 bln ≤ 8% · 6 bln ≤ 5%'), findsOneWidget);
    expect(di('selisih_stok_persen', 'Awal 12%'), findsOneWidget);
    expect(di('selisih_stok_persen', 'Dari 2 opname ditandatangani keuangan · cocokkan di menu Stok & opname'), findsOneWidget);
    expect(di('penolakan_persen', 'Penyebab: kadar air 0,7 kg · benda asing 0,3 kg'), findsOneWidget);
    expect(di('paham_harga_persen', 'Target 3 bln - · 6 bln ≥ 75%'), findsOneWidget);
    expect(find.textContaining(': 3 dari 7 indikator mencapai target 3 bulan, 2 sudah mencapai target 6 bulan, 1 belum, 3 belum ada data.'), findsOneWidget);

    unduhanTerakhir = null;
    await ketuk(t, 'ekspor_dasbor_mov');
    final (nama, isi) = unduhanTerakhir!;
    expect(nama, startsWith('dasbor-mov-'));
    expect(isi, contains('Selisih stok;%;'));
    expect(isi, contains(';4.2;12;8;5'));
    expect(api.audit.first['aksi'], 'ekspor_csv');
  });

  testWidgets('portal eksportir (P6): telusur batch dari login & tautan ?batch=, asal sampai desa & lahan tanpa nama lengkap', (t) async {
    final api = ApiDemo();
    await buka(t, api: api);
    await t.ensureVisible(find.byKey(const Key('bukaPortalEksportir')));
    await t.tap(find.byKey(const Key('bukaPortalEksportir')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('kodeTelusurBatch')), 'ZZZZZZZZZZ');
    await t.tap(find.byKey(const Key('tombolTelusurBatch')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('batchTidakDitemukan')), findsOneWidget);
    // Batch draf tidak bisa ditelusuri.
    await t.enterText(find.byKey(const Key('kodeTelusurBatch')), 'BDRAF23456');
    await t.tap(find.byKey(const Key('tombolTelusurBatch')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('batchTidakDitemukan')), findsOneWidget);
    await t.enterText(find.byKey(const Key('kodeTelusurBatch')), 'nrb1:bx7k2m9qra');
    await t.tap(find.byKey(const Key('tombolTelusurBatch')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('hasilTelusurBatch')), findsOneWidget);
    expect(find.textContaining('Cengkeh kelas A · 12 kg'), findsOneWidget);
    expect(find.text('Semua asal tercatat sampai lahan'), findsOneWidget);
    expect(find.text('M**** T**** · Desa Hila'), findsOneWidget);
    expect(find.textContaining('12,5 kg dari 1 transaksi · lahan 1,5 ha'), findsOneWidget);
    expect(find.textContaining('Tuhumury'), findsNothing);
    expect(find.textContaining('+62'), findsNothing);

    // Tautan langsung ?batch=KODE membuka portal dan langsung menelusuri.
    await t.pumpWidget(AplikasiWeb(sesi: SesiWeb(ApiDemo(), pakaiPengatur: false), modeDemo: true, batchAwal: 'BX7K2M9QRA'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('hasilTelusurBatch')), findsOneWidget);
  });

  testWidgets('katalog pembeli: dari login, tautan ?katalog, dan portal eksportir; isi katalog & nilai unik; tampilan HP', (t) async {
    await buka(t);
    await t.ensureVisible(find.byKey(const Key('bukaKatalog')));
    await t.tap(find.byKey(const Key('bukaKatalog')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('katalogPembuka')), findsOneWidget);
    expect(find.byKey(const Key('produk_cengkeh')), findsOneWidget);
    expect(find.byKey(const Key('produk_pala')), findsOneWidget);
    expect(find.text('Kelas A'), findsNWidgets(2));
    for (final n in nilaiUnik) {
      expect(find.text(n.$2), findsOneWidget);
    }
    // Tidak menampilkan harga atau stok.
    expect(find.textContaining('Rp'), findsNothing);
    // Dari katalog ke telusur batch, lalu kembali ke katalog dari portal eksportir.
    await t.ensureVisible(find.byKey(const Key('katalogKeTelusur')));
    await t.tap(find.byKey(const Key('katalogKeTelusur')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('kodeTelusurBatch')), findsOneWidget);
    await t.tap(find.byKey(const Key('eksportirKeKatalog')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('katalogPembuka')), findsOneWidget);

    // Tautan langsung ?katalog, layar HP sempit tanpa luapan.
    t.view.physicalSize = const Size(375, 800);
    await t.pumpWidget(AplikasiWeb(sesi: SesiWeb(ApiDemo(), pakaiPengatur: false), modeDemo: true, katalog: true));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('katalogPembuka')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('bukti penawaran: pembeli membalas (kontak wajib cocok), admin mengonfirmasi sepakat', (t) async {
    final api = ApiDemo();
    final r =
        await api.rpc('kirim_permintaan', {
              'p_perusahaan': 'PT Uji',
              'p_negara': 'Belanda',
              'p_kontak': 'beli@uji.test',
              'p_komoditas': 'cengkeh',
              'p_kelas': 'A',
              'p_jumlah_kg': 1000,
              'p_bulan_kirim': '2027-02-01',
            })
            as Map;
    final pp = api.permintaan.first;
    pp
      ..['status'] = 'penawaran'
      ..['harga_per_kg'] = 95000
      ..['berlaku_sampai'] = '2099-01-01'
      ..['ditawarkan_pada'] = '2026-12-15T09:00:00';
    t.view.physicalSize = const Size(1440, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(AplikasiWeb(sesi: SesiWeb(api, pakaiPengatur: false), modeDemo: true, katalog: true));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('kodePenawaran')), '${r['kode']}');
    await t.ensureVisible(find.byKey(const Key('cekPenawaran')));
    await t.tap(find.byKey(const Key('cekPenawaran')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('rincianPenawaran')), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('balas_terima')));
    await t.tap(find.byKey(const Key('balas_terima')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('bpKontak')), 'orang@lain.test');
    await t.tap(find.byKey(const Key('bpKirim')));
    await t.pumpAndSettle();
    expect(find.text('Kontak tidak cocok dengan yang diisi saat meminta penawaran.'), findsOneWidget);
    await t.enterText(find.byKey(const Key('bpKontak')), ' BELI@uji.test ');
    await t.tap(find.byKey(const Key('bpKirim')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('balasanPembeli')), findsOneWidget);
    expect(find.text('Diterima pembeli, menunggu konfirmasi'), findsOneWidget);
    expect(find.byKey(const Key('balas_terima')), findsNothing);
    expect(pp['status'], 'diterima');
  });

  testWidgets('nego: harga yang diminta pembeli tampil di dialog admin dan tetap tampil setelah revisi', (t) async {
    final api = ApiDemo();
    final s = await buka(t, api: api);
    final r =
        await api.rpc('kirim_permintaan', {
              'p_perusahaan': 'PT Nego',
              'p_negara': 'Jepang',
              'p_kontak': '0812-0000-9999',
              'p_komoditas': 'pala',
              'p_kelas': 'B',
              'p_jumlah_kg': 500,
              'p_bulan_kirim': '2027-03-01',
            })
            as Map;
    api.permintaan.first
      ..['status'] = 'penawaran'
      ..['harga_per_kg'] = 120000
      ..['berlaku_sampai'] = '2099-01-01'
      ..['ditawarkan_pada'] = '2026-12-15T09:00:00';
    await api.rpc('balas_penawaran', {
      'p_kode': r['kode'],
      'p_kontak': '081200009999',
      'p_balasan': 'nego',
      'p_catatan': 'Mohon 110 ribu',
      'p_harga_diminta_per_kg': 110000,
    });
    await masuk(t, '081200000001');
    await buka_(t, 'Permintaan pembeli');
    expect(find.textContaining('MINTA NEGO Rp110.000/kg'), findsOneWidget);
    await t.tap(find.byKey(Key('tindak_${r['kode']}')));
    await t.pumpAndSettle();
    expect(find.textContaining('Pembeli MINTA NEGO: Rp110.000 per kg'), findsOneWidget);
    await t.tap(find.byKey(const Key('tpPakaiHargaPembeli')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tpSimpan')));
    await t.pumpAndSettle();
    expect(find.textContaining('Nego sebelumnya: Rp110.000/kg'), findsOneWidget);
    final c = await s.api.rpc('cek_permintaan', {'p_kode': r['kode']}) as Map;
    expect([c['status'], (c['penawaran'] as Map)['harga_per_kg'], (c['nego_sebelumnya'] as Map)['harga_diminta_per_kg']], ['penawaran', 110000, 110000]);
  });

  testWidgets('uji pemulihan cadangan: admin mencatat dari tempelan JSON, catatan wajib bila gagal, status & jatuh tempo', (t) async {
    final api = ApiDemo();
    final s = await buka(t, api: api);
    await masuk(t, '081200000001');
    await buka_(t, 'Uji pemulihan');
    expect(find.text('Belum pernah ada uji pemulihan yang lulus.'), findsOneWidget);
    final kemarin = DateTime.now().subtract(const Duration(days: 1)).toUtc().toIso8601String();
    final hari = DateTime.now().toIso8601String().substring(0, 10);

    // Gagal tanpa catatan ditolak.
    await ketuk(t, 'catatUjiPulih');
    await t.enterText(
      find.byKey(const Key('tempelHasilPulih')),
      '{"waktu_cadangan":"$kemarin","tanggal_uji":"$hari","berkas":"nusarempah-uji.dump","ukuran_mb":48.2,'
      '"sha256":"${'ab' * 32}","durasi_menit":95,"jumlah_tabel":61,"jumlah_baris":15230,"baris_cocok":true,"berhasil":false,"catatan":""}',
    );
    await t.tap(find.byKey(const Key('isiDariJson')));
    await t.pumpAndSettle();
    expect((t.widget(find.byKey(const Key('pulih_berkas'))) as TextField).controller!.text, 'nusarempah-uji.dump');
    await t.tap(find.byKey(const Key('simpanUjiPulih')));
    await t.pumpAndSettle();
    expect(find.textContaining('Tulis catatan (minimal 5 huruf)'), findsOneWidget);
    await t.enterText(find.byKey(const Key('pulih_catatan')), 'pg_restore galat peran');
    await t.tap(find.byKey(const Key('simpanUjiPulih')));
    await t.pumpAndSettle();
    expect(find.text('Gagal'), findsOneWidget);
    expect(find.text('Belum pernah ada uji pemulihan yang lulus.'), findsOneWidget);

    // Ulang dan lulus.
    await ketuk(t, 'catatUjiPulih');
    await t.enterText(find.byKey(const Key('pulih_waktu_cadangan')), kemarin);
    await t.enterText(find.byKey(const Key('pulih_tanggal_uji')), hari);
    await t.enterText(find.byKey(const Key('pulih_berkas')), 'nusarempah-uji.dump');
    await t.enterText(find.byKey(const Key('pulih_ukuran_mb')), '48,2');
    await t.enterText(find.byKey(const Key('pulih_sha256')), 'AB' * 32);
    await t.enterText(find.byKey(const Key('pulih_durasi_menit')), '95');
    await t.enterText(find.byKey(const Key('pulih_jumlah_tabel')), '61');
    await t.enterText(find.byKey(const Key('pulih_jumlah_baris')), '15230');
    await t.tap(find.byKey(const Key('simpanUjiPulih')));
    await t.pumpAndSettle();
    expect(find.text('Lulus'), findsOneWidget);
    expect(find.textContaining('pulih 95 menit'), findsOneWidget);
    expect(find.textContaining('Durasi pulih basis data dalam batas RTO 8 jam. Uji berikutnya paling lambat'), findsOneWidget);
    expect(api.ujiPulih.last['sha256'], 'ab' * 32);
    expect(api.audit.first['aksi'], 'catat_uji_pulih');

    // Pengurus hanya membaca.
    await s.keluar();
    await t.pumpAndSettle();
    await masuk(t, '081200000003');
    await buka_(t, 'Uji pemulihan');
    expect(find.byKey(const Key('catatUjiPulih')), findsNothing);
    expect(find.text('Lulus'), findsOneWidget);
  });

  testWidgets('alamat portal: admin mengisi parameter (dirapikan, tervalidasi); label web memakai alamat web sendiri', (t) async {
    final api = ApiDemo();
    await buka(t, api: api);
    await masuk(t, '081200000001');
    await buka_(t, 'Parameter');
    expect((t.widget(find.byKey(const Key('nilaiParameter_alamat_portal'))) as Text).data, '(belum diisi)');
    await t.ensureVisible(find.byKey(const Key('ubahParameter_alamat_portal')));
    await t.tap(find.byKey(const Key('ubahParameter_alamat_portal')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('nilaiBaru')), 'nusarempah.id');
    await t.enterText(find.byKey(const Key('alasanParameter')), 'web sudah dipasang');
    await t.tap(find.byKey(const Key('simpanParameter')));
    await t.pumpAndSettle();
    expect(find.text('Nilai tidak sah: periksa format dan batasnya.'), findsOneWidget);
    await t.enterText(find.byKey(const Key('nilaiBaru')), 'https://nusarempah.id/');
    await t.tap(find.byKey(const Key('simpanParameter')));
    await t.pumpAndSettle();
    expect(api.parameter['alamat_portal'], 'https://nusarempah.id');
    expect((t.widget(find.byKey(const Key('nilaiParameter_alamat_portal'))) as Text).data, 'https://nusarempah.id');

    expect(tautanPortalWeb('ABCD234567', Uri.parse('https://nusarempah.id/')), 'https://nusarempah.id/?batch=ABCD234567');
    expect(tautanPortalWeb('ABCD234567', Uri.parse('https://kop.example.org/nr/index.html?eksportir')), 'https://kop.example.org/nr/?batch=ABCD234567');
    expect(tautanPortalWeb('ABCD234567', Uri.parse('file:///uji')), isNull);
  });
}
