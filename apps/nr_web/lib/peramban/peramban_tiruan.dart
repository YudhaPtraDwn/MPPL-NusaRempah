import 'dart:typed_data';

/// Untuk uji: berkas yang "dipilih" berikutnya, dan jumlah panggilan cetak.
Uint8List? berkasUji;
int jumlahCetak = 0;

Future<Uint8List?> pilihGambar() async {
  final b = berkasUji;
  berkasUji = null;
  return b;
}

void cetakHalaman() => jumlahCetak++;

/// Untuk uji: berkas teks yang "dipilih" berikutnya, dan berkas yang terakhir "diunduh".
String? teksUji;
(String, String)? unduhanTerakhir;

Future<String?> pilihBerkasTeks() async {
  final t = teksUji;
  teksUji = null;
  return t;
}

void unduhTeks(String nama, String isi) => unduhanTerakhir = (nama, isi);
