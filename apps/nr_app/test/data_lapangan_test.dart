import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nr_app/data/backend_demo.dart';
import 'package:nr_app/state/app_state.dart';
import 'package:nr_app/state/data_lapangan.dart';
import 'package:nr_app/ui/struk.dart';
import 'package:nr_core/nr_core.dart';

import 'pembantu.dart';

Future<AppState> siap(Rakitan r, {String kode = 'DEMO-AGEN', String? hp}) async {
  final s = r.buatState();
  await s.mulai();
  await s.aktivasi(kode, noHp: hp);
  expect(s.galat, isNull);
  expect(await s.simpanPin('483920'), isNull);
  await s.sinkron();
  return s;
}

Future<PetaniV> petaniBaru(AppState s, [String nama = 'Yosef Latumahina']) async {
  final id = await s.data.daftarPetani(nama: nama, desa: 'Hila', noHp: '081233334444', lahan: [(Komoditas.cengkeh, 1.5)]);
  return s.data.cariPetani(id)!;
}

Future<TransaksiV> beli(AppState s, PetaniV p, int gram, {Kelas kelas = Kelas.a}) => s.data.catatTransaksi(
  petani: p,
  komoditas: Komoditas.cengkeh,
  kelas: kelas,
  alasan: kelas == Kelas.a ? const [] : const [AlasanMutu.kadarAir],
  beratGram: gram,
  harga: s.data.hargaBerlaku(Komoditas.cengkeh, s.sekarang())!,
);

