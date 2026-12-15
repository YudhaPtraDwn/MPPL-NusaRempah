import 'package:flutter/material.dart';

import 'api.dart';
import 'api_demo.dart';
import 'sesi_web.dart';
import 'ui/kerangka.dart';

/// URL & kunci publik Supabase diberikan saat build:
///   flutter build web --dart-define=NR_SUPABASE_URL=... --dart-define=NR_SUPABASE_KEY=sb_publishable_...
/// Tanpa keduanya web berjalan dalam MODE DEMO (data contoh di memori).
/// Kunci rahasia / service role TIDAK PERNAH dimasukkan ke sini.
const _url = String.fromEnvironment('NR_SUPABASE_URL');
const _kunci = String.fromEnvironment('NR_SUPABASE_KEY');

void main() {
  final demo = _url.isEmpty || _kunci.isEmpty;
  final Api api = demo ? ApiDemo() : ApiSupabase(url: _url, kunciPublik: _kunci);
  final q = Uri.base.queryParameters;
  final portal = q['struk'] ?? (q.containsKey('petani') ? '' : null);
  final batch = q['batch'] ?? (q.containsKey('eksportir') ? '' : null);
  final katalog = q.containsKey('katalog') || q.containsKey('pembeli');
  runApp(AplikasiWeb(sesi: SesiWeb(api), modeDemo: demo, portalAwal: portal, batchAwal: batch, katalog: katalog));
}
