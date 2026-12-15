import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nr_core/nr_core.dart';

import '../data/backend.dart';
import '../state/app_state.dart';
import '../state/data_lapangan.dart';
import 'pindai_qr.dart';
import 'tema.dart';
import 'umum.dart';

String _persen(double p) => p.toStringAsFixed(1).replaceAll('.', ',');

/// Bagian di tab mutu (F8): batch terkirim dan hasil penerimaan pembeli (diterima / turun kelas / ditolak + alasan).
class BagianPenerimaanPembeli extends StatelessWidget {
  const BagianPenerimaanPembeli({super.key, required this.state});
  final AppState state;

  void _buka(BuildContext context, BatchV b) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => FormPenerimaanPembeli(state: state, b: b),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final d = state.data;
    final terkirim = d.batch.where((b) => b.status == 'dikirim' && b.beratKirimGram != null).toList();
    final belum = terkirim.where((b) => d.penerimaanPembeli[b.id] == null).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        JudulBagian('Penerimaan pembeli · ${terkirim.length} batch terkirim${belum == 0 ? '' : ' · $belum belum dicatat'}'),
        const Text(
          'Catat hasil dari surat/nota pembeli: berat diterima, turun kelas, ditolak, dan alasannya. '
          'Dipakai untuk indikator penolakan mutu.',
          style: TextStyle(color: Warna.abu, fontSize: 13),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('pindaiBatch'),
          onPressed: terkirim.isEmpty
              ? null
              : () async {
                  final v = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const LayarPindaiQr.batch()));
                  if (v == null || !context.mounted) return;
                  final b = terkirim.where((b) => b.isiQr == v).firstOrNull;
                  if (b == null) {
                    pesanSingkat(context, 'Batch ${v.substring(5)} tidak ada di daftar batch terkirim HP ini. Sinkron dulu.');
                    return;
                  }
                  _buka(context, b);
                },
          icon: const Icon(Icons.qr_code_scanner),
          label: const Text('Pindai label batch'),
        ),
        if (terkirim.isEmpty) const Text('Belum ada batch terkirim (90 hari).', style: TextStyle(color: Warna.abu)),
        for (final b in terkirim) _KartuPenerimaan(b: b, p: d.penerimaanPembeli[b.id], onTap: () => _buka(context, b)),
      ],
    );
  }
}

class _KartuPenerimaan extends StatelessWidget {
  const _KartuPenerimaan({required this.b, required this.p, required this.onTap});
  final BatchV b;
  final PenerimaanPembeliV? p;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = this.p;
    final kirim = b.beratKirimGram!;
    return Card(
      child: ListTile(
        key: Key('terima_${b.kode}'),
        onTap: onTap,
        leading: Icon(
          p == null ? Icons.pending_actions : Icons.fact_check_outlined,
          color: p == null ? Warna.kuningTua : (p.persen(kirim) > 5 ? Warna.merah : Warna.teal),
        ),
        title: Text('Batch ${b.kode} · ${b.komoditas.label} ${b.kelas.kode}'),
        subtitle: Text(
          [
            'Kirim ${formatTanggal(b.tanggalKirim!)} · ${formatKg(kirim)} · ${b.tujuan}',
            if (p == null)
              'Belum dicatat'
            else ...[
              'Diterima ${formatKg(p.diterimaGram)} · turun kelas ${formatKg(p.turunKelasGram)} · ditolak ${formatKg(p.ditolakGram)}'
                  ' (${_persen(p.persen(kirim))}%)${p.dikoreksi ? ' · dikoreksi' : ''}',
              if (p.alasan.isNotEmpty) 'Alasan: ${p.alasan.entries.map((e) => '${e.key.label} ${formatKg(e.value)}').join(', ')}',
              if (p.galat != null) pesanTolak(p.galat),
            ],
          ].join('\n'),
        ),
        trailing: p == null ? const Icon(Icons.chevron_right) : LabelKirim(p.kirim),
      ),
    );
  }
}

/// Form hasil penerimaan pembeli. Bila sudah ada catatan, form ini membuat koreksi (entri baru, wajib alasan koreksi).
class FormPenerimaanPembeli extends StatefulWidget {
  const FormPenerimaanPembeli({super.key, required this.state, required this.b});
  final AppState state;
  final BatchV b;

  @override
  State<FormPenerimaanPembeli> createState() => _FormPenerimaanPembeliState();
}

class _FormPenerimaanPembeliState extends State<FormPenerimaanPembeli> {
  late final PenerimaanPembeliV? _lama = widget.state.data.penerimaanPembeli[widget.b.id];
  late final _diterima = TextEditingController();
  late final _turun = TextEditingController();
  late final _tolak = TextEditingController();
  late final _alasan = {for (final a in AlasanMutu.values) a: TextEditingController()};
  final _catatan = TextEditingController();
  final _koreksi = TextEditingController();
  String? _galat;

