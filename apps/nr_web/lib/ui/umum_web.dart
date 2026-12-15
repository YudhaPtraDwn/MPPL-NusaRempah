import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../api.dart';
import '../csv.dart';
import '../peramban/peramban.dart';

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

ThemeData temaWeb() {
  final skema = ColorScheme.fromSeed(seedColor: Warna.teal, primary: Warna.teal, surface: Colors.white);
  final dasar = ThemeData(useMaterial3: true, colorScheme: skema, scaffoldBackgroundColor: Warna.latar);
  return dasar.copyWith(
    textTheme: dasar.textTheme.apply(bodyColor: Warna.navy, displayColor: Warna.navy),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFE3E8E6)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      isDense: true,
    ),
  );
}

const _bulan = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];

String formatWaktu(Object? v) {
  if (v == null) return '-';
  final t = (v is DateTime ? v : DateTime.parse('$v')).toLocal();
  return '${t.day} ${_bulan[t.month - 1]} ${t.year}, ${t.hour.toString().padLeft(2, '0')}.${t.minute.toString().padLeft(2, '0')}';
}

String formatTanggal(Object? v) => v == null ? '-' : formatWaktu(v).split(',').first;

String rp(Object? v) => v == null ? '-' : formatRupiah((v as num).toInt());
String kg(Object? v) => v == null ? '-' : formatKg((v as num).toInt());

String labelPeran(Object p) => Peran.values.where((x) => x.kode == '$p').firstOrNull?.label ?? '$p';

/// Pesan terbaru langsung menggantikan yang sedang tampil (tidak antre di belakang pesan lama).
void pesan(BuildContext context, String teks) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(teks)));

/// Menjalankan aksi server dan menampilkan hasil/galat. True bila berhasil.
Future<bool> jalankan(BuildContext context, Future<void> Function() f, {String? berhasil}) async {
  try {
    await f();
    if (context.mounted && berhasil != null) pesan(context, berhasil);
    return true;
  } catch (e) {
    if (context.mounted) pesan(context, pesanGalat(e));
    return false;
  }
}

/// Meminta alasan (wajib untuk setiap tindakan admin yang diaudit).
Future<String?> mintaAlasan(BuildContext context, {required String judul, String? isi, String tombol = 'Simpan'}) async {
  final c = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(judul),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isi != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(isi)),
            TextField(
              key: const Key('alasan'),
              controller: c,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Alasan (tercatat di audit)'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Batal')),
        FilledButton(key: const Key('alasanOk'), onPressed: () => c.text.trim().length >= 3 ? Navigator.pop(d, c.text.trim()) : null, child: Text(tombol)),
      ],
    ),
  );
}

/// Halaman berisi data dari server: memuat, galat, dan muat ulang.
class MuatData extends StatefulWidget {
  const MuatData({super.key, required this.muat, required this.isi});
  final Future<dynamic> Function() muat;
  final Widget Function(BuildContext context, dynamic data, VoidCallback muatUlang) isi;

  @override
  State<MuatData> createState() => _MuatDataState();
}

class _MuatDataState extends State<MuatData> {
  late Future<dynamic> _f = widget.muat();

  void _ulang() => setState(() {
    _f = widget.muat();
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<dynamic>(
    future: _f,
    builder: (context, s) {
      if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      if (s.hasError) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(pesanGalat(s.error!), style: const TextStyle(color: Warna.merah)),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _ulang, child: const Text('Coba lagi')),
            ],
          ),
        );
      }
      return widget.isi(context, s.data, _ulang);
    },
  );
}

List<Map<String, dynamic>> baris(dynamic data) => [for (final x in (data as List? ?? const [])) Map<String, dynamic>.from(x as Map)];

/// Kerangka halaman: judul, keterangan, tombol aksi, isi.
class Halaman extends StatelessWidget {
  const Halaman({super.key, required this.judul, this.keterangan, this.aksi = const [], required this.isi});
  final String judul;
  final String? keterangan;
  final List<Widget> aksi;
  final Widget isi;

