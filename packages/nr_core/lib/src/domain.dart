import 'aturan.dart';
import 'parameter.dart';

/// Master data lapangan (dokumen Bagian 5 & 9). Kode disimpan apa adanya di
/// basis data server dan lokal.
enum Komoditas {
  cengkeh('cengkeh', 'Cengkeh'),
  pala('pala', 'Pala');

  const Komoditas(this.kode, this.label);
  final String kode;
  final String label;

  static Komoditas dariKode(String k) => values.firstWhere((v) => v.kode == k, orElse: () => throw ArgumentError(k));
}

enum Kelas {
  a('A'),
  b('B'),
  c('C');

  const Kelas(this.kode);
  final String kode;

  /// Kelas B atau C wajib disertai alasan mutu dari kategori baku.
  bool get butuhAlasan => this != Kelas.a;

  static Kelas dariKode(String k) => values.firstWhere((v) => v.kode == k, orElse: () => throw ArgumentError(k));
}

enum AlasanMutu {
  kadarAir('kadar_air', 'Kadar air'),
  bendaAsing('benda_asing', 'Benda asing'),
  ukuran('ukuran', 'Ukuran'),
  lainnya('lainnya', 'Lainnya');

  const AlasanMutu(this.kode, this.label);
  final String kode;
  final String label;

  static AlasanMutu dariKode(String k) => values.firstWhere((v) => v.kode == k, orElse: () => throw ArgumentError(k));
}

enum JenisKoreksi {
  berat('berat', 'Berat'),
  kelas('kelas', 'Kelas mutu'),
  petani('petani', 'Petani'),
  lainnya('lainnya', 'Lainnya');

  const JenisKoreksi(this.kode, this.label);
  final String kode;
  final String label;

  /// Koreksi berat wajib foto bukti (dokumen Bagian 5, Koreksi).
  bool get wajibFoto => this == JenisKoreksi.berat;

  static JenisKoreksi dariKode(String k) => values.firstWhere((v) => v.kode == k, orElse: () => throw ArgumentError(k));
}

/// Alfabet kode struk/QR: tanpa huruf/angka mirip (I, O, 0, 1). Sama dengan kode aktivasi.
const abjadKode = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

/// Kode verifikasi struk: 10 simbol acak (50 bit), BUKAN data pribadi.
/// [acak] mengembalikan bilangan 0..255 (dari sumber acak kriptografis).
String buatKodeStruk(int Function() acak) => List.generate(10, (_) => abjadKode[acak() % abjadKode.length]).join();

bool kodeStrukSah(String k) => RegExp('^[$abjadKode]{10}\$').hasMatch(k);

/// Isi QR struk: awalan versi + kode. Tidak memuat nama, berat, atau harga.
String isiQrStruk(String kodeStruk) => 'NRS1:$kodeStruk';

/// Kode struk dari isi QR atau ketikan (sama dengan inti.kode_struk_bersih): buang awalan NRS1:, spasi/tanda baca, huruf besar.
String bersihkanKodeStruk(String s) => s.trim().replaceFirst(RegExp(r'^NRS1:', caseSensitive: false), '').replaceAll(RegExp('[^A-Za-z0-9]'), '').toUpperCase();

/// Validasi transaksi sebelum disimpan (sama dengan pemeriksaan server).
/// Mengembalikan kode galat atau null bila sah.
String? periksaTransaksi({
  required int beratGram,
  required Kelas kelas,
  required List<AlasanMutu> alasan,
  required int hargaPerKg,
  required Parameter p,
  required bool beratBesarDikonfirmasi,
}) {
  switch (periksaBerat(beratGram, p)) {
    case HasilBerat.tidakValid:
      return 'input_tidak_valid:berat';
    case HasilBerat.perluKonfirmasi:
      if (!beratBesarDikonfirmasi) return 'perlu_konfirmasi_berat';
    case HasilBerat.valid:
      break;
  }
  if (kelas.butuhAlasan && alasan.isEmpty) return 'input_tidak_valid:alasan_mutu';
  if (!kelas.butuhAlasan && alasan.isNotEmpty) return 'input_tidak_valid:alasan_mutu';
  if (hargaPerKg <= 0) return 'input_tidak_valid:harga';
  return null;
}

/// Harga acuan wajib A ≥ B ≥ C dan semuanya > 0 (dokumen Bagian 5, Harga acuan).
String? periksaTabelHarga({required int a, required int b, required int c}) {
  if (a <= 0 || b <= 0 || c <= 0) return 'input_tidak_valid:harga';
  if (!(a >= b && b >= c)) return 'input_tidak_valid:urutan_harga';
  return null;
}

/// Perubahan > 15% dari versi sebelumnya minta konfirmasi kedua (usulan).
/// Fee pengumpul (P2): basis poin × nilai berlaku, dihitung dari berat yang DITERIMA gudang
/// (berat timbang ulang, tidak lebih dari berat tercatat). Pembulatan ke rupiah terdekat;
/// sama persis dengan `inti.fee_transaksi` di server.
int feeTransaksi({required int totalRp, required int beratTercatatGram, required int beratTimbangGram, required int basisPoin}) {
  if (beratTercatatGram <= 0) return 0;
  final diterima = beratTimbangGram < beratTercatatGram ? beratTimbangGram : beratTercatatGram;
  final pembilang = totalRp * basisPoin * diterima;
  final penyebut = beratTercatatGram * 10000;
  return (pembilang * 2 + penyebut) ~/ (penyebut * 2);
}

bool perubahanHargaBesar({required int lama, required int baru}) => lama > 0 && (baru - lama).abs() * 100 > lama * 15;

/// Format rupiah tanpa desimal: 1234567 -> "Rp1.234.567".
String formatRupiah(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-Rp' : 'Rp');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return b.toString();
}

/// Format berat dari gram: 12500 -> "12,5 kg"; 12000 -> "12 kg".
String formatKg(int gram) {
  final kg = gram ~/ 1000;
  final sisa = gram.abs() % 1000;
  if (sisa == 0) return '$kg kg';
  var desimal = sisa.toString().padLeft(3, '0');
  while (desimal.endsWith('0')) {
    desimal = desimal.substring(0, desimal.length - 1);
  }
  return '${gram < 0 && kg == 0 ? '-' : ''}$kg,$desimal kg';
}

/// Membaca masukan berat "12,5" / "12.5" (kg) menjadi gram. Null bila tidak sah.
int? bacaKg(String teks) {
  final t = teks.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d{1,5}(\.\d{1,3})?$').hasMatch(t)) return null;
  final bagian = t.split('.');
  final kg = int.parse(bagian[0]);
  final g = bagian.length > 1 ? int.parse(bagian[1].padRight(3, '0')) : 0;
  return kg * 1000 + g;
}
