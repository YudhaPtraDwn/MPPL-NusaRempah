/// Konfigurasi saat build:
///   flutter run --dart-define=NR_SUPABASE_URL=https://xxxx.supabase.co \
///               --dart-define=NR_SUPABASE_KEY=KUNCI_PUBLISHABLE
/// Tanpa keduanya aplikasi berjalan dalam MODE DEMO (backend tiruan, ditandai jelas).
/// Kunci service role TIDAK PERNAH dimasukkan ke aplikasi.
class Konfigurasi {
  static const supabaseUrl = String.fromEnvironment('NR_SUPABASE_URL');
  static const supabaseKey = String.fromEnvironment('NR_SUPABASE_KEY');
  static bool get modeDemo => supabaseUrl.isEmpty || supabaseKey.isEmpty;
}
