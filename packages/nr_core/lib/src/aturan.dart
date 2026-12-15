import 'parameter.dart';

/// Aturan bisnis murni (tanpa I/O) dari dokumen v3.1 Bagian 5.
/// Uang selalu rupiah bulat (int) dan berat selalu gram (int),
/// supaya tidak ada galat pembulatan pecahan desimal.

/// Pembagian bulat dengan pembulatan setengah ke atas, untuk bilangan non-negatif.
int _bagiBulat(int pembilang, int penyebut) => (pembilang + penyebut ~/ 2) ~/ penyebut;

/// Total bayar = berat × harga per kg, dibulatkan ke rupiah terdekat.
int hitungTotal({required int beratGram, required int hargaPerKg}) {
  if (beratGram <= 0) throw ArgumentError.value(beratGram, 'beratGram', 'harus > 0');
  if (hargaPerKg <= 0) throw ArgumentError.value(hargaPerKg, 'hargaPerKg', 'harus > 0');
  return _bagiBulat(beratGram * hargaPerKg, 1000);
}

/// Fee pengumpul dari nilai pembelian yang diterima gudang.
int hitungFee({required int nilaiDiterima, required int basisPoin}) {
  if (nilaiDiterima < 0) throw ArgumentError.value(nilaiDiterima, 'nilaiDiterima');
  return _bagiBulat(nilaiDiterima * basisPoin, 10000);
}

enum HasilBerat { valid, perluKonfirmasi, tidakValid }

/// Berat wajib > 0. Di atas batas (usulan 500 kg) boleh, tetapi minta konfirmasi ulang.
HasilBerat periksaBerat(int beratGram, Parameter p) {
  if (beratGram <= 0) return HasilBerat.tidakValid;
  if (beratGram > p.batasBeratKg * 1000) return HasilBerat.perluKonfirmasi;
  return HasilBerat.valid;
}

/// Selisih timbang ulang gudang terhadap berat tercatat, dalam persen (selalu positif).
double selisihTimbangPersen({required int tercatatGram, required int timbangUlangGram}) {
  if (tercatatGram <= 0) throw ArgumentError.value(tercatatGram, 'tercatatGram');
  return (tercatatGram - timbangUlangGram).abs() * 100 / tercatatGram;
}

/// Selisih di atas ambang ditandai untuk diperiksa dan menahan fee terkait.
bool perluPeriksaTimbang({required int tercatatGram, required int timbangUlangGram, required Parameter p}) =>
    selisihTimbangPersen(tercatatGram: tercatatGram, timbangUlangGram: timbangUlangGram) > p.ambangSelisihTimbangPersen;

/// "Hari ke-" pembayaran: hari kalender sejak diterima gudang (bukan 24 jam).
/// Kedua waktu harus dalam zona waktu lokal wilayah yang sama.
int hariKe({required DateTime diterima, required DateTime sekarang}) {
  final a = DateTime.utc(diterima.year, diterima.month, diterima.day);
  final b = DateTime.utc(sekarang.year, sekarang.month, sekarang.day);
  return b.difference(a).inDays;
}

/// Hari ke-4 ditandai mendekati batas ≤ 5 hari.
bool mendekatiBatasBayar(int hari) => hari >= 4;

enum StatusSinkron { normal, peringatan }

/// Peringatan mulai hari ke-N tanpa sinkron. Pencatatan TIDAK PERNAH dikunci
/// karena alasan sinkron selama akun aktif (dokumen v3.1, aturan sesi).
StatusSinkron statusSinkron({required DateTime? terakhir, required DateTime sekarang, required Parameter p}) {
  if (terakhir == null) return StatusSinkron.peringatan;
  return sekarang.difference(terakhir).inHours >= p.hariPeringatanSinkron * 24 ? StatusSinkron.peringatan : StatusSinkron.normal;
}

/// Jam perangkat dianggap mencurigakan bila berselisih lebih dari ambang
/// terhadap waktu server. Yang dibandingkan adalah jam perangkat SAAT KIRIM
/// (bukan waktu transaksi), karena transaksi offline wajar tiba berhari-hari
/// kemudian. Transaksi tidak ditolak, hanya ditandai untuk ditinjau.
bool jamPerangkatMencurigakan({required DateTime jamPerangkatSaatKirim, required DateTime waktuServer, required Parameter p}) =>
    waktuServer.difference(jamPerangkatSaatKirim).inMinutes.abs() > p.ambangSelisihJamMenit;

/// Versi harga dianggap kedaluwarsa bila transaksi terjadi lebih dari N hari
/// setelah masa berlakunya habis. Transaksi tetap sah dan ditandai.
bool hargaKedaluwarsa({required DateTime berlakuSampai, required DateTime waktuTransaksi, required Parameter p}) =>
    waktuTransaksi.difference(berlakuSampai).inHours > p.hariHargaKedaluwarsa * 24;

/// Perbandingan versi semver sederhana "a.b.c". Mengembalikan true bila [versi] < [minimum].
bool versiDiBawah(String versi, String minimum) {
  List<int> pecah(String v) => v.split('+').first.split('.').map((s) => int.tryParse(s) ?? 0).toList()..addAll(const [0, 0, 0]);
  final a = pecah(versi), b = pecah(minimum);
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] < b[i];
  }
  return false;
}
