/// Kontrak ke server. Implementasi: [BackendSupabase] (produksi) dan
/// [BackendDemo] (mode demo & pengujian).
abstract class Backend {
  /// Menukar kode aktivasi dari admin (diketik, atau isi QR "NR1:…").
  /// [noHp] wajib untuk kode jarak jauh: harus sama dengan nomor terdaftar.
  Future<HasilAktivasi> aktivasi({required String kode, required String idPerangkat, String? noHp, String? model, String? versiApp});

  /// Login memakai rahasia perangkat (bukan PIN; PIN hanya membuka aplikasi offline).
  Future<void> masuk({required String email, required String rahasia, required String perangkatId});

  /// Profil pengguna yang sedang login (api_v1.saya).
  Future<Profil> saya();

  /// Status perangkat tanpa login: 'aktif' | 'dicabut' | 'tidak_dikenal'.
  /// Dipakai HP yang sudah tidak bisa login untuk tahu apakah wajib menghapus data.
  Future<String> statusPerangkat(String perangkatId);

  /// Lapor sinkron (api_v1.lapor_sinkron): waktu server, parameter, perlu update.
  Future<HasilSinkron> laporSinkron({required String versiApp, required DateTime jamPerangkat, int? tertunda});

  /// Mengirim item antrean (≤ 200). Hasil per item: {id_klien, hasil: diterima|ditolak|coba_lagi, galat?, data?}.
  Future<List<Map<String, dynamic>>> kirimAntrean(List<Map<String, dynamic>> item);

  /// Data terbaru untuk HP (harga, petani, transaksi, koreksi, stok, ...).
  Future<Map<String, dynamic>> tarikData();

  /// Panduan foto kelas mutu (F7) yang berubah sesudah [sejak] (waktu server); null = semua.
  Future<List<Map<String, dynamic>>> panduanMutu(DateTime? sejak);

  /// "Keluar dari HP ini": server menolak bila masih ada data tertunda.
  Future<void> keluarPerangkat(int tertunda);
}

class HasilAktivasi {
  const HasilAktivasi({required this.email, required this.rahasia, required this.penggunaId, required this.peran, required this.perangkatId});
  final String email;
  final String rahasia;
  final String penggunaId;
  final List<String> peran;
  final String perangkatId;
}

class Profil {
  const Profil({required this.id, required this.nama, required this.peran, this.izin = const {}, this.wilayah, required this.parameter});
  final String id;
  final String nama;

  /// Peran orang ini di kanal yang sedang dipakai (multi-peran).
  final List<String> peran;
  final Set<String> izin;
  final String? wilayah;
  final Map<String, String> parameter;

  factory Profil.dariJson(Map<String, dynamic> j) {
    final w = j['wilayah'] as Map<String, dynamic>?;
    final p = j['peran'];
    return Profil(
      id: j['id'] as String,
      nama: j['nama'] as String,
      peran: p is List ? [for (final x in p) '$x'] : ['$p'],
      izin: {for (final x in (j['izin'] as List? ?? const [])) '$x'},
      wilayah: w == null ? null : '${w['provinsi']} · ${w['kecamatan']}',
      parameter: _petaTeks(j['parameter']),
    );
  }
}

class HasilSinkron {
  const HasilSinkron({required this.waktuServer, required this.perluUpdate, required this.jamMencurigakan, required this.parameter});
  final DateTime waktuServer;
  final bool perluUpdate;
  final bool jamMencurigakan;
  final Map<String, String> parameter;

  factory HasilSinkron.dariJson(Map<String, dynamic> j) => HasilSinkron(
    waktuServer: DateTime.parse(j['waktu_server'] as String),
    perluUpdate: j['perlu_update'] == true,
    jamMencurigakan: j['jam_mencurigakan'] == true,
    parameter: _petaTeks(j['parameter']),
  );
}

Map<String, String> _petaTeks(Object? o) => o is Map ? {for (final e in o.entries) '${e.key}': '${e.value}'} : const {};

/// Galat yang dipahami aplikasi. [kode] mengikuti pesan galat server.
class GalatBackend implements Exception {
  const GalatBackend(this.kode);
  final String kode;

  static const offline = 'offline';

  bool get aksesDitutup => kode == 'perangkat_tidak_aktif' || kode == 'tidak_terautentikasi';

  @override
  String toString() => 'GalatBackend($kode)';
}

/// Pesan untuk pengguna lapangan: pendek, tanpa istilah teknis.
String pesanGalat(String kode) => switch (kode) {
  'input_tidak_valid:kode' => 'Kode aktivasi harus 8 huruf/angka, contoh: AB12-CD34.',
  'input_tidak_valid:no_hp' => 'Nomor HP tidak valid. Contoh: 0812 3456 7890.',
  'masih_ada_data_tertunda' => 'Masih ada data yang belum terkirim. Sinkronkan dulu sebelum keluar dari HP ini.',
  'izin_ditolak' => 'Peran Anda tidak berhak melakukan ini.',
  'kode_tidak_valid' => 'Kode salah, sudah dipakai, kedaluwarsa, atau nomor HP tidak cocok dengan yang terdaftar. Minta kode baru ke admin koperasi.',
  'terlalu_banyak_percobaan' => 'Terlalu banyak percobaan. Tunggu 15 menit, lalu coba lagi.',
  'kanal_tidak_sesuai' => 'Akun ini untuk web koperasi, bukan aplikasi HP. Buka web koperasi di komputer.',
  'aktivasi_tidak_selesai' => 'Aktivasi belum selesai. Minta kode aktivasi baru ke admin koperasi.',
  'perangkat_dicabut' =>
    'HP ini dicabut admin (hilang atau diganti). Data di HP ini sudah dihapus. '
        'Minta kode aktivasi baru bila HP ini dipakai lagi.',
  'perangkat_tidak_aktif' || 'tidak_terautentikasi' => 'Akun dinonaktifkan admin. Pencatatan baru dihentikan; data yang belum terkirim tetap disimpan.',
  GalatBackend.offline => 'Tidak ada sinyal. Coba lagi saat ada internet.',
  _ => 'Terjadi gangguan di server. Coba lagi nanti.',
};

