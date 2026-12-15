import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'backend.dart';

/// Backend produksi: Supabase (PostgreSQL). Klien hanya memanggil fungsi
/// `api_v1.*` dan Edge Function `aktivasi`; tabel tidak bisa diakses langsung.
class BackendSupabase implements Backend {
  BackendSupabase({required this.url, required this.kunciPublik});

  final String url;
  final String kunciPublik;
  SupabaseClient? _klien;
  String? _perangkatId;

  /// Klien dibuat ulang saat perangkat diketahui, supaya setiap panggilan
  /// membawa header `x-nr-perangkat` yang diperiksa server.
  SupabaseClient _buatKlien(String? perangkatId) => SupabaseClient(
    url,
    kunciPublik,
    headers: {'x-nr-perangkat': ?perangkatId},
    postgrestOptions: const PostgrestClientOptions(schema: 'api_v1'),
    // Sesi tidak disimpan ke disk: setiap sinkron login ulang memakai
    // rahasia perangkat yang tersimpan di Keystore.
    authOptions: const AuthClientOptions(autoRefreshToken: true),
  );

  SupabaseClient get _k => _klien ??= _buatKlien(_perangkatId);

  Future<T> _jaga<T>(Future<T> Function() f) async {
    try {
      return await f().timeout(const Duration(seconds: 20));
    } on SocketException {
      throw const GalatBackend(GalatBackend.offline);
    } on TimeoutException {
      throw const GalatBackend(GalatBackend.offline);
    } on AuthRetryableFetchException {
      throw const GalatBackend(GalatBackend.offline);
    } on FunctionException catch (e) {
      final d = e.details;
      throw GalatBackend(d is Map && d['galat'] is String ? d['galat'] as String : 'galat_server');
    } on PostgrestException catch (e) {
      final m = e.message;
      throw GalatBackend(m.startsWith('izin_ditolak') ? 'izin_ditolak' : m);
    } on AuthException catch (e) {
      // Hanya kredensial salah yang berarti akses ditutup (HP diganti/dicabut).
      // Rate limit atau gangguan sementara tidak boleh menandai HP dicabut.
      throw GalatBackend(e.code == 'invalid_credentials' ? 'tidak_terautentikasi' : 'galat_server');
    }
  }

  @override
  Future<HasilAktivasi> aktivasi({required String kode, required String idPerangkat, String? noHp, String? model, String? versiApp}) => _jaga(() async {
    final klien = _buatKlien(null);
    final FunctionResponse r;
    try {
      r = await klien.functions.invoke(
        'aktivasi',
        body: {'kode': kode, 'kanal': 'aplikasi', 'id_perangkat': idPerangkat, 'no_hp': ?noHp, 'model': ?model, 'versi_app': ?versiApp},
      );
    } finally {
      await klien.dispose();
    }
    final d = r.data as Map<String, dynamic>;
    return HasilAktivasi(
      email: d['email'] as String,
      rahasia: d['rahasia'] as String,
      penggunaId: d['pengguna_id'] as String,
      peran: [
        for (final p in d['peran'] is List ? d['peran'] as List : [d['peran']]) '$p',
      ],
      perangkatId: d['perangkat_id'] as String,
    );
  });

  @override
  Future<void> masuk({required String email, required String rahasia, required String perangkatId}) => _jaga(() async {
    if (_perangkatId != perangkatId) {
      await _klien?.dispose();
      _perangkatId = perangkatId;
      _klien = _buatKlien(perangkatId);
    }
    await _k.auth.signInWithPassword(email: email, password: rahasia);
  });

  @override
  Future<Profil> saya() => _jaga(() async => Profil.dariJson(await _k.rpc('saya') as Map<String, dynamic>));

  @override
  Future<String> statusPerangkat(String perangkatId) => _jaga(() async => await _k.rpc('status_perangkat', params: {'p_perangkat_id': perangkatId}) as String);

  @override
  Future<HasilSinkron> laporSinkron({required String versiApp, required DateTime jamPerangkat, int? tertunda}) => _jaga(
    () async => HasilSinkron.dariJson(
      await _k.rpc('lapor_sinkron', params: {'p_versi_app': versiApp, 'p_jam_perangkat': jamPerangkat.toUtc().toIso8601String(), 'p_tertunda': tertunda})
          as Map<String, dynamic>,
    ),
  );

  @override
  Future<List<Map<String, dynamic>>> kirimAntrean(List<Map<String, dynamic>> item) => _jaga(() async {
    final r = await _k.rpc('kirim_antrean', params: {'p_item': item}) as List;
    return [for (final x in r) Map<String, dynamic>.from(x as Map)];
  });

  @override
  Future<Map<String, dynamic>> tarikData() => _jaga(() async => Map<String, dynamic>.from(await _k.rpc('tarik_data') as Map));

  @override
  Future<List<Map<String, dynamic>>> panduanMutu(DateTime? sejak) => _jaga(() async {
    final r = await _k.rpc('panduan_mutu', params: {'p_sejak': sejak?.toUtc().toIso8601String()}) as List;
    return [for (final x in r) Map<String, dynamic>.from(x as Map)];
  });

  @override
  Future<void> keluarPerangkat(int tertunda) => _jaga(() async => await _k.rpc('keluar_perangkat', params: {'p_jumlah_tertunda': tertunda}));
}
