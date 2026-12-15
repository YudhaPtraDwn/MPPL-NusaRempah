import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../state/app_state.dart';
import '../state/data_lapangan.dart';
import 'tema.dart';
import 'umum.dart';

/// Harga acuan yang berlaku & panduan foto kelas mutu (F7, F13). Semua dari data di HP,
/// jadi tetap bisa dibuka di kebun tanpa sinyal.
class LayarHargaPanduan extends StatefulWidget {
  const LayarHargaPanduan({super.key, required this.state, this.komoditas = Komoditas.cengkeh});
  final AppState state;
  final Komoditas komoditas;

  @override
  State<LayarHargaPanduan> createState() => _LayarHargaPanduanState();
}

class _LayarHargaPanduanState extends State<LayarHargaPanduan> {
  late Komoditas _k = widget.komoditas;

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    return Scaffold(
      appBar: AppBar(title: const Text('Harga & panduan mutu')),
      body: ListenableBuilder(
        listenable: s.data,
        builder: (context, _) {
          final d = s.data;
          final h = d.hargaBerlaku(_k, s.sekarang());
          return ListView(
            key: const Key('layarPanduan'),
            padding: const EdgeInsets.all(16),
            children: [
              PilihChip<Komoditas>(pilihan: Komoditas.values, label: (k) => k.label, terpilih: _k, onPilih: (k) => setState(() => _k = k)),
              const JudulBagian('Harga acuan hari ini'),
              if (h == null)
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.price_change_outlined, color: Warna.kuningTua),
                    title: Text('Belum ada harga acuan di HP'),
                    subtitle: Text('Sinkron saat ada sinyal.'),
                  ),
                )
              else
                Card(
                  key: const Key('kartuHarga'),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final c in Kelas.values) BarisInfo(labelKelas(c), '${formatRupiah(h.perKg(c))}/kg', tebal: c == Kelas.a),
                        const Divider(height: 20),
                        Text(
                          'Versi ${h.versi} · ${h.wilayahId == null ? 'semua wilayah' : 'khusus wilayah Anda'} · '
                          'berlaku ${formatTanggal(h.dari)} – ${formatTanggal(h.sampai)}',
                          style: const TextStyle(fontSize: 13, color: Warna.abu),
                        ),
                      ],
                    ),
                  ),
                ),
              const JudulBagian('Panduan kelas mutu'),
              if (d.panduan.isEmpty)
                const Kosong(
                  ikon: Icons.photo_library_outlined,
                  judul: 'Panduan belum ada di HP',
                  pesan: 'Panduan foto diunduh saat sinkron, lalu bisa dibuka tanpa sinyal.',
                )
              else
                for (final c in Kelas.values) _KartuPanduan(kelas: c, panduan: d.panduanUntuk(_k, c)),
            ],
          );
        },
      ),
    );
  }
}

class _KartuPanduan extends StatelessWidget {
  const _KartuPanduan({required this.kelas, required this.panduan});
  final Kelas kelas;
  final PanduanMutuV? panduan;

  @override
  Widget build(BuildContext context) {
    final p = panduan;
    return Card(
      key: Key('panduan_${kelas.kode}'),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (p?.foto case final foto?)
            GestureDetector(
              onTap: () => showDialog<void>(
                context: context,
                builder: (_) => Dialog(
                  child: InteractiveViewer(child: Image.memory(foto, fit: BoxFit.contain)),
                ),
              ),
              child: Image.memory(foto, height: 180, fit: BoxFit.cover, gaplessPlayback: true),
            )
          else
            Container(
              height: 64,
              color: Warna.tealMuda,
              alignment: Alignment.center,
              child: const Text('Foto belum diunggah koperasi', style: TextStyle(color: Warna.abu)),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(labelKelas(kelas), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 4),
                Text(p?.ciri ?? 'Ciri kelas belum diisi koperasi.'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
