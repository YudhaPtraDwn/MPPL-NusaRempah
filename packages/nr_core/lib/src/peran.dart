/// Peran pengguna sistem (dokumen persiapan v3.1, Bagian 3).
///
/// Petani dan eksportir bukan pengguna akun: mereka memakai struk, SMS,
/// dan halaman web baca-saja, sehingga tidak punya peran di sini.
enum Peran {
  pengumpul('pengumpul', 'Pengumpul', Kanal.aplikasi),
  gudang('gudang', 'Petugas gudang', Kanal.aplikasi),
  mutu('mutu', 'Petugas mutu', Kanal.aplikasi),
  keuangan('keuangan', 'Keuangan', Kanal.web),
  admin('admin', 'Admin koperasi', Kanal.web),
  pendamping('pendamping', 'Pendamping lapangan', Kanal.web),
  pengurus('pengurus', 'Pengurus', Kanal.web);

  const Peran(this.kode, this.label, this.kanal);

  /// Nilai yang disimpan di basis data (enum `inti.peran`).
  final String kode;
  final String label;
  final Kanal kanal;

  static Peran dariKode(String kode) => Peran.values.firstWhere(
        (p) => p.kode == kode,
        orElse: () => throw ArgumentError.value(kode, 'kode', 'peran tidak dikenal'),
      );
}

/// Tempat peran bekerja: aplikasi Android lapangan atau web koperasi.
enum Kanal { aplikasi, web }
