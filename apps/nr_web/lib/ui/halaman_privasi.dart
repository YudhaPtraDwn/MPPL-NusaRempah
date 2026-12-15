import 'package:flutter/material.dart';

import '../api.dart';
import '../sesi_web.dart';
import 'umum_web.dart';

/// Tarik persetujuan data petani (dokumen v3.3 Bagian 5 Privasi): petani menyampaikan lewat pendamping.
/// Kontak & rekening dihapus, petani diarsipkan, riwayat transaksi tetap untuk audit.
/// Pendamping hanya wilayahnya; nomor HP tidak ditampilkan di layar ini.
class HalamanTarikPersetujuan extends StatefulWidget {
  const HalamanTarikPersetujuan({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  State<HalamanTarikPersetujuan> createState() => _HalamanTarikPersetujuanState();
}

class _HalamanTarikPersetujuanState extends State<HalamanTarikPersetujuan> {
  final _kode = TextEditingController();
  List<Map<String, dynamic>>? _hasil;
  bool _sibuk = false;

  Future<void> _cari() async {
    if (_kode.text.trim().isEmpty) return;
    setState(() => _sibuk = true);
    try {
      final r = baris(await widget.sesi.api.rpc('cari_petani_persetujuan', {'p_kode': _kode.text.trim()}));
      if (mounted) setState(() => _hasil = r);
    } catch (e) {
      if (mounted) pesan(context, pesanGalat(e));
    } finally {
      if (mounted) setState(() => _sibuk = false);
    }
  }

  Future<void> _tarik(Map<String, dynamic> p) async {
    final al = await mintaAlasan(
      context,
      judul: 'Tarik persetujuan ${p['nama']}?',
      isi:
          'Nomor HP dan rekening dihapus, petani diarsipkan dan tidak bisa dipilih pengumpul lagi. '
          'Riwayat transaksi tetap disimpan untuk audit. Tidak bisa dibatalkan: bila petani ingin kembali, daftarkan ulang dengan persetujuan baru.',
      tombol: 'Tarik persetujuan',
    );
    if (al == null || !mounted) return;
    if (await jalankan(
      context,
      () => widget.sesi.api.rpc('tarik_persetujuan_petani', {'p_petani': p['id'], 'p_alasan': al}),
      berhasil: 'Persetujuan ${p['kode']} ditarik. Kontak & rekening dihapus.',
    )) {
      await _cari();
    }
  }

  @override
  Widget build(BuildContext context) => Halaman(
    judul: 'Tarik persetujuan data',
    keterangan:
        'Untuk petani yang meminta datanya tidak dipakai lagi. Cari dengan kode petani (lihat struk atau kartu petani). '
        'Setiap penarikan tercatat di audit tanpa menyalin nomor HP atau rekening.',
    aksi: const [],
    isi: ListView(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 260,
                  child: TextField(
                    key: const Key('kodePetaniTarik'),
                    controller: _kode,
                    decoration: const InputDecoration(labelText: 'Kode petani', hintText: 'P1-00001'),
                    onSubmitted: (_) => _cari(),
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  key: const Key('cariPetaniTarik'),
                  onPressed: _sibuk ? null : _cari,
                  icon: const Icon(Icons.search),
                  label: const Text('Cari'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_hasil != null && _hasil!.isEmpty) const Text('Kode tidak ditemukan di wilayah Anda.'),
            for (final p in _hasil ?? const <Map<String, dynamic>>[])
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${p['nama']} · ${p['kode']}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                      const SizedBox(height: 4),
                      Text('Desa ${p['desa']} · status ${p['status']}'),
                      Text('Persetujuan: ${formatTanggal(p['persetujuan_pada'])} (${p['persetujuan_cara'] ?? '-'})'),
                      const SizedBox(height: 12),
                      if (p['ditarik_pada'] != null)
                        Lencana('Persetujuan ditarik ${formatTanggal(p['ditarik_pada'])}', latar: lencanaMerah.$1, warna: lencanaMerah.$2)
                      else
                        OutlinedButton.icon(
                          key: Key('tarik_${p['kode']}'),
                          onPressed: () => _tarik(p),
                          icon: const Icon(Icons.person_remove_outlined),
                          label: const Text('Tarik persetujuan'),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    ),
  );
}

/// Retensi (Bagian 5): kontak & rekening petani tanpa transaksi selama `retensi_kontak_bulan` disamarkan.
/// Admin melihat jumlahnya dulu, lalu menjalankan dengan alasan.
Future<bool> dialogRetensi(BuildContext context, SesiWeb sesi) async {
  final Map<String, dynamic> r;
  try {
    r = Map<String, dynamic>.from(await sesi.api.rpc('pratinjau_retensi') as Map);
  } catch (e) {
    if (context.mounted) pesan(context, pesanGalat(e));
    return false;
  }
  if (!context.mounted) return false;
  final n = (r['jumlah'] as num).toInt();
  if (n == 0) {
    pesan(context, 'Tidak ada petani yang lewat masa retensi ${r['bulan']} bulan (sudah disamarkan: ${r['sudah_disamarkan']}).');
    return false;
  }
  final al = await mintaAlasan(
    context,
    judul: 'Samarkan kontak $n petani?',
    isi:
        '$n petani tidak bertransaksi selama ${r['bulan']} bulan. Nomor HP dan rekening mereka akan dihapus; '
        'nama, desa, dan riwayat transaksi tetap. Tidak bisa dibatalkan.',
    tombol: 'Samarkan',
  );
  if (al == null || !context.mounted) return false;
  return jalankan(context, () => sesi.api.rpc('jalankan_retensi', {'p_alasan': al}), berhasil: 'Kontak $n petani disamarkan.');
}
