import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nr_app/state/data_lapangan.dart';
import 'package:nr_app/state/app_state.dart';
import 'package:nr_app/ui/aplikasi.dart';
import 'package:nr_app/ui/nota_kertas.dart';
import 'package:nr_app/ui/struk.dart';
import 'package:nr_core/nr_core.dart';

import 'pembantu.dart';

Future<void> ketikPin(WidgetTester t, String pin) async {
  for (final d in pin.split('')) {
    await t.tap(find.byKey(Key('pin_$d')));
    await t.pump();
  }
  // PBKDF2 & DB berjalan di future nyata.
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await t.pumpAndSettle();
}

Future<AppState> buka(WidgetTester t, Rakitan r) async {
  // Ukuran layar HP sungguhan (1080x2400, seperti emulator Pixel 7).
  t.view.physicalSize = const Size(1080, 2400);
  t.view.devicePixelRatio = 2.625;
  addTearDown(t.view.reset);
  final s = r.buatState();
  await t.pumpWidget(AplikasiNusaRempah(state: s, modeDemo: true));
  await t.runAsync(s.mulai);
  await t.pumpAndSettle();
  return s;
}

Future<void> aktivasi(WidgetTester t, String kode) async {
  await t.enterText(find.byKey(const Key('kode')), kode);
  await t.tap(find.byKey(const Key('aktifkan')));
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await t.pumpAndSettle();
}

List<String> labelMenu(WidgetTester t) => t.widgetList<NavigationDestination>(find.byType(NavigationDestination)).map((d) => d.label).toList();