/// Pesan untuk item antrean yang ditolak server (ditampilkan di riwayat & Beranda).
String pesanTolak(String? kode) => switch (kode) {
  'input_tidak_valid:total' => 'Total tidak sesuai harga acuan. Catat ulang transaksi ini.',
  'input_tidak_valid:harga' => 'Versi harga tidak dikenal server. Sinkron dulu, lalu catat ulang.',
  'input_tidak_valid:petani' => 'Petani tidak aktif atau di luar wilayah Anda.',
  'input_tidak_valid:alasan_mutu' => 'Alasan mutu belum sesuai: kelas B/C wajib beralasan, dan rincian kg alasan harus sama dengan turun kelas + ditolak.',
  'input_tidak_valid:foto' => 'Foto bukti wajib (koreksi berat / nota kertas).',
  'nota_ganda' => 'Nomor nota ini sudah tercatat untuk pengumpul tersebut (kertas atau aplikasi).',
  'input_tidak_valid:kode_struk' => 'Kode struk tidak ditemukan di wilayah Anda. Periksa lagi kodenya.',
  'sudah_dicek' => 'Karung dengan struk ini sudah pernah dicek.',
  'alasan_wajib' => 'Isi alasan (minimal 3 huruf).',
  'periode_terkunci' => 'Data bulan ini sudah dikunci admin; hasil tidak bisa diubah lagi.',
  'input_tidak_valid:jumlah_berat' => 'Jumlah diterima + turun kelas + ditolak terlalu jauh dari berat kirim. Periksa lagi (kg, bukan gram).',
  'penerimaan_sudah_ada' => 'Hasil penerimaan batch ini sudah dicatat dari HP lain. Tarik data lalu koreksi bila perlu.',
  'input_tidak_valid:menggantikan' => 'Data yang dikoreksi tidak ditemukan. Tarik data lalu ulangi.',
  'transaksi_sudah_di_batch' => 'Sebagian transaksi sudah masuk batch lain. Sinkron lalu susun ulang.',
  'batch_terkunci' => 'Batch sudah dikirim atau dibatalkan; tidak bisa diubah.',
  'input_tidak_valid:batch' => 'Batch tidak dikenal server.',
  'input_tidak_valid:tanggal_kirim' => 'Tanggal kirim paling lama 14 hari lalu dan tidak lewat besok.',
  'input_tidak_valid:tujuan' => 'Tujuan kirim 3–120 huruf.',
  'input_tidak_valid:angkutan' => 'Angkutan 2–80 huruf (mis. truk + nomor polisi).',
  'nota_kertas_ditutup' => 'Masa nota kertas sudah berakhir. Wajib nomor pengecualian tertulis dari manajer.',
  'harga_tidak_ada_pada_tanggal' => 'Tidak ada harga acuan pada tanggal di nota. Hubungi admin.',
  'input_tidak_valid:tanggal_nota' => 'Tanggal nota tidak boleh di masa depan atau lebih dari 90 hari lalu.',
  'input_tidak_valid:pengumpul' => 'Pengumpul tidak terdaftar di wilayah gudang ini.',
  'input_tidak_valid:no_nota' => 'Nomor nota hanya huruf, angka, / atau -, maks. 20 karakter.',
  'input_tidak_valid:catatan' => 'Isi catatan singkat (minimal 3 huruf): perbedaan nota, atau mengapa batch tidak tertelusur.',
  'input_tidak_valid:persetujuan' => 'Persetujuan petani belum dicatat.',
  'perlu_konfirmasi_berat' => 'Berat di atas batas belum dikonfirmasi.',
  'koreksi_masih_menunggu' => 'Masih ada koreksi lain yang menunggu untuk transaksi ini.',
  'koreksi_tidak_menunggu' => 'Koreksi sudah diputuskan, tidak bisa ditarik.',
  'transaksi_sudah_diterima' => 'Transaksi ini sudah diterima gudang sebelumnya.',
  'stok_tidak_cukup' => 'Stok tidak cukup untuk dikeluarkan.',
  'input_tidak_valid:transaksi' => 'Ada transaksi yang tidak sesuai (belum diterima gudang, kelas berubah, atau di luar wilayah). Sinkron lalu susun ulang.',
  'saldo_awal_sudah_ada' => 'Saldo awal gudang ini sudah pernah dicatat.',
  'opname_periode_sudah_ada' => 'Opname bulan ini sudah dicatat.',
  'akun_nonaktif' => 'Dicatat setelah akun dinonaktifkan, tidak diterima.',
  'duplikat' => 'Data ganda (sudah pernah dikirim).',
  final k? when k.startsWith('izin_ditolak') => 'Peran Anda tidak berhak mengirim data ini.',
  _ => 'Ditolak server${kode == null ? '' : ' ($kode)'}.',
};
