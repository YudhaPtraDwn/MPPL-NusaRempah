import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../data/backend.dart';
import '../state/app_state.dart';
import '../state/data_lapangan.dart';
import 'penerimaan_pembeli.dart';
import 'pindai_qr.dart';
import 'uji_telusur.dart';
import 'tema.dart';
import 'umum.dart';

/// Tab petugas mutu. F7 / Gate 3: cek ulang kelas sampel karung di gudang (kesesuaian grading ≥ 90%).
/// Pemeriksaan "buta": kelas dari pengumpul tidak ditampilkan sebelum hasil cek terkirim.
class TabMutu extends StatelessWidget {
  const TabMutu({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final d = state.data;
    final p = d.persenGrading;
    final dinilai = d.cekGrading.where((c) => c.cocok != null).length;
    return ListView(
      key: const Key('layarMutu'),
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: p != null && p < 90 ? Warna.kuning : Warna.tealMuda,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              p == null
                  ? 'Ambil sampel karung di gudang, pindai QR struknya, lalu tentukan kelasnya sendiri. Target kesesuaian dengan kelas pengumpul ≥ 90%.'
                  : 'Kesesuaian grading 30 hari: ${p.toStringAsFixed(0)}% dari $dinilai karung · target ≥ 90%.',
              key: const Key('ringkasGrading'),
              style: TextStyle(color: p != null && p < 90 ? Warna.kuningTua : Warna.teal),
            ),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const Key('cekGrading'),
          onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => FormCekGrading(state: state))),
          icon: const Icon(Icons.qr_code_scanner),
          label: const Text('Cek kelas karung'),
        ),
        JudulBagian('Hasil cek (30 hari) · ${d.cekGrading.length}'),
        if (d.cekGrading.isEmpty) const Text('Belum ada cek kelas.', style: TextStyle(color: Warna.abu)),
        for (final c in d.cekGrading)
          Card(
            child: ListTile(
              key: Key('cek_${c.kodeStruk}'),
              leading: Icon(
                c.cocok == null ? Icons.hourglass_empty : (c.cocok! ? Icons.check_circle_outline : Icons.highlight_off),
                color: c.cocok == null ? Warna.abu : (c.cocok! ? Warna.teal : Warna.merah),
              ),
              title: Text(
                c.cocok == null
                    ? 'Struk ${c.kodeStruk} · kelas cek ${c.kelasCek.kode}'
                    : 'Struk ${c.kodeStruk} · pengumpul ${c.kelasAwal!.kode} → cek ${c.kelasCek.kode}',
              ),
              subtitle: Text(
                [
                  if (c.pengumpul != null) '${c.pengumpul} · ${c.komoditas?.label ?? ''}',
                  if (c.alasan.isNotEmpty) 'Alasan: ${c.alasan.map((a) => a.label).join(', ')}',
                  formatTanggal(c.waktu),
                  if (c.status == StatusKirim.tertunda) 'Kelas pengumpul terlihat setelah terkirim',
                  if (c.galat != null) pesanTolak(c.galat),
                ].join('\n'),
              ),
              trailing: LabelKirim(c.status),
            ),
          ),
        const SizedBox(height: 12),
        BagianPenerimaanPembeli(state: state),
        const SizedBox(height: 16),
        BagianUjiTelusur(state: state),
      ],
    );
  }
}

class FormCekGrading extends StatefulWidget {
  const FormCekGrading({super.key, required this.state});
  final AppState state;

  @override
  State<FormCekGrading> createState() => _FormCekGradingState();
}

class _FormCekGradingState extends State<FormCekGrading> {
  final _kode = TextEditingController();
  Kelas? _kelas;
  final Set<AlasanMutu> _alasan = {};
  String? _galat;

  Future<void> _pindai() async {
    final v = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const LayarPindaiQr.struk()));
    if (v != null) setState(() => _kode.text = bersihkanKodeStruk(v));
  }

  Future<void> _simpan() async {
    final kode = bersihkanKodeStruk(_kode.text);
    final d = widget.state.data;
    final g = !kodeStrukSah(kode)
        ? 'Kode struk 10 huruf/angka. Pindai QR atau ketik dari struk.'
        : d.sudahDicekGrading(kode)
        ? 'Karung dengan struk ini sudah dicek.'
        : _kelas == null
        ? 'Pilih kelas hasil cek Anda.'
        : _kelas!.butuhAlasan && _alasan.isEmpty
        ? 'Kelas B/C wajib disertai alasan mutu.'
        : null;
    if (g != null) {
      setState(() => _galat = g);
      return;
    }
    await d.catatCekGrading(kodeStruk: kode, kelas: _kelas!, alasan: _alasan.toList());
    widget.state.sinkron();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Cek kelas karung')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Tentukan kelas menurut panduan mutu tanpa melihat struk. Kelas dari pengumpul baru tampil setelah hasil Anda terkirim.',
          style: TextStyle(color: Warna.abu),
        ),
        const JudulBagian('Kode struk'),
        TextField(
          key: const Key('kodeStrukCek'),
          controller: _kode,
          textCapitalization: TextCapitalization.characters,
          style: const TextStyle(fontSize: 20, letterSpacing: 2),
          decoration: InputDecoration(
            hintText: 'mis. KECPKBEH9C',
            suffixIcon: IconButton(key: const Key('pindaiStruk'), tooltip: 'Pindai QR struk', icon: const Icon(Icons.qr_code_scanner), onPressed: _pindai),
          ),
        ),
        const JudulBagian('Kelas hasil cek'),
        PilihChip<Kelas>(
          awalanKunci: 'kelasCek_',
          pilihan: Kelas.values,
          label: (k) => k.kode,
          terpilih: _kelas,
          onPilih: (k) => setState(() {
            _kelas = k;
            if (!k.butuhAlasan) _alasan.clear();
          }),
        ),
        if (_kelas?.butuhAlasan ?? false) ...[
          const JudulBagian('Alasan mutu (wajib)'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final a in AlasanMutu.values)
                FilterChip(
                  key: Key('alasanCek_${a.kode}'),
                  label: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Text(a.label, style: const TextStyle(fontSize: 15)),
                  ),
                  selected: _alasan.contains(a),
                  onSelected: (v) => setState(() => v ? _alasan.add(a) : _alasan.remove(a)),
                ),
            ],
          ),
        ],
        if (_galat != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _galat!,
              key: const Key('galatCek'),
              style: const TextStyle(color: Warna.merah),
            ),
          ),
        const SizedBox(height: 20),
        FilledButton(key: const Key('simpanCek'), onPressed: _simpan, child: const Text('Simpan hasil cek')),
      ],
    ),
  );
}
