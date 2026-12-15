import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

/// Galat yang dipahami web. [kode] mengikuti pesan galat server.
class GalatApi implements Exception {
  const GalatApi(this.kode);
  final String kode;

  @override
  String toString() => kode;
}

/// Kontrak ke server untuk web koperasi. Semua data lewat fungsi api_v1.*
/// (tabel tidak bisa diakses langsung); login memakai Supabase Auth.
abstract class Api {
  /// Login dengan nomor HP terdaftar + kata sandi yang dibuat saat aktivasi web.
  Future<void> masuk(String noHp, String kataSandi);

  /// Aktivasi akun web pertama kali / reset kata sandi: kode dari admin + nomor HP.
  Future<void> aktivasi({required String kode, required String noHp, required String kataSandi});

  Future<void> keluar();

  bool get sudahMasuk;

  Future<dynamic> rpc(String fungsi, [Map<String, dynamic>? param]);
}

/// Email sintetis akun web: digit nomor HP berawalan 62 (sama dengan server).
String emailWeb(String noHp) {
  var d = noHp.replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('0')) d = '62${d.substring(1)}';
  return '$d@web.nusarempah.invalid';
}

class ApiSupabase implements Api {
  ApiSupabase({required String url, required String kunciPublik})
    : _k = SupabaseClient(url, kunciPublik, postgrestOptions: const PostgrestClientOptions(schema: 'api_v1'));

  final SupabaseClient _k;

  Future<T> _jaga<T>(Future<T> Function() f) async {
    try {
      return await f().timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const GalatApi('offline');
    } on AuthRetryableFetchException {
      throw const GalatApi('offline');
    } on FunctionException catch (e) {
      final d = e.details;
      throw GalatApi(d is Map && d['galat'] is String ? d['galat'] as String : 'galat_server');
    } on PostgrestException catch (e) {
      throw GalatApi(e.message);
    } on AuthException catch (e) {
      throw GalatApi(e.code == 'invalid_credentials' ? 'login_salah' : 'galat_server');
    }
  }

  @override
  bool get sudahMasuk => _k.auth.currentSession != null;

  @override
  Future<void> masuk(String noHp, String kataSandi) => _jaga(() => _k.auth.signInWithPassword(email: emailWeb(noHp), password: kataSandi));

  @override
  Future<void> aktivasi({required String kode, required String noHp, required String kataSandi}) => _jaga(() async {
    await _k.functions.invoke('aktivasi', body: {'kode': kode.trim(), 'kanal': 'web', 'no_hp': noHp.trim(), 'kata_sandi': kataSandi});
    await _k.auth.signInWithPassword(email: emailWeb(noHp), password: kataSandi);
  });

  @override
  Future<void> keluar() => _jaga(() => _k.auth.signOut());

  @override
  Future<dynamic> rpc(String fungsi, [Map<String, dynamic>? param]) => _jaga(() async => await _k.rpc(fungsi, params: param));
}