void main() {
  test('multi-peran: gudang+mutu satu akun, menu = gabungan izin', () async {
    final r = Rakitan();
    final s = await siap(r, kode: 'DEMO-GDMT');
    expect(s.peranSemua, [Peran.gudang, Peran.mutu]);
    expect(s.punya(Izin.stokKelola), isTrue);
    expect(s.punya(Izin.penerimaanCatat), isTrue);
    expect(s.punya(Izin.transaksiCatat), isFalse);
  });

  test('kode jarak jauh (WhatsApp) wajib nomor HP terdaftar', () async {
    final r = Rakitan();
    final s = r.buatState();
    await s.mulai();
    await s.aktivasi('WAJJ-AGEN', noHp: '081299999999');
    expect(s.galat, contains('nomor HP tidak cocok'));
    await s.aktivasi('WAJJ-AGEN');
    expect(s.galat, isNotNull);
    await s.aktivasi('WAJJ-AGEN', noHp: '0812 0000 0011');
    expect(s.galat, isNull);
    expect(s.fase, Fase.buatPin);
  });

  test('QR aktivasi "NR1:<kode>" diterima', () async {
    final r = Rakitan();
    final s = r.buatState();
    await s.mulai();
    await s.aktivasi('NR1:DEMO-AGEN');
    expect(s.fase, Fase.buatPin);
  });

  test('offline: petani & pembelian tersimpan di antrean, sinkron mengirim, struk tetap lengkap', () async {
    final r = Rakitan();
    final s = await siap(r);
    expect(s.data.harga, isNotEmpty, reason: 'harga tertarik saat aktivasi');
    r.backend.online = false;
    final p = await petaniBaru(s);
    expect(p.status, StatusKirim.tertunda);
    final t = await beli(s, p, 12500);
    expect([t.hargaPerKg, t.total, t.status], [110000, 1375000, StatusKirim.tertunda]);
    expect(kodeStrukSah(t.kodeStruk), isTrue);
    expect(s.data.tertunda, 2);
    expect(await s.sinkron(), contains('Tidak ada sinyal'));
    expect(s.data.tertunda, 2, reason: 'tetap aman di HP');

    r.backend.online = true;
    expect(await s.sinkron(), isNull);
    expect(s.data.tertunda, 0);
    expect(r.backend.transaksi, hasLength(1));
    final t2 = s.data.cariTransaksi(t.id)!;
    expect([t2.status, t2.hargaPerKg, t2.total, t2.petaniNama], [StatusKirim.terkirim, 110000, 1375000, 'Yosef Latumahina']);
    expect(s.data.cariPetani(p.id)!.kode, startsWith('P1-'));
    expect(r.backend.tertundaDilaporkan, 2, reason: 'monitor sinkron menerima jumlah tertunda');
  });

  test('struk: pertama asli, berikutnya SALINAN dan jumlahnya dicatat ke server', () async {
    final r = Rakitan();
    final s = await siap(r);
    final t = await beli(s, await petaniBaru(s), 5000);
    expect(await s.data.catatCetak(t.id), 1);
    expect(await s.data.catatCetak(t.id), 2);
    await s.sinkron();
    expect(r.backend.jumlahCetakUlang, 1);
  });

  test('item ditolak server tampil di "Perlu perhatian" dan bisa dibuang; item lain tetap diterima', () async {
    final r = Rakitan();
    final s = await siap(r);
    r.backend.online = false;
    final p = await petaniBaru(s);
    final t = await beli(s, p, 2000);
    r.backend.harga.first['harga_a'] = 120000; // harga di server berubah -> total tidak cocok
    r.backend.online = true;
    await s.sinkron();
    expect(s.data.cariPetani(p.id)!.status, StatusKirim.terkirim);
    expect(s.data.cariTransaksi(t.id)!.status, StatusKirim.ditolak);
    expect(s.data.ditolak.single.pesan, contains('Total tidak sesuai'));
    await s.data.buangDitolak(s.data.ditolak.single.idKlien);
    expect(s.data.ditolak, isEmpty);
    expect(s.data.cariTransaksi(t.id), isNull);
  });

  test('koreksi berat wajib foto; disetujui admin -> berat & total berlaku berubah; satu menunggu per transaksi', () async {
    final r = Rakitan();
    final s = await siap(r);
    final t = await beli(s, await petaniBaru(s), 12500);
    await s.sinkron();
    await s.data.ajukanKoreksi(transaksiId: t.id, jenis: JenisKoreksi.berat, nilaiBaru: {'berat_gram': 12000}, keterangan: 'salah baca timbangan');
    await s.sinkron();
    expect(s.data.ditolak.single.pesan, contains('Foto bukti'));
    await s.data.buangDitolak(s.data.ditolak.single.idKlien);
    await s.data.ajukanKoreksi(
      transaksiId: t.id,
      jenis: JenisKoreksi.berat,
      nilaiBaru: {'berat_gram': 12000},
      keterangan: 'salah baca timbangan',
      fotoBase64: base64Encode([1, 2, 3]),
    );
    await s.sinkron();
    final k = s.data.koreksiMenunggu(t.id)!;
    r.backend.putuskanKoreksi(k.id, setuju: true);
    await s.sinkron();
    final t2 = s.data.cariTransaksi(t.id)!;
    expect([t2.beratGram, t2.total, t2.dikoreksi], [12000, 1320000, true]);
    expect(s.data.koreksi.single.status, 'disetujui');
  });

  test('gudang: timbang ulang kiriman, selisih > 3% ditandai, stok bertambah, keluar melebihi stok ditolak', () async {
    final r = Rakitan();
    final ag = await siap(r);
    final p = await petaniBaru(ag);
    await beli(ag, p, 12000);
    await beli(ag, p, 8000);
    await ag.sinkron();

    final rg = Rakitan(backend: r.backend, jam: r.jam);
    final g = await siap(rg, kode: 'DEMO-GDNG');
    expect(g.data.trxGudang, hasLength(2));
    final pen = await g.data.catatPenerimaan(trx: g.data.trxGudang, beratTimbangGram: 19000, p: g.parameter);
    expect(pen.perluPeriksa, isTrue, reason: '5% > 3%');
    expect(g.data.trxGudang, isEmpty);
    expect(g.data.stokGram(Komoditas.cengkeh, Kelas.a), 19000, reason: 'stok lokal langsung bertambah');
    await g.sinkron();
    expect(g.data.stokGram(Komoditas.cengkeh, Kelas.a), 19000);
    await g.data.catatKeluar(komoditas: Komoditas.cengkeh, kelas: Kelas.a, beratGram: 50000, tujuan: 'Pembeli Surabaya');
    await g.sinkron();
    expect(g.data.ditolak.single.pesan, contains('Stok tidak cukup'));
  });

  test('nota kertas (P11): gudang input offline, harga dari tanggal nota, nomor ganda dicegah, lewat tanggal akhir wajib pengecualian', () async {
    final r = Rakitan();
    r.backend.aturParameter('akhir_nota_kertas', '2028-01-31');
    final ag = await siap(r);
    final p = await petaniBaru(ag);
    // Uji paralel: pengumpul memberi nomor nota pada transaksi aplikasi.
    await ag.data.catatTransaksi(
      petani: p,
      komoditas: Komoditas.cengkeh,
      kelas: Kelas.a,
      alasan: const [],
      beratGram: 4000,
      harga: ag.data.hargaBerlaku(Komoditas.cengkeh, ag.sekarang())!,
      noNota: 'c-1',
    );
    await ag.sinkron();

    final rg = Rakitan(backend: r.backend, jam: r.jam);
    final g = await siap(rg, kode: 'DEMO-GDNG');
    final d = g.data;
    expect(d.notaKertasDitutup, isFalse);
    expect(d.pengumpulWilayah.single.nama, 'Pak Lukas Tuasikal');
    expect(d.perluCocok.single.noNota, 'C-1');
    expect(d.notaSudahDipakai(d.pengumpulWilayah.single.id, 'c-1'), isTrue, reason: 'nota uji paralel tidak boleh diinput ulang');

    // Tanpa sinyal: tersimpan di antrean, nomor langsung dianggap terpakai.
    r.backend.online = false;
    final tgl = r.jam.sekarang.subtract(const Duration(days: 3));
    final kode = await d.inputNotaKertas(
      pengumpul: d.pengumpulWilayah.single,
      petani: d.petani.single,
      komoditas: Komoditas.cengkeh,
      kelas: Kelas.b,
      beratGram: 20000,
      noNota: 'a-12',
      tanggalNota: tgl,
      fotoBase64: base64Encode([1, 2, 3]),
    );
    expect(kode, hasLength(10));
    expect(d.notaKertas.single.status, StatusKirim.tertunda);
    expect(d.notaKertas.single.total, isNull, reason: 'harga resmi dihitung server');
    expect(d.notaSudahDipakai(d.pengumpulWilayah.single.id, 'A-12'), isTrue);
    await d.cocokkanNota(d.perluCocok.single.id, cocok: true);
    expect(d.perluCocok, isEmpty);

    r.backend.online = true;
    await g.sinkron();
    expect(d.ditolak, isEmpty);
    final n = d.notaKertas.single;
    expect([n.status, n.noNota, n.total], [StatusKirim.terkirim, 'A-12', 2000000]);
    expect(r.backend.transaksi.values.where((t) => t['sumber'] == 'kertas').single['kode_struk'], kode);
    expect(r.backend.cocokNota, hasLength(1));
    expect(d.trxGudang.where((t) => t.kodeStruk == kode), hasLength(1), reason: 'barang nota kertas tetap ditimbang ulang');

    // Lewat tanggal akhir: server menolak tanpa nomor pengecualian.
    r.backend.aturParameter('akhir_nota_kertas', '2027-11-17');
    await g.sinkron();
    expect(d.notaKertasDitutup, isTrue);
    await d.inputNotaKertas(
      pengumpul: d.pengumpulWilayah.single,
      petani: d.petani.single,
      komoditas: Komoditas.cengkeh,
      kelas: Kelas.a,
      beratGram: 1000,
      noNota: 'A-13',
      tanggalNota: tgl,
      fotoBase64: base64Encode([1]),
    );
    await g.sinkron();
    expect(d.ditolak.single.pesan, contains('pengecualian tertulis'));
  });

  test('gudang: riwayat keluar-masuk tetap ada setelah terkirim; tertunda ditandai; jumlahnya = stok', () async {
    final r = Rakitan();
    final ag = await siap(r);
    final p = await petaniBaru(ag);
    await beli(ag, p, 12000);
    await ag.sinkron();
    final g = await siap(
      Rakitan(backend: r.backend, jam: r.jam),
      kode: 'DEMO-GDNG',
    );
    await g.data.catatPenerimaan(trx: g.data.trxGudang, beratTimbangGram: 12000, p: g.parameter);
    await g.sinkron();
    await g.data.catatKeluar(komoditas: Komoditas.cengkeh, kelas: Kelas.a, beratGram: 5000, tujuan: 'Pembeli Surabaya');
    expect(g.data.mutasi.first.status, StatusKirim.tertunda, reason: 'belum terkirim tetap tampil');
    await g.sinkron();
    expect([for (final m in g.data.mutasi) (m.jenis, m.gram, m.status)], [('keluar', -5000, StatusKirim.terkirim), ('masuk', 12000, StatusKirim.terkirim)]);
    expect(g.data.mutasi.first.keterangan, 'Ke Pembeli Surabaya');
    expect(g.data.mutasi.fold<int>(0, (a, m) => a + m.gram), g.data.stokGram(Komoditas.cengkeh, Kelas.a));
  });

  test('panduan mutu: terunduh saat sinkron, hanya yang berubah, tetap terbuka tanpa sinyal', () async {
    final jam = JamUji();
    final hitung = _BackendHitung(jam: jam.call);
    final r = Rakitan(jam: jam, backend: hitung);
    final s = await siap(r);
    expect(hitung.sejak.first, isNull, reason: 'unduhan pertama: semua');
    expect(hitung.sejak.skip(1), everyElement(DateTime.parse('2026-12-01T00:00:00Z')), reason: 'berikutnya hanya yang berubah');
    expect(s.data.panduan, hasLength(6));
    expect(s.data.panduanUntuk(Komoditas.cengkeh, Kelas.a)!.ciri, contains('Kering merata'));
    expect(s.data.panduanUntuk(Komoditas.cengkeh, Kelas.a)!.foto, isNull);

    // Admin mengunggah foto kelas B cengkeh: sinkron berikutnya hanya mengambil baris itu.
    final foto = [0xff, 0xd8, 0xff, 0xe0, 1, 2, 3];
    final b = r.backend.panduan.firstWhere((p) => p['komoditas'] == 'cengkeh' && p['kelas'] == 'B');
    b['foto'] = base64Encode(foto);
    b['diubah_pada'] = '2026-12-20T00:00:00Z';
    await s.sinkron();
    expect(hitung.sejak.last, DateTime.parse('2026-12-01T00:00:00Z'), reason: 'berikutnya hanya yang berubah');
    expect(s.data.panduanUntuk(Komoditas.cengkeh, Kelas.b)!.foto, foto);
    expect(s.data.panduan, hasLength(6));

    // Tanpa sinyal & aplikasi dibuka ulang: panduan tetap ada.
    r.backend.online = false;
    final s2 = r.buatState();
    await s2.mulai();
    expect(await s2.bukaPin('483920'), isTrue);
    expect(s2.data.panduanUntuk(Komoditas.cengkeh, Kelas.b)!.foto, foto);
  });

  test('gudang+mutu juga menerima panduan (dipakai saat timbang ulang)', () async {
    final r = Rakitan();
    final s = await siap(r, kode: 'DEMO-GDMT');
    expect(s.galat, isNull);
    expect(s.data.panduan, isNotEmpty);
  });

  test('bayar tunai lewat pengumpul: konfirmasi serah terima tanpa sinyal, lunas setelah sinkron; fee menyusul', () async {
    final r = Rakitan();
    final s = await siap(r);
    final p = await petaniBaru(s);
    final t = await beli(s, p, 10000);
    await s.sinkron();
    expect(s.data.statusBayar[t.id]!.label, 'Belum dibayar');
    expect(s.data.fee.nMenyusul, 1);
    expect(s.data.fee.menyusul, hitungFee(nilaiDiterima: t.total, basisPoin: 50));

    final id = r.backend.jadwalkanTunai([t.id]);
    await s.sinkron();
    expect(s.data.bayarTunai.single.jumlah, t.total);
    expect(s.data.statusBayar[t.id]!.status, 'dijadwalkan');

    r.backend.online = false;
    await s.data.serahkanTunai(id);
    expect(s.data.bayarTunai.single.kirim, StatusKirim.tertunda);
    expect(s.data.bayarTunai.single.sudahDiserahkan, isTrue);

    r.backend.online = true;
    await s.sinkron();
    expect(r.backend.bayar[id]!['status'], 'dibayar');
    expect(s.data.statusBayar[t.id]!.label, 'Lunas');
    expect(s.data.bayarTunai.single.status, 'dibayar');
  });

  test('slip WhatsApp tercatat (F10): belum terkirim → terkirim tanpa sinyal, tidak dihitung dua kali; slip koreksi; ringkasan bulanan', () async {
    final r = Rakitan();
    final s = await siap(r);
    final p = await petaniBaru(s);
    final t = await beli(s, p, 12500);
    await s.sinkron();
    expect(s.data.slipBelumDikirim.map((x) => x.id), [t.id]);

    r.backend.online = false;
    await s.data.catatSlip(transaksiId: t.id);
    expect(s.data.slipTransaksi(t.id), 1);
    expect(s.data.slipBelumDikirim, isEmpty);
    r.backend.online = true;
    await s.sinkron();
    expect(s.data.slipTransaksi(t.id), 1, reason: 'antrean terkirim + data server = satu kiriman');
    expect(r.backend.slipTercatat.single['transaksi_id'], t.id);

    // Koreksi disetujui -> slip koreksi menunggu dikirim.
    await s.data.ajukanKoreksi(
      transaksiId: t.id,
      jenis: JenisKoreksi.berat,
      nilaiBaru: {'berat_gram': 12000},
      keterangan: 'salah baca timbangan',
      fotoBase64: base64Encode([1, 2, 3]),
    );
    await s.sinkron();
    r.backend.putuskanKoreksi(s.data.koreksiMenunggu(t.id)!.id, setuju: true);
    await s.sinkron();
    final k = s.data.slipKoreksiBelum.single;
    await s.data.catatSlip(koreksiId: k.id);
    await s.sinkron();
    expect(s.data.slipKoreksiBelum, isEmpty);

    // Awal bulan berikutnya: ringkasan bulan lalu untuk petani itu.
    r.jam.maju(const Duration(days: 25));
    await s.sinkron();
    final rk = s.data.ringkasanBulanan.single;
    expect([rk.petani, rk.transaksi, rk.beratGram, rk.total, rk.terkirim], [p.nama, 1, 12000, 1320000, false]);
    await s.data.catatSlip(petaniId: rk.petaniId, bulan: rk.bulan);
    await s.sinkron();
    expect(s.data.ringkasanBulanan.single.terkirim, isTrue);
    expect(r.backend.slipTercatat.last['bulan'], '2027-12-01');
  });

  test('teks slip koreksi & ringkasan ≤ 160 karakter', () {
    final rk = RingkasanBulananV(
      petaniId: 'x',
      petani: 'Bapak Yohanis Latumahina Wattimena Pattinasarany',
      noHp: null,
      bulan: DateTime(2027, 11),
      transaksi: 12,
      beratGram: 1234500,
      total: 135795000,
      terbayar: 100000000,
      terkirim: false,
    );
    final teks = teksRingkasan(rk);
    expect(teks.length, lessThanOrEqualTo(160));
    expect(teks, contains('Nov 2027'));
    expect(teks, contains('sisa Rp35.795.000'));
  });

  test('saldo awal: sekali saat go-live', () async {
    final r = Rakitan();
    final g = await siap(r, kode: 'DEMO-GDNG');
    expect(g.data.saldoAwalAda, isFalse);
    await g.data.catatOpname(mode: 'saldo_awal', baris: [(Komoditas.cengkeh, Kelas.a, 250000, null)]);
    expect(g.data.saldoAwalAda, isTrue);
    await g.sinkron();
    expect(g.data.stokGram(Komoditas.cengkeh, Kelas.a), 250000);
  });

  test('akun nonaktif: data sebelum dinonaktifkan tetap terkirim, sesudahnya ditolak', () async {
    final r = Rakitan();
    final s = await siap(r);
    r.backend.online = false;
    final p = await petaniBaru(s);
    r.jam.maju(const Duration(minutes: 1));
    r.backend.nonaktifkanAkun();
    r.jam.maju(const Duration(minutes: 1));
    await beli(s, p, 1000);
    r.backend.online = true;
    expect(await s.sinkron(), contains('dinonaktifkan'));
    expect(s.sesi!.nonaktif, isTrue);
    expect(r.backend.petani, hasLength(1), reason: 'petani dicatat sebelum nonaktif');
    expect(r.backend.transaksi, isEmpty);
  });

  test('Ganti PIN butuh PIN lama', () async {
    final r = Rakitan();
    final s = await siap(r);
    expect(await s.gantiPin('000000', '583920'), 'PIN lama salah.');
    expect(await s.gantiPin('483920', '111111'), contains('terlalu mudah'));
    expect(await s.gantiPin('483920', '583920'), isNull);
    s.kunciSekarang();
    expect(await s.bukaPin('483920'), isFalse);
    expect(await s.bukaPin('583920'), isTrue);
  });

  test('Keluar dari HP ini: ditolak bila ada data tertunda; berhasil = data dihapus & HP dicabut', () async {
    final r = Rakitan();
    final s = await siap(r);
    r.backend.online = false;
    await petaniBaru(s);
    expect(await s.keluarDariHp(), contains('belum terkirim'));
    r.backend.online = true;
    await s.sinkron();
    expect(await s.keluarDariHp(), isNull);
    expect(s.fase, Fase.aktivasi);
    expect(await r.db.bacaSesi(), isNull);
    expect(await r.db.bacaAntrean(), isEmpty);
  });

  test('mode latihan: DB terpisah, tidak pernah tersinkron, data sungguhan tidak tersentuh', () async {
    final r = Rakitan();
    final s = await siap(r);
    await s.masukLatihan();
    expect(s.latihan, isTrue);
    expect(s.data.petani.map((p) => p.nama), contains('Petani Contoh Satu'));
    await beli(s, s.data.petani.first, 3000);
    expect(s.data.tertunda, 1);
    expect(await r.db.jumlahBelumTerkirim(), 0, reason: 'antrean sungguhan kosong');
    await s.sinkron();
    expect(r.backend.transaksi, isEmpty);
    await s.keluarLatihan();
    expect(s.latihan, isFalse);
    expect(s.data.transaksi, isEmpty);
  });
}

class _BackendHitung extends BackendDemo {
  _BackendHitung({required super.jam});
  final sejak = <DateTime?>[];

  @override
  Future<List<Map<String, dynamic>>> panduanMutu(DateTime? s) {
    sejak.add(s);
    return super.panduanMutu(s);
  }
}