void main() {
  testWidgets('pengumpul: aktivasi, buat PIN, menu Beranda · Pembelian · Akun', (t) async {
    final r = Rakitan();
    await buka(t, r);
    expect(find.text('Aktifkan HP ini'), findsOneWidget);
    expect(find.textContaining('MODE DEMO'), findsOneWidget);

    await aktivasi(t, 'DEMO-AGEN');
    expect(find.text('Buat PIN 6 angka'), findsOneWidget);

    await ketikPin(t, '111111');
    expect(find.byKey(const Key('pesanPin')), findsOneWidget);
    await ketikPin(t, '483920');
    expect(find.text('Ulangi PIN'), findsOneWidget);
    await ketikPin(t, '483920');

    expect(labelMenu(t), ['Beranda', 'Pembelian', 'Akun']);
    expect(find.text('Halo, Pak Lukas Tuasikal'), findsOneWidget);
    await t.scrollUntilVisible(find.textContaining('0,5%'), 200);
    expect(find.textContaining('0,5%'), findsOneWidget);
    expect(find.byKey(const Key('catat')), findsOneWidget);

    await t.tap(find.text('Pembelian'));
    await t.pumpAndSettle();
    await t.tap(find.text('Bayar & fee'));
    await t.pumpAndSettle();
    expect(find.text('Tidak ada uang tunai yang harus diserahkan'), findsOneWidget);
  });

  testWidgets('gudang: menu Beranda · Gudang · Akun; gudang+mutu: menu gabungan tanpa ganti peran', (t) async {
    final r = Rakitan();
    await buka(t, r);
    await aktivasi(t, 'DEMO-GDNG');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');
    expect(labelMenu(t), ['Beranda', 'Gudang', 'Akun']);
    expect(find.text('Saldo awal gudang belum dicatat'), findsOneWidget);

    final r2 = Rakitan();
    await buka(t, r2);
    await aktivasi(t, 'DEMO-GDMT');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');
    expect(labelMenu(t), ['Beranda', 'Gudang', 'Mutu', 'Akun']);
    expect(find.textContaining('Petugas gudang · Petugas mutu'), findsOneWidget);
  });

  testWidgets('nota kertas: gudang input nota (foto wajib, kode struk untuk ditulis di nota), cocokkan nota uji paralel', (t) async {
    ambilFotoNota = () async => Uint8List.fromList([1, 2, 3]);
    final r = Rakitan();
    r.backend.aturParameter('akhir_nota_kertas', '2028-01-31');
    // Pengumpul mencatat transaksi bernomor nota (uji paralel).
    final ra = Rakitan(backend: r.backend, jam: r.jam);
    final ag = ra.buatState();
    await t.runAsync(() async {
      await ag.mulai();
      await ag.aktivasi('DEMO-AGEN');
      await ag.simpanPin('483920');
      await ag.sinkron();
      final id = await ag.data.daftarPetani(nama: 'Maria Tuhumury', desa: 'Hila', lahan: [(Komoditas.cengkeh, 1)]);
      await ag.data.catatTransaksi(
        petani: ag.data.cariPetani(id)!,
        komoditas: Komoditas.cengkeh,
        kelas: Kelas.a,
        alasan: const [],
        beratGram: 4000,
        harga: ag.data.hargaBerlaku(Komoditas.cengkeh, ag.sekarang())!,
        noNota: 'C-1',
      );
      await ag.sinkron();
    });

    final s = await buka(t, r);
    await aktivasi(t, 'DEMO-GDNG');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');
    expect(find.text('1 transaksi menunggu dicocokkan dengan nota kertas'), findsOneWidget);
    await t.tap(find.text('Gudang'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tabNotaKertas')));
    await t.pumpAndSettle();
    expect(find.textContaining('nota kertas diterima sampai 31 Jan 2028'), findsOneWidget);
    await t.tap(find.byKey(const Key('cocok_C-1')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cocok_C-1')), findsNothing);

    await t.tap(find.byKey(const Key('inputNota')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('cariPetaniNota')), 'mar');
    await t.pumpAndSettle();
    await t.tap(find.text('Maria Tuhumury · Hila').last);
    await t.pumpAndSettle();
    // Nomor yang sudah dipakai di transaksi aplikasi ditolak sebelum disimpan.
    await t.enterText(find.byKey(const Key('noNota')), 'c-1');
    await t.tap(find.byKey(const Key('kelasNota_B')));
    await t.enterText(find.byKey(const Key('beratNota')), '20');
    await t.pumpAndSettle();
    expect(find.text('Rp2.000.000'), findsOneWidget, reason: 'perkiraan dari harga tanggal nota');
    await t.tap(find.byKey(const Key('simpanNota')));
    await t.pumpAndSettle();
    expect(find.textContaining('sudah tercatat untuk pengumpul'), findsOneWidget);
    await t.enterText(find.byKey(const Key('noNota')), 'A-12');
    await t.tap(find.byKey(const Key('simpanNota')));
    await t.pumpAndSettle();
    expect(find.text('Foto nota wajib.'), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('fotoNota')));
    await t.tap(find.byKey(const Key('fotoNota')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('simpanNota')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    final kode = t.widget<SelectableText>(find.byKey(const Key('kodeNotaBaru'))).data!;
    await t.tap(find.text('Selesai'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(s.data.notaKertas.single.kodeStruk, kode);
    expect(find.byKey(const Key('nota_A-12')), findsOneWidget);
    expect(r.backend.notaKertas.values.single['no_nota'], 'A-12');
  });

  testWidgets('catat pembelian: pilih petani, kelas, berat -> struk dengan QR & total', (t) async {
    final r = Rakitan();
    final s = await buka(t, r);
    await aktivasi(t, 'DEMO-AGEN');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');
    await t.runAsync(() => s.data.daftarPetani(nama: 'Maria Tuhumury', desa: 'Hila', lahan: [(Komoditas.cengkeh, 1)]));
    await t.runAsync(s.sinkron);
    await t.pumpAndSettle();
    expect(s.data.harga, isNotEmpty);

    await t.tap(find.byKey(const Key('catat')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('pilihPetani')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('pilih_Maria Tuhumury')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('kelas_B · Rp100.000')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('berat')), '12,5');
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.byKey(const Key('simpanTransaksi')),
      150,
      scrollable: find.descendant(of: find.byKey(const Key('formCatat')), matching: find.byType(Scrollable)).first,
    );
    await t.ensureVisible(find.byKey(const Key('simpanTransaksi')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('simpanTransaksi')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('galatCatat')), findsOneWidget, reason: 'kelas B wajib alasan');
    await t.scrollUntilVisible(
      find.byKey(const Key('alasan_kadar_air')),
      150,
      scrollable: find.descendant(of: find.byKey(const Key('formCatat')), matching: find.byType(Scrollable)).first,
    );
    await t.tap(find.byKey(const Key('alasan_kadar_air')));
    await t.pumpAndSettle();
    expect(find.text('Rp1.250.000'), findsOneWidget);
    await t.scrollUntilVisible(
      find.byKey(const Key('simpanTransaksi')),
      150,
      scrollable: find.descendant(of: find.byKey(const Key('formCatat')), matching: find.byType(Scrollable)).first,
    );
    await t.tap(find.byKey(const Key('simpanTransaksi')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('struk')), findsOneWidget);
    expect(find.text('Rp1.250.000'), findsOneWidget);
    expect(find.text('Struk pembelian'), findsOneWidget);
  });

  testWidgets('slip: Beranda mengingatkan slip belum dikirim; kirim lewat WhatsApp tercatat', (t) async {
    final dibuka = <Uri>[];
    bukaTautan = (u) async {
      dibuka.add(u);
      return true;
    };
    addTearDown(() => bukaTautan = (u) async => false);
    final r = Rakitan();
    final s = await buka(t, r);
    await aktivasi(t, 'DEMO-AGEN');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');
    late TransaksiV trx;
    await t.runAsync(() async {
      await s.sinkron();
      final id = await s.data.daftarPetani(nama: 'Maria Tuhumury', desa: 'Hila', noHp: '081277778888', lahan: [(Komoditas.cengkeh, 1.0)]);
      trx = await s.data.catatTransaksi(
        petani: s.data.cariPetani(id)!,
        komoditas: Komoditas.cengkeh,
        kelas: Kelas.a,
        alasan: const [],
        beratGram: 5000,
        harga: s.data.hargaBerlaku(Komoditas.cengkeh, s.sekarang())!,
      );
      await s.sinkron();
    });
    await t.pumpAndSettle();
    expect(find.text('1 slip transaksi'), findsOneWidget);
    await t.tap(find.byKey(const Key('bukaSlip')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('kirimSlip_${trx.kodeStruk}')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(dibuka.single.toString(), startsWith('https://wa.me/6281277778888?text='));
    expect(Uri.decodeComponent(dibuka.single.query), contains('struk ${trx.kodeStruk}'));
    expect(find.text('Semua slip 30 hari terakhir sudah dikirim.'), findsOneWidget);
    expect(s.data.slipTransaksi(trx.id), 1);
  });

  testWidgets('tab Bayar & fee: serahkan uang tunai ke petani, status bayar di riwayat', (t) async {
    final r = Rakitan();
    final s = await buka(t, r);
    await aktivasi(t, 'DEMO-AGEN');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');
    await t.runAsync(() async {
      await s.sinkron();
      final id = await s.data.daftarPetani(nama: 'Maria Tuhumury', desa: 'Hila', lahan: [(Komoditas.cengkeh, 1.0)]);
      final trx = await s.data.catatTransaksi(
        petani: s.data.cariPetani(id)!,
        komoditas: Komoditas.cengkeh,
        kelas: Kelas.a,
        alasan: const [],
        beratGram: 5000,
        harga: s.data.hargaBerlaku(Komoditas.cengkeh, s.sekarang())!,
      );
      await s.sinkron();
      r.backend.jadwalkanTunai([trx.id]);
      await s.sinkron();
    });
    await t.pumpAndSettle();
    await t.tap(find.text('Pembelian'));
    await t.pumpAndSettle();
    expect(find.text('Dijadwalkan (tunai)'), findsOneWidget);
    await t.tap(find.text('Bayar & fee'));
    await t.pumpAndSettle();
    expect(find.textContaining('Maria Tuhumury · Rp550.000'), findsOneWidget);
    await t.tap(find.byKey(const Key('serahkan_NRDEMO12')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('konfirmasiYa')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(find.textContaining('Sudah diserahkan'), findsWidgets);
    expect(r.backend.bayar.values.single['status'], 'dibayar');
    await t.scrollUntilVisible(
      find.byKey(const Key('kartuFee')),
      200,
      scrollable: find.descendant(of: find.byKey(const Key('tabBayar')), matching: find.byType(Scrollable)).first,
    );
    expect(find.textContaining('Menyusul'), findsOneWidget);
  });

  testWidgets('harga & panduan mutu bisa dibuka dari Beranda dan dari form catat', (t) async {
    final r = Rakitan();
    final s = await buka(t, r);
    await aktivasi(t, 'DEMO-AGEN');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');
    await t.runAsync(s.sinkron);
    await t.pumpAndSettle();
    expect(s.data.panduan, hasLength(6));

    await t.scrollUntilVisible(find.byKey(const Key('bukaHargaPanduan')), 200);
    await t.tap(find.byKey(const Key('bukaHargaPanduan')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('kartuHarga')), findsOneWidget);
    expect(find.text('Rp110.000/kg'), findsOneWidget);
    await t.scrollUntilVisible(find.byKey(const Key('panduan_C')), 200);
    expect(find.textContaining('Masih lembap'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();

    // Dari form catat: langsung ke komoditas yang sedang dipilih.
    await t.scrollUntilVisible(find.byKey(const Key('catat')), -200);
    await t.tap(find.byKey(const Key('catat')));
    await t.pumpAndSettle();
    await t.tap(find.text('Pala'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('bukaPanduan')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const Key('panduan_C')), 200);
    expect(find.textContaining('Biji kecil'), findsOneWidget);
  });

  testWidgets('catat pembelian tanpa petani: daftar petani langsung dari layar pilih petani, lalu otomatis terpilih', (t) async {
    final r = Rakitan();
    final s = await buka(t, r);
    await aktivasi(t, 'DEMO-AGEN');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');
    await t.runAsync(s.sinkron);
    await t.pumpAndSettle();

    await t.tap(find.byKey(const Key('catat')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('pilihPetani')));
    await t.pumpAndSettle();
    expect(find.text('Belum ada petani binaan'), findsOneWidget);
    await t.tap(find.byKey(const Key('daftarDariPilih')));
    await t.pumpAndSettle();
    expect(find.text('Daftar petani baru'), findsOneWidget);
    await t.enterText(find.byKey(const Key('namaPetani')), 'Yohanes Latuheru');
    await t.enterText(find.byKey(const Key('desaPetani')), 'Kaitetu');
    await t.enterText(find.byKey(const Key('luasKebun')), '0,8');
    await t.ensureVisible(find.byKey(const Key('setuju')));
    await t.tap(find.byKey(const Key('setuju')));
    await t.ensureVisible(find.byKey(const Key('simpanPetani')));
    await t.tap(find.byKey(const Key('simpanPetani')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();

    expect(find.text('Catat pembelian'), findsOneWidget, reason: 'kembali ke form catat');
    expect(find.descendant(of: find.byKey(const Key('pilihPetani')), matching: find.text('Yohanes Latuheru')), findsOneWidget);
  });

  testWidgets('mode latihan: spanduk & judul LATIHAN', (t) async {
    final r = Rakitan();
    final s = await buka(t, r);
    await aktivasi(t, 'DEMO-AGEN');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');
    await t.tap(find.text('Akun'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('modeLatihan')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await t.pumpAndSettle();
    expect(s.latihan, isTrue);
    expect(find.byKey(const Key('spandukLatihan')), findsOneWidget);
    expect(find.text('Akun · LATIHAN'), findsOneWidget);
  });

  testWidgets('akun web ditolak dengan pesan yang jelas', (t) async {
    final r = Rakitan();
    await buka(t, r);
    await aktivasi(t, 'DEMO-UANG');
    expect(find.textContaining('web koperasi'), findsOneWidget);
  });

  testWidgets('salah PIN menampilkan sisa percobaan lalu terkunci', (t) async {
    final r = Rakitan();
    var s = await buka(t, r);
    await aktivasi(t, 'DEMO-AGEN');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');
    expect(s.fase, Fase.utama);

    await t.tap(find.byKey(const Key('kunci')));
    await t.pumpAndSettle();
    expect(find.text('Masukkan PIN'), findsOneWidget);
    await ketikPin(t, '000001');
    expect(find.textContaining('Sisa 4 kali'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await ketikPin(t, '000001');
    }
    expect(find.text('Aplikasi terkunci'), findsOneWidget);
    expect(find.textContaining('Data di HP ini tetap aman'), findsOneWidget);
  });

  testWidgets('akun nonaktif: spanduk tampil; HP dicabut: kembali ke aktivasi dengan pesan', (t) async {
    final r = Rakitan();
    final s = await buka(t, r);
    await aktivasi(t, 'DEMO-AGEN');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');

    r.backend.nonaktifkanAkun();
    await t.runAsync(s.sinkron);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('spandukNonaktif')), findsOneWidget);

    r.backend.cabutPerangkat();
    await t.runAsync(s.sinkron);
    await t.pumpAndSettle();
    expect(find.text('Aktifkan HP ini'), findsOneWidget);
    expect(find.textContaining('sudah dihapus'), findsOneWidget);
  });

  testWidgets('mutu: cek ulang kelas karung secara buta (F7), alasan wajib B/C, kesesuaian dihitung', (t) async {
    final r = Rakitan();
    final ra = Rakitan(backend: r.backend, jam: r.jam);
    final ag = ra.buatState();
    late List<TransaksiV> trx;
    await t.runAsync(() async {
      await ag.mulai();
      await ag.aktivasi('DEMO-AGEN');
      await ag.simpanPin('483920');
      await ag.sinkron();
      final id = await ag.data.daftarPetani(nama: 'Maria Tuhumury', desa: 'Hila', lahan: [(Komoditas.cengkeh, 1)]);
      trx = [
        for (final k in [Kelas.a, Kelas.a])
          await ag.data.catatTransaksi(
            petani: ag.data.cariPetani(id)!,
            komoditas: Komoditas.cengkeh,
            kelas: k,
            alasan: const [],
            beratGram: 3000,
            harga: ag.data.hargaBerlaku(Komoditas.cengkeh, ag.sekarang())!,
          ),
      ];
      await ag.sinkron();
    });

    final s = await buka(t, r);
    await aktivasi(t, 'DEMO-GDMT');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');
    expect(find.textContaining('Belum ada cek 30 hari ini'), findsOneWidget);
    await t.tap(find.byKey(const Key('tugasCekGrading')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('layarMutu')), findsOneWidget);

    Future<void> cek(String kode, String kelas, {String? alasan}) async {
      await t.tap(find.byKey(const Key('cekGrading')));
      await t.pumpAndSettle();
      expect(find.textContaining('Kelas dari pengumpul baru tampil'), findsOneWidget);
      await t.enterText(find.byKey(const Key('kodeStrukCek')), kode);
      await t.tap(find.byKey(Key('kelasCek_$kelas')));
      await t.pumpAndSettle();
      if (alasan != null) {
        await t.tap(find.byKey(const Key('simpanCek')));
        await t.pumpAndSettle();
        expect(find.text('Kelas B/C wajib disertai alasan mutu.'), findsOneWidget);
        await t.tap(find.byKey(Key('alasanCek_$alasan')));
        await t.pumpAndSettle();
      }
      await t.tap(find.byKey(const Key('simpanCek')));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await t.pumpAndSettle();
    }

    // Kode salah ditolak di HP.
    await t.tap(find.byKey(const Key('cekGrading')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('kodeStrukCek')), 'ABC');
    await t.tap(find.byKey(const Key('simpanCek')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('galatCek')), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();

    await cek(trx[0].kodeStruk, 'A');
    await cek('nrs1:${trx[1].kodeStruk.toLowerCase()}', 'C', alasan: 'benda_asing');
    expect(find.text('Struk ${trx[0].kodeStruk} · pengumpul A → cek A'), findsOneWidget);
    expect(find.text('Struk ${trx[1].kodeStruk} · pengumpul A → cek C'), findsOneWidget);
    expect(find.textContaining('Kesesuaian grading 30 hari: 50% dari 2 karung'), findsOneWidget);
    expect(r.backend.cekGrading.map((c) => c['cocok']), [true, false]);

    // Karung yang sudah dicek tidak bisa dicek lagi.
    await t.tap(find.byKey(const Key('cekGrading')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('kodeStrukCek')), trx[0].kodeStruk);
    await t.tap(find.byKey(const Key('kelasCek_A')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('simpanCek')));
    await t.pumpAndSettle();
    expect(find.text('Karung dengan struk ini sudah dicek.'), findsOneWidget);
    expect(s.data.cekGrading, hasLength(2));
  });

  testWidgets('batch (F11, F12): susun dari transaksi diterima, label QR, ubah, batal, kirim -> terkunci & stok berkurang', (t) async {
    final r = Rakitan();
    final ra = Rakitan(backend: r.backend, jam: r.jam);
    final ag = ra.buatState();
    late List<TransaksiV> trx;
    await t.runAsync(() async {
      await ag.mulai();
      await ag.aktivasi('DEMO-AGEN');
      await ag.simpanPin('483920');
      await ag.sinkron();
      final id = await ag.data.daftarPetani(nama: 'Maria Tuhumury', desa: 'Hila', lahan: [(Komoditas.cengkeh, 1)]);
      trx = [
        for (final (k, g) in [(Kelas.a, 4000), (Kelas.a, 6000), (Kelas.b, 5000)])
          await ag.data.catatTransaksi(
            petani: ag.data.cariPetani(id)!,
            komoditas: Komoditas.cengkeh,
            kelas: k,
            alasan: k == Kelas.a ? const [] : const [AlasanMutu.kadarAir],
            beratGram: g,
            harga: ag.data.hargaBerlaku(Komoditas.cengkeh, ag.sekarang())!,
          ),
      ];
      await ag.sinkron();
    });

    final s = await buka(t, r);
    await aktivasi(t, 'DEMO-GDNG');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');
    // Terima semua kiriman (timbang ulang) per kelas.
    await t.runAsync(() async {
      final d = s.data;
      for (final k in [Kelas.a, Kelas.b]) {
        final l = d.trxGudang.where((x) => x.kelas == k).toList();
        await d.catatPenerimaan(trx: l, beratTimbangGram: l.fold(0, (a, x) => a + x.beratGram), p: s.parameter);
      }
      await s.sinkron();
    });
    await t.pumpAndSettle();
    await t.tap(find.text('Gudang'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('tabBatch')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tabBatch')));
    await t.pumpAndSettle();
    expect(s.data.siapBatch, hasLength(3));
    expect(find.textContaining('Cengkeh A · 2 transaksi'), findsOneWidget);

    // Susun batch kelas A (satu transaksi dulu), langsung tampil label QR.
    await t.tap(find.byKey(const Key('susunBatch')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('simpanBatch')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('galatBatch')), findsOneWidget);
    await t.tap(find.byKey(const Key('jenisBatch_Cengkeh A')));
    await t.pumpAndSettle();
    expect(find.byKey(Key('pilih_${trx[2].kodeStruk}')), findsNothing, reason: 'kelas B tidak boleh dicampur');
    await t.tap(find.byKey(Key('pilih_${trx[0].kodeStruk}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('simpanBatch')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('labelBatch')), findsOneWidget);
    final b = s.data.batch.single;
    expect(b.isiQr, 'NRB1:${b.kode}');
    expect(find.text(b.kode), findsOneWidget);
    expect(find.text('1 transaksi · tercatat 4 kg'), findsOneWidget);
    expect(find.byKey(const Key('tautanPortal')), findsNothing, reason: 'alamat portal belum diisi admin');
    await t.pageBack();
    await t.pumpAndSettle();
    s.parameter = Parameter.dariMap({'alamat_portal': 'https://nusarempah.id/'});
    await t.tap(find.byKey(Key('label_${b.kode}')));
    await t.pumpAndSettle();
    expect(find.text('https://nusarempah.id/?batch=${b.kode}'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();

    // Ubah: tambah transaksi kedua.
    await t.tap(find.byKey(Key('ubah_${b.kode}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('pilihSemua')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('simpanBatch')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(find.text('2 transaksi · tercatat 10 kg'), findsOneWidget);
    expect(r.backend.batch[b.id]!['transaksi_ids'], hasLength(2));
    expect(find.textContaining('Cengkeh A'), findsWidgets);
    expect(find.textContaining('Siap dibatch: Cengkeh B · 1 transaksi'), findsOneWidget);

    // Kirim: berat melebihi stok ditolak di HP; lalu kirim -> terkunci.
    await t.tap(find.byKey(Key('kirim_${b.kode}')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('tujuanKirim')), 'PT Rempah Ekspor Ambon');
    await t.enterText(find.byKey(const Key('angkutanKirim')), 'Truk DE 1234 AB');
    await t.enterText(find.byKey(const Key('beratKirim')), '50');
    await t.tap(find.byKey(const Key('simpanKirim')));
    await t.pumpAndSettle();
    expect(find.textContaining('hanya 10 kg'), findsOneWidget);
    await t.enterText(find.byKey(const Key('beratKirim')), '9,5');
    await t.tap(find.byKey(const Key('simpanKirim')));
    await t.pumpAndSettle();
    expect(find.textContaining('Selisih dengan berat tercatat 5,0%'), findsOneWidget);
    await t.tap(find.byKey(const Key('yakinKirim')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(find.textContaining('ke PT Rempah Ekspor Ambon · Truk DE 1234 AB · timbang 9,5 kg'), findsOneWidget);
    expect(find.byKey(Key('ubah_${b.kode}')), findsNothing);
    expect(find.byKey(Key('kirim_${b.kode}')), findsNothing);
    expect(s.data.stokGram(Komoditas.cengkeh, Kelas.a), 500);
    expect(r.backend.batch[b.id]!['status'], 'dikirim');

    // Batch kelas B lalu dibatalkan -> transaksinya siap lagi.
    late BatchV b2;
    await t.runAsync(() async {
      b2 = await s.data.simpanBatch(komoditas: Komoditas.cengkeh, kelas: Kelas.b, transaksiIds: [trx[2].id]);
      await s.sinkron();
    });
    await t.pumpAndSettle();
    expect(find.textContaining('Belum ada transaksi yang siap dibatch'), findsOneWidget);
    await t.tap(find.byKey(Key('batal_${b2.kode}')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('alasanBatal')), 'salah susun karung');
    await t.tap(find.byKey(const Key('okBatal')));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(find.byKey(Key('batch_${b2.kode}')), findsNothing);
    expect(find.textContaining('Siap dibatch: Cengkeh B · 1 transaksi'), findsOneWidget);
    expect(r.backend.batch[b2.id]!['status'], 'batal');
  });

  testWidgets('penerimaan pembeli (F8): mutu catat per batch terkirim, alasan menjumlah, koreksi = entri baru', (t) async {
    final r = Rakitan();
    final ra = Rakitan(backend: r.backend, jam: r.jam);
    final ag = ra.buatState();
    await t.runAsync(() async {
      await ag.mulai();
      await ag.aktivasi('DEMO-AGEN');
      await ag.simpanPin('483920');
      await ag.sinkron();
      final id = await ag.data.daftarPetani(nama: 'Maria Tuhumury', desa: 'Hila', lahan: [(Komoditas.cengkeh, 1)]);
      await ag.data.catatTransaksi(
        petani: ag.data.cariPetani(id)!,
        komoditas: Komoditas.cengkeh,
        kelas: Kelas.a,
        alasan: const [],
        beratGram: 10000,
        harga: ag.data.hargaBerlaku(Komoditas.cengkeh, ag.sekarang())!,
      );
      await ag.sinkron();
    });

    final s = await buka(t, r);
    await aktivasi(t, 'DEMO-GDMT');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');
    late BatchV b;
    await t.runAsync(() async {
      final d = s.data;
      await d.catatPenerimaan(trx: d.trxGudang, beratTimbangGram: 10000, p: s.parameter);
      await s.sinkron();
      b = await d.simpanBatch(komoditas: Komoditas.cengkeh, kelas: Kelas.a, transaksiIds: [for (final x in d.siapBatch) x.id]);
      await d.kirimBatch(b, tujuan: 'PT Rempah Ekspor Ambon', angkutan: 'Truk DE 1234 AB', tanggal: s.sekarang(), beratGram: 10000);
      await s.sinkron();
    });
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tugasCekGrading')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(Key('terima_${b.kode}')), 200, scrollable: find.byType(Scrollable).last);
    expect(find.textContaining('1 belum dicatat'), findsOneWidget);
    await t.tap(find.byKey(Key('terima_${b.kode}')));
    await t.pumpAndSettle();

    Future<void> isi(String k, String v) async {
      await t.enterText(find.byKey(Key(k)), v);
      await t.pump();
    }

    Future<void> simpan() async {
      await t.scrollUntilVisible(find.byKey(const Key('simpanPembeli')), 200, scrollable: find.byType(Scrollable).last);
      await t.tap(find.byKey(const Key('simpanPembeli')));
    }

    // Salah ketik (gram) tertangkap; alasan harus menjumlah ke turun + tolak.
    await isi('diterimaPembeli', '8500');
    await simpan();
    await t.pumpAndSettle();
    expect(find.textContaining('terlalu jauh dari berat kirim'), findsOneWidget);
    await isi('diterimaPembeli', '8,5');
    await isi('turunKelas', '1');
    await isi('ditolakPembeli', '0,5');
    await isi('alasanKg_kadar_air', '1');
    await simpan();
    await t.pumpAndSettle();
    expect(find.textContaining('Rincian alasan (1 kg) harus sama'), findsOneWidget);
    await isi('alasanKg_benda_asing', '0,5');
    await simpan();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(find.textContaining('Diterima 8,5 kg · turun kelas 1 kg · ditolak 0,5 kg (15,0%)'), findsOneWidget);
    expect(find.textContaining('Alasan: Kadar air 1 kg, Benda asing 0,5 kg'), findsOneWidget);
    expect(r.backend.penerimaanPembeli[b.id]!['alasan'], {'kadar_air': 1000, 'benda_asing': 500});

    // Koreksi: form terisi data lama, wajib alasan koreksi, entri baru menggantikan.
    await t.tap(find.byKey(Key('terima_${b.kode}')));
    await t.pumpAndSettle();
    expect(find.text('Koreksi penerimaan ${b.kode}'), findsOneWidget);
    expect(t.widget<TextField>(find.byKey(const Key('diterimaPembeli'))).controller!.text, '8,5');
    await isi('diterimaPembeli', '9,5');
    await isi('turunKelas', '');
    await isi('alasanKg_kadar_air', '');
    await simpan();
    await t.pumpAndSettle();
    expect(find.textContaining('Isi alasan koreksi'), findsOneWidget);
    await t.scrollUntilVisible(find.byKey(const Key('alasanKoreksiPembeli')), 200, scrollable: find.byType(Scrollable).last);
    await isi('alasanKoreksiPembeli', 'surat revisi pembeli');
    await simpan();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(find.textContaining('Diterima 9,5 kg · turun kelas 0 kg · ditolak 0,5 kg (5,0%) · dikoreksi'), findsOneWidget);
    expect(r.backend.penerimaanPembeli[b.id]!['alasan_koreksi'], 'surat revisi pembeli');
  });

  testWidgets('uji telusur (P15): mutu menelusuri batch sampel sampai petani & lahan, catatan wajib bila gagal', (t) async {
    final r = Rakitan();
    final ra = Rakitan(backend: r.backend, jam: r.jam);
    final ag = ra.buatState();
    await t.runAsync(() async {
      await ag.mulai();
      await ag.aktivasi('DEMO-AGEN');
      await ag.simpanPin('483920');
      await ag.sinkron();
      final id = await ag.data.daftarPetani(nama: 'Maria Tuhumury', desa: 'Hila', lahan: [(Komoditas.cengkeh, 1.5)]);
      await ag.data.catatTransaksi(
        petani: ag.data.cariPetani(id)!,
        komoditas: Komoditas.cengkeh,
        kelas: Kelas.a,
        alasan: const [],
        beratGram: 10000,
        harga: ag.data.hargaBerlaku(Komoditas.cengkeh, ag.sekarang())!,
      );
      await ag.sinkron();
    });

    final s = await buka(t, r);
    await aktivasi(t, 'DEMO-GDMT');
    await ketikPin(t, '483920');
    await ketikPin(t, '483920');
    late BatchV b;
    await t.runAsync(() async {
      final d = s.data;
      await d.catatPenerimaan(trx: d.trxGudang, beratTimbangGram: 10000, p: s.parameter);
      await s.sinkron();
      b = await d.simpanBatch(komoditas: Komoditas.cengkeh, kelas: Kelas.a, transaksiIds: [for (final x in d.siapBatch) x.id]);
      await d.kirimBatch(b, tujuan: 'PT Rempah Ekspor Ambon', angkutan: 'Truk DE 1234 AB', tanggal: s.sekarang(), beratGram: 10000);
      await s.sinkron();
      r.backend.ambilSampelTelusur('2027-12-01');
      await s.sinkron();
    });
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tugasCekGrading')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(Key('telusur_${b.kode}')), 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('Desember 2027 · dicek 0 dari 1 · tertelusur 0'), findsOneWidget);
    await t.ensureVisible(find.byKey(Key('telusur_${b.kode}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('telusur_${b.kode}')));
    await t.pumpAndSettle();
    expect(find.textContaining('Data sistem lengkap'), findsOneWidget);
    expect(find.textContaining('Petani M**** T**** (P1-'), findsOneWidget);
    expect(find.textContaining('Lahan cengkeh 1,5 ha'), findsOneWidget);

    Future<void> simpan() async {
      await t.scrollUntilVisible(find.byKey(const Key('simpanTelusur')), 200, scrollable: find.byType(Scrollable).last);
      await t.tap(find.byKey(const Key('simpanTelusur')));
      await t.pumpAndSettle();
    }

    await simpan();
    expect(find.textContaining('Pilih hasil'), findsOneWidget);
    await t.tap(find.byKey(const Key('hasilTelusur_Tidak tertelusur')));
    await t.pumpAndSettle();
    await simpan();
    expect(find.textContaining('Tulis mengapa tidak tertelusur'), findsOneWidget);
    await t.enterText(find.byKey(const Key('catatanTelusur')), 'petani tidak dikenal di desa');
    await simpan();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(find.text('Desember 2027 · dicek 1 dari 1 · tertelusur 0'), findsOneWidget);
    expect(find.textContaining('petani tidak dikenal di desa'), findsOneWidget);
    expect([r.backend.ujiTelusur.single['tertelusur'], r.backend.ujiTelusur.single['catatan']], [false, 'petani tidak dikenal di desa']);

    // Diperbaiki setelah dicek ulang: boleh diulang sampai periode dikunci.
    await t.ensureVisible(find.byKey(Key('telusur_${b.kode}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('telusur_${b.kode}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('hasilTelusur_Tertelusur sampai petani & lahan')));
    await t.pumpAndSettle();
    await simpan();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(find.text('Desember 2027 · dicek 1 dari 1 · tertelusur 1'), findsOneWidget);
    expect(r.backend.ujiTelusur.single['tertelusur'], true);
  });
}