/// Pesan galat untuk staf kantor.
String pesanGalat(Object e) {
  final k = e is GalatApi ? e.kode : '$e';
  return switch (k) {
    'login_salah' => 'Nomor HP atau kata sandi salah.',
    'kode_tidak_valid' => 'Kode salah, sudah dipakai, kedaluwarsa, atau nomor HP tidak cocok.',
    'kanal_tidak_sesuai' => 'Kode ini untuk aplikasi HP, bukan web koperasi.',
    'input_tidak_valid:kata_sandi' => 'Kata sandi minimal 10 karakter.',
    'terlalu_banyak_percobaan' => 'Terlalu banyak percobaan. Tunggu 15 menit.',
    'input_tidak_valid:perusahaan' => 'Isi nama perusahaan (2–120 huruf).',
    'input_tidak_valid:negara' => 'Isi negara (2–60 huruf).',
    'input_tidak_valid:kontak' => 'Isi email atau nomor WhatsApp (5–120 huruf).',
    'input_tidak_valid:jumlah_kg' => 'Jumlah 50 sampai 1.000.000 kg.',
    'input_tidak_valid:bulan_kirim' => 'Bulan kirim mulai bulan ini sampai 18 bulan ke depan.',
    'input_tidak_valid:harga' => 'Isi harga per kg yang sah.',
    'input_tidak_valid:berlaku_sampai' => 'Masa berlaku penawaran paling lama 90 hari dari hari ini.',
    'input_tidak_valid:permintaan' => 'Permintaan tidak ditemukan.',
    'status_tidak_valid' => 'Langkah ini tidak bisa dari status sekarang.',
    'kontak_tidak_cocok' => 'Kontak tidak cocok dengan yang diisi saat meminta penawaran.',
    'penawaran_tidak_bisa_dibalas' => 'Penawaran ini sudah dibalas, diubah, atau lewat masa berlaku. Muat ulang dengan Cek bukti.',
    'input_tidak_valid:balasan' => 'Pilih terima, nego, atau tolak.',
    'penawaran_kedaluwarsa' => 'Penawaran sudah lewat masa berlaku. Kirim penawaran baru dulu.',
    'data_tidak_cocok' => 'Kode struk atau 4 angka terakhir nomor HP tidak cocok.',
    'hp_belum_terdaftar' => 'Nomor HP Anda belum terdaftar. Minta pendamping atau pengumpul mendaftarkannya.',
    'sesi_petani_habis' => 'Sesi berakhir (30 menit). Masuk lagi dengan kode struk.',
    'input_tidak_valid:kode_struk' => 'Kode struk tidak ditemukan.',
    'input_tidak_valid:isi' => 'Ceritakan masalahnya minimal 10 huruf.',
    'tidak_terautentikasi' => 'Sesi berakhir atau akun dinonaktifkan. Masuk lagi.',
    'tidak_boleh_diri_sendiri' => 'Tidak boleh untuk diri sendiri (pemisahan tugas).',
    'input_tidak_valid:kombinasi_peran' => 'Kombinasi peran ini dilarang (pemisahan tugas).',
    'input_tidak_valid:wilayah' => 'Peran lapangan wajib punya wilayah.',
    'input_tidak_valid:urutan_harga' => 'Harga harus A ≥ B ≥ C.',
    'input_tidak_valid:periode' => 'Isi tanggal berlaku dari & sampai dengan benar.',
    'input_tidak_valid:periode_tumpang_tindih' => 'Periode bertumpang tindih dengan versi sebelumnya.',
    'perlu_konfirmasi_harga' => 'Perubahan > 15% dari versi sebelumnya. Centang konfirmasi kedua.',
    'input_tidak_valid:alasan' || 'alasan_wajib' => 'Alasan wajib diisi.',
    'input_tidak_valid:nilai' => 'Nilai tidak sah: periksa format dan batasnya.',
    'no_keputusan_wajib' => 'Parameter ini wajib disertai nomor keputusan board.',
    'input_tidak_valid:daftar' => 'Daftar ini tidak bisa diekspor.',
    'input_tidak_valid:petani' => 'Petani tidak ditemukan atau statusnya tidak sesuai.',
    'persetujuan_sudah_ditarik' => 'Persetujuan petani ini sudah ditarik.',
    'persetujuan_ditarik' => 'Persetujuan data sudah ditarik petani. Daftarkan ulang dengan persetujuan baru.',
    'pakai_pulihkan_gabung' => 'Petani ini hasil gabung: pakai Pulihkan.',
    'lewat_30_hari' => 'Sudah lewat 30 hari sejak digabung; tidak bisa dipulihkan.',
    'input_tidak_valid:label' => 'Label 2–30 huruf/angka (boleh spasi . / -).',
    'input_tidak_valid:label_ganda' => 'Label ini sudah dipakai.',
    'input_tidak_valid:status' => 'Pilih status yang sah.',
    'input_tidak_valid:batch' => 'Batch tidak ditemukan.',
    'input_tidak_valid:biaya' => 'Biaya harus angka rupiah bulat, tidak negatif.',
    'input_tidak_valid:transaksi_luar_sistem' => 'Jumlah transaksi di luar sistem tidak sah.',
    'input_tidak_valid:sampel' => 'Isi jumlah sampel (≥ 1) dan jumlah yang paham (tidak lebih dari sampel).',
    'input_tidak_valid:pelaksana' => 'Isi pelaksana survei (3–120 huruf).',
    'input_tidak_valid:sumber' => 'Isi sumber angka (3–200 huruf).',
    'periode_terkunci' => 'Data bulan ini sudah dikunci. Perbaikan hanya lewat koreksi beralasan oleh admin.',
    'periode_belum_selesai' => 'Bulan berjalan belum bisa dikunci.',
    'periode_belum_terkunci' => 'Koreksi hanya untuk bulan yang sudah dikunci; ubah langsung saja.',
    'sampel_sudah_ada' => 'Sampel uji telusur bulan ini sudah diambil.',
    'input_tidak_valid:tanggal_uji' => 'Tanggal uji tidak boleh di masa depan atau lebih dari setahun lalu.',
    'input_tidak_valid:waktu_cadangan' => 'Waktu cadangan harus sebelum atau pada tanggal uji.',
    'input_tidak_valid:berkas' => 'Isi nama berkas cadangan.',
    'input_tidak_valid:ukuran' => 'Ukuran berkas (MB) harus lebih dari 0.',
    'input_tidak_valid:sha256' => 'SHA-256 harus 64 huruf/angka heksadesimal (lihat hasil skrip uji_pulih.ps1).',
    'input_tidak_valid:durasi' => 'Durasi pemulihan (menit) harus diisi.',
    'input_tidak_valid:jumlah' => 'Jumlah tabel dan baris harus diisi.',
    'input_tidak_valid:catatan' => 'Tulis catatan (minimal 5 huruf): apa yang gagal atau tidak cocok.',
    'tidak_ada_batch' => 'Belum ada batch terkirim pada bulan ini.',
    'offline' => 'Tidak terhubung ke server. Periksa internet.',
    final x when x.startsWith('izin_ditolak') => 'Peran Anda tidak berhak melakukan ini.',
    _ => 'Gagal: $k',
  };
}
