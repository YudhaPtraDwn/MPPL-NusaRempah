import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../data/backend.dart';
import '../state/app_state.dart';
import '../state/data_lapangan.dart';
import 'pindai_qr.dart';
import 'tema.dart';
import 'umum.dart';

const _bulan = ['Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'];
String _namaPeriode(String p) {
  final d = DateTime.parse(p);
  return '${_bulan[d.month - 1]} ${d.year}';
}

/// Bagian di tab mutu (P15): batch sampel uji telusur yang dipilih acak oleh sistem tiap bulan.
/// Pindai label batch → periksa rantai struk → pengumpul → petani → desa & lahan → catat tertelusur atau tidak.
class BagianUjiTelusur extends StatelessWidget {
  const BagianUjiTelusur({super.key, required this.state});
  final AppState state;

  void _buka(BuildContext context, UjiTelusurV u) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => LayarUjiTelusur(state: state, u: u),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l = state.data.ujiTelusur;
    final perPeriode = <String, List<UjiTelusurV>>{};
    for (final u in l) {
      perPeriode.putIfAbsent(u.periode, () => []).add(u);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        JudulBagian('Uji telusur batch · target ≥ 90%'),
        const Text(
          'Sistem memilih acak 30 batch terkirim tiap bulan (dipicu admin dari web). Telusuri tiap batch sampai petani dan lahannya.',
          style: TextStyle(color: Warna.abu, fontSize: 13),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('pindaiTelusur'),
          onPressed: l.isEmpty
              ? null
              : () async {
                  final v = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const LayarPindaiQr.batch()));
                  if (v == null || !context.mounted) return;
                  final u = l.where((u) => u.isiQr == v && !u.terkunci).firstOrNull;
                  if (u == null) {
                    pesanSingkat(context, 'Batch ${v.substring(5)} bukan sampel uji telusur yang masih terbuka.');
                    return;
                  }
                  _buka(context, u);
                },
          icon: const Icon(Icons.qr_code_scanner),
          label: const Text('Pindai label batch sampel'),
        ),
        if (l.isEmpty) const Text('Belum ada sampel bulan ini. Minta admin mengambil sampel dari web (menu Data bulanan).', style: TextStyle(color: Warna.abu)),
        for (final e in perPeriode.entries) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '${_namaPeriode(e.key)} · dicek ${e.value.where((u) => u.tertelusur != null).length} dari ${e.value.length}'
              ' · tertelusur ${e.value.where((u) => u.tertelusur == true).length}'
              '${e.value.first.terkunci ? ' · terkunci' : ''}',
              key: Key('ringkasTelusur_${e.key}'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          for (final u in e.value)
            Card(
              child: ListTile(
                key: Key('telusur_${u.kode}'),
                onTap: () => _buka(context, u),
                leading: Icon(
                  u.tertelusur == null ? Icons.radio_button_unchecked : (u.tertelusur! ? Icons.check_circle_outline : Icons.highlight_off),
                  color: u.tertelusur == null ? Warna.abu : (u.tertelusur! ? Warna.teal : Warna.merah),
                ),
                title: Text('Batch ${u.kode} · ${u.komoditas.label} ${u.kelas.kode}'),
                subtitle: Text(
                  [
                    '${u.transaksi.length} transaksi${u.tanggalKirim == null ? '' : ' · kirim ${formatTanggal(u.tanggalKirim!)}'}',
                    if (u.tertelusur == false && u.catatan != null) u.catatan!,
                    if (u.galat != null) pesanTolak(u.galat),
                  ].join('\n'),
                ),
                trailing: u.tertelusur == null ? const Icon(Icons.chevron_right) : LabelKirim(u.kirim),
              ),
            ),
        ],
      ],
    );
  }
}

/// Rincian satu batch sampel: rantai tiap transaksi sampai petani & lahan, lalu hasil pemeriksaan.
class LayarUjiTelusur extends StatefulWidget {
  const LayarUjiTelusur({super.key, required this.state, required this.u});
  final AppState state;
  final UjiTelusurV u;