  bool get _koreksiMode => _lama != null && _lama.kirim == StatusKirim.terkirim;

  int _g(TextEditingController c) => c.text.trim().isEmpty ? 0 : (bacaKg(c.text) ?? -1);

  @override
  void initState() {
    super.initState();
    String kg(int g) => g == 0 ? '' : formatKg(g).replaceAll(' kg', '');
    final l = _lama;
    if (l != null) {
      _diterima.text = kg(l.diterimaGram);
      _turun.text = kg(l.turunKelasGram);
      _tolak.text = kg(l.ditolakGram);
      for (final e in l.alasan.entries) {
        _alasan[e.key]!.text = kg(e.value);
      }
    }
  }

  Future<void> _simpan() async {
    final b = widget.b;
    final kirim = b.beratKirimGram!;
    final terima = _diterima.text.trim().isEmpty ? -1 : _g(_diterima);
    final turun = _g(_turun), tolak = _g(_tolak);
    final alasan = {for (final e in _alasan.entries) e.key: _g(e.value)};
    final jumlahAlasan = alasan.values.fold(0, (s, v) => s + v);
    final g = terima < 0 || turun < 0 || tolak < 0 || alasan.values.any((v) => v < 0)
        ? 'Isi berat diterima (kg). Kosongkan turun kelas/ditolak bila tidak ada.'
        : terima + turun + tolak == 0
        ? 'Berat tidak boleh nol semua.'
        : (terima + turun + tolak - kirim).abs() > kirim * 0.10
        ? 'Jumlah ${formatKg(terima + turun + tolak)} terlalu jauh dari berat kirim ${formatKg(kirim)}. Periksa lagi.'
        : jumlahAlasan != turun + tolak
        ? 'Rincian alasan (${formatKg(jumlahAlasan)}) harus sama dengan turun kelas + ditolak (${formatKg(turun + tolak)}).'
        : _koreksiMode && _koreksi.text.trim().length < 3
        ? 'Isi alasan koreksi (mis. surat revisi dari pembeli).'
        : null;
    if (g != null) {
      setState(() => _galat = g);
      return;
    }
    await widget.state.data.catatPenerimaanPembeli(
      b,
      diterimaGram: terima,
      turunKelasGram: turun,
      ditolakGram: tolak,
      alasan: alasan,
      catatan: _catatan.text,
      alasanKoreksi: _koreksiMode ? _koreksi.text : null,
    );
    widget.state.sinkron();
    if (mounted) Navigator.pop(context);
  }

  Widget _kg(String kunci, TextEditingController c, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: TextField(
      key: Key(kunci),
      controller: c,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(labelText: label, suffixText: 'kg'),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final b = widget.b;
    final adaTolak = _g(_turun) > 0 || _g(_tolak) > 0;
    return Scaffold(
      appBar: AppBar(title: Text(_koreksiMode ? 'Koreksi penerimaan ${b.kode}' : 'Penerimaan pembeli ${b.kode}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '${b.komoditas.label} ${b.kelas.kode} · dikirim ${formatTanggal(b.tanggalKirim!)} ke ${b.tujuan} · ${formatKg(b.beratKirimGram!)}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          if (_koreksiMode)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Catatan lama tetap tersimpan; koreksi ini menggantikannya.', style: TextStyle(color: Warna.kuningTua, fontSize: 13)),
            ),
          const JudulBagian('Hasil dari pembeli'),
          _kg('diterimaPembeli', _diterima, 'Diterima sesuai kelas'),
          _kg('turunKelas', _turun, 'Turun kelas (opsional)'),
          _kg('ditolakPembeli', _tolak, 'Ditolak (opsional)'),
          if (adaTolak) ...[const JudulBagian('Alasan (kg per kategori)'), for (final a in AlasanMutu.values) _kg('alasanKg_${a.kode}', _alasan[a]!, a.label)],
          TextField(
            key: const Key('catatanPembeli'),
            controller: _catatan,
            maxLength: 200,
            decoration: const InputDecoration(labelText: 'Catatan (opsional, mis. nomor surat pembeli)'),
          ),
          if (_koreksiMode)
            TextField(
              key: const Key('alasanKoreksiPembeli'),
              controller: _koreksi,
              decoration: const InputDecoration(labelText: 'Alasan koreksi (tercatat)'),
            ),
          if (_galat != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _galat!,
                key: const Key('galatPembeli'),
                style: const TextStyle(color: Warna.merah),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton(key: const Key('simpanPembeli'), onPressed: _simpan, child: Text(_koreksiMode ? 'Simpan koreksi' : 'Simpan')),
        ],
      ),
    );
  }
}
