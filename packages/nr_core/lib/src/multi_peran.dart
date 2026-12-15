import 'izin.dart';
import 'peran.dart';

/// Satu orang = satu akun yang boleh memegang beberapa peran (keputusan
/// Rilis 1). Menu adalah gabungan izin semua peran pada satu kanal; tidak ada
/// tombol ganti peran.
///
/// Pasangan peran yang dilarang karena pemisahan tugas (laporan Varian H):
/// orang yang mencatat tidak boleh sekaligus memeriksa catatannya sendiri.
const kombinasiPeranTerlarang = <(Peran, Peran, String)>[
  (Peran.pengumpul, Peran.gudang, 'Agen tidak boleh menimbang ulang barang yang ia beli sendiri'),
  (Peran.pengumpul, Peran.mutu, 'Agen tidak boleh menilai grade barangnya sendiri'),
  (Peran.keuangan, Peran.admin, 'Pembuat akun dan pengubah data tidak boleh juga membayar'),
];

/// Peran yang tidak terikat wilayah; selain ini wajib punya wilayah.
const peranTanpaWilayah = {Peran.admin, Peran.keuangan, Peran.pengurus};

/// Galat validasi susunan peran, atau null bila sah.
/// Kode sama dengan yang dikirim server: `input_tidak_valid:<alasan>`.
String? periksaSusunanPeran(Set<Peran> peran, {required bool punyaWilayah}) {
  if (peran.isEmpty) return 'input_tidak_valid:peran_kosong';
  for (final (a, b, _) in kombinasiPeranTerlarang) {
    if (peran.contains(a) && peran.contains(b)) return 'input_tidak_valid:kombinasi_peran';
  }
  if (!punyaWilayah && peran.any((p) => !peranTanpaWilayah.contains(p))) return 'input_tidak_valid:wilayah';
  return null;
}

/// Peran yang bekerja di kanal tertentu.
Set<Peran> peranDiKanal(Iterable<Peran> peran, Kanal kanal) => peran.where((p) => p.kanal == kanal).toSet();

/// Gabungan izin semua peran di satu kanal (izin web tidak terbawa ke HP).
Set<Izin> izinGabungan(Iterable<Peran> peran, Kanal kanal) => {for (final p in peranDiKanal(peran, kanal)) ...matriksIzin[p]!};

/// Peran pertama (urutan enum) yang memberi izin tersebut: dipakai untuk
/// menuliskan "sebagai apa" di jejak audit.
Peran? peranUntukIzin(Iterable<Peran> peran, Izin izin) {
  for (final p in Peran.values) {
    if (peran.contains(p) && matriksIzin[p]!.contains(izin)) return p;
  }
  return null;
}