  @override
  Widget build(BuildContext context) {
    final sempit = MediaQuery.sizeOf(context).width < 700;
    final kepala = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(judul, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
        if (keterangan != null) Text(keterangan!, style: const TextStyle(color: Warna.abu)),
      ],
    );
    return Padding(
      padding: EdgeInsets.all(sempit ? 12 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (sempit) ...[
            kepala,
            if (aksi.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(spacing: 8, runSpacing: 8, children: aksi),
              ),
          ] else ...[
            // Judul & tombol satu baris; keterangan selebar halaman supaya tidak terhimpit tombol.
            Row(
              children: [
                Expanded(
                  child: Text(judul, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                ),
                ...aksi.map((a) => Padding(padding: const EdgeInsets.only(left: 8), child: a)),
              ],
            ),
            if (keterangan != null) Text(keterangan!, style: const TextStyle(color: Warna.abu)),
          ],
          const SizedBox(height: 16),
          Expanded(child: isi),
        ],
      ),
    );
  }
}

/// Tabel sederhana yang bisa digulir dua arah.
/// P17: isi CSV dari daftar yang sedang tampil (data tersamar tetap tersamar). [daftar] = kunci di server
/// (inti.izin_ekspor) yang menentukan siapa boleh mengunduh dan bidang audit tempat unduhan dicatat.
class EksporCsv {
  const EksporCsv(this.api, this.daftar, {required this.kepala, required this.baris});
  final Api api;
  final String daftar;
  final List<String> kepala;
  final List<List<Object?>> baris;
}

/// Mencatat unduhan di server dulu; bila ditolak (tidak berhak) berkas tidak dibuat.
Future<void> unduhCsv(BuildContext context, EksporCsv e) async {
  try {
    await e.api.rpc('catat_ekspor', {'p_daftar': e.daftar, 'p_baris': e.baris.length});
    final tgl = DateTime.now().toIso8601String().substring(0, 10);
    unduhTeks('${e.daftar.replaceAll('_', '-')}-$tgl.csv', keCsv(e.kepala, e.baris));
    if (context.mounted) pesan(context, '${e.baris.length} baris diunduh sebagai CSV. Unduhan tercatat di jejak audit.');
  } catch (x) {
    if (context.mounted) pesan(context, pesanGalat(x));
  }
}

class TombolEkspor extends StatelessWidget {
  const TombolEkspor(this.ekspor, {super.key});
  final EksporCsv ekspor;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    key: Key('ekspor_${ekspor.daftar}'),
    onPressed: ekspor.baris.isEmpty ? null : () => unduhCsv(context, ekspor),
    icon: const Icon(Icons.download, size: 18),
    label: const Text('Unduh CSV'),
  );
}

class Tabel extends StatelessWidget {
  const Tabel({super.key, required this.kolom, required this.baris, this.kosong = 'Belum ada data.', this.ekspor});
  final List<String> kolom;
  final List<List<Widget>> baris;
  final String kosong;
  final EksporCsv? ekspor;

  @override
  Widget build(BuildContext context) {
    final tabel = _tabel(context);
    if (ekspor == null || baris.isEmpty) return tabel;
    return LayoutBuilder(
      builder: (context, c) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          TombolEkspor(ekspor!),
          if (c.hasBoundedHeight) Flexible(child: tabel) else tabel,
        ],
      ),
    );
  }

  Widget _tabel(BuildContext context) {
    if (baris.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(kosong, style: const TextStyle(color: Warna.abu)),
        ),
      );
    }
    return Card(
      child: LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: c.maxWidth),
              child: DataTable(
                headingTextStyle: const TextStyle(fontWeight: FontWeight.w700, color: Warna.navy),
                columns: [for (final k in kolom) DataColumn(label: Text(k))],
                rows: [
                  for (final b in baris) DataRow(cells: [for (final s in b) DataCell(s)]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class Lencana extends StatelessWidget {
  const Lencana(this.teks, {super.key, this.latar = Warna.tealMuda, this.warna = Warna.teal});
  final String teks;
  final Color latar;
  final Color warna;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(right: 4),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(color: latar, borderRadius: BorderRadius.circular(20)),
    child: Text(
      teks,
      style: TextStyle(fontSize: 12, color: warna, fontWeight: FontWeight.w600),
    ),
  );
}

const lencanaKuning = (Warna.kuning, Warna.kuningTua);
const lencanaMerah = (Warna.merahMuda, Warna.merah);
