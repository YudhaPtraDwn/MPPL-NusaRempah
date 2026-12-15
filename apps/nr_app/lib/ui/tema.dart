import 'package:flutter/material.dart';

/// Token warna dari mockup (Design canvas v3.2).
class Warna {
  static const teal = Color(0xFF0E6655);
  static const tealMuda = Color(0xFFE3F1EC);
  static const navy = Color(0xFF1B3A4B);
  static const abu = Color(0xFF5B6B73);
  static const latar = Color(0xFFF4F6F5);
  static const kuning = Color(0xFFFFF4DC);
  static const kuningTua = Color(0xFF8A5A00);
  static const merah = Color(0xFFB3261E);
  static const merahMuda = Color(0xFFFCE8E6);
}

ThemeData temaNusaRempah() {
  final skema = ColorScheme.fromSeed(seedColor: Warna.teal, primary: Warna.teal, surface: Colors.white);
  final dasar = ThemeData(useMaterial3: true, colorScheme: skema, scaffoldBackgroundColor: Warna.latar);
  return dasar.copyWith(
    textTheme: dasar.textTheme
        .apply(bodyColor: Warna.navy, displayColor: Warna.navy)
        .copyWith(
          bodyMedium: const TextStyle(fontSize: 15, color: Warna.navy, height: 1.4),
          bodySmall: const TextStyle(fontSize: 13, color: Warna.abu, height: 1.35),
        ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE3E8E6)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: Warna.tealMuda,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 13,
          fontWeight: s.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w500,
          color: s.contains(WidgetState.selected) ? Warna.teal : Warna.abu,
        ),
      ),
    ),
  );
}

const _bulan = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];

/// "13 Des 2027, 10.12" (format waktu Indonesia).
String formatWaktu(DateTime t) => '${t.day} ${_bulan[t.month - 1]} ${t.year}, ${t.hour.toString().padLeft(2, '0')}.${t.minute.toString().padLeft(2, '0')}';

/// 0,5% dari basis poin.
String formatPersenBp(int bp) {
  final s = (bp / 100).toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
  return '${s.replaceAll('.', ',')}%';
}