  @override
  State<LayarUjiTelusur> createState() => _LayarUjiTelusurState();
}

class _LayarUjiTelusurState extends State<LayarUjiTelusur> {
  late bool? _ya = widget.u.tertelusur;
  late final _catatan = TextEditingController(text: widget.u.catatan);
  String? _galat;

  Future<void> _simpan() async {
    if (_ya == null) {
      setState(() => _galat = 'Pilih hasil: tertelusur atau tidak.');
      return;
    }
    if (_ya == false && _catatan.text.trim().length < 3) {
      setState(() => _galat = 'Tulis mengapa tidak tertelusur (mis. petani tidak dikenal di desa, lahan tidak ada).');
      return;
    }
    await widget.state.data.catatUjiTelusur(widget.u, tertelusur: _ya!, catatan: _catatan.text);
    widget.state.sinkron();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.u;
    return Scaffold(
      appBar: AppBar(title: Text('Telusur batch ${u.kode}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '${u.komoditas.label} ${u.kelas.kode} · ${u.transaksi.length} transaksi'
            '${u.tanggalKirim == null ? '' : ' · kirim ${formatTanggal(u.tanggalKirim!)} ke ${u.tujuan}'}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Card(
            color: u.terlacakSistem ? Warna.tealMuda : Warna.kuning,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                u.terlacakSistem
                    ? 'Data sistem lengkap: semua transaksi punya petani, desa, dan lahan. Pastikan di lapangan (tanya petani/pengumpul).'
                    : 'Data sistem tidak lengkap: ada transaksi tanpa lahan atau desa. Periksa dan catat.',
                key: const Key('terlacakSistem'),
                style: TextStyle(color: u.terlacakSistem ? Warna.teal : Warna.kuningTua),
              ),
            ),
          ),
          JudulBagian('Rantai transaksi'),
          for (final t in u.transaksi)
            Card(
              child: ListTile(
                key: Key('rantai_${t.kodeStruk}'),
                leading: Icon(t.lengkap ? Icons.link : Icons.link_off, color: t.lengkap ? Warna.teal : Warna.merah),
                title: Text('Struk ${t.kodeStruk} · ${formatKg(t.beratGram)}'),
                subtitle: Text(
                  'Pengumpul ${t.pengumpul}\n'
                  'Petani ${t.petani}${t.petaniKode == null ? '' : ' (${t.petaniKode})'} · ${t.desa ?? 'desa ?'}\n'
                  '${t.lahanHa == null ? 'Lahan ${u.komoditas.label.toLowerCase()} tidak tercatat' : 'Lahan ${u.komoditas.label.toLowerCase()} ${'${t.lahanHa}'.replaceAll('.', ',')} ha'}',
                ),
              ),
            ),
          if (u.terkunci)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('Bulan ini sudah dikunci admin; hasil tidak bisa diubah.', style: TextStyle(color: Warna.kuningTua)),
            )
          else ...[
            JudulBagian('Hasil pemeriksaan'),
            PilihChip<bool>(
              awalanKunci: 'hasilTelusur_',
              pilihan: const [true, false],
              label: (b) => b ? 'Tertelusur sampai petani & lahan' : 'Tidak tertelusur',
              terpilih: _ya,
              onPilih: (b) => setState(() => _ya = b),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('catatanTelusur'),
              controller: _catatan,
              maxLength: 300,
              decoration: InputDecoration(labelText: _ya == false ? 'Mengapa tidak tertelusur (wajib)' : 'Catatan (opsional)'),
            ),
            if (_galat != null)
              Text(
                _galat!,
                key: const Key('galatTelusur'),
                style: const TextStyle(color: Warna.merah),
              ),
            const SizedBox(height: 12),
            FilledButton(key: const Key('simpanTelusur'), onPressed: _simpan, child: const Text('Simpan hasil')),
          ],
        ],
      ),
    );
  }
}
