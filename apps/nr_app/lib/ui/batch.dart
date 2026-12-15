import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nr_core/nr_core.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../data/backend.dart';
import '../state/app_state.dart';
import '../state/data_lapangan.dart';
import 'tema.dart';
import 'umum.dart';

/// Tab gudang "Batch" (F11, F12): susun batch dari transaksi yang sudah diterima, label QR, kirim.
/// Satu komoditas & kelas per batch. Draf bisa diubah/dibatalkan; setelah dikirim terkunci dan stok berkurang.
class LayarBatch extends StatelessWidget {
  const LayarBatch({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final d = state.data;
    final grup = <(Komoditas, Kelas), List<BatchTrxV>>{};
    for (final t in d.siapBatch) {
      if (t.komoditas != null && t.kelas != null) grup.putIfAbsent((t.komoditas!, t.kelas!), () => []).add(t);
    }
    return ListView(
      key: const Key('layarBatch'),
      padding: const EdgeInsets.all(16),
      children: [
        FilledButton.icon(
          key: const Key('susunBatch'),
          onPressed: grup.isEmpty ? null : () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => FormBatch(state: state))),
          icon: const Icon(Icons.add_box_outlined),
          label: const Text('Susun batch baru'),
        ),
        const SizedBox(height: 8),
        Text(
          grup.isEmpty
              ? 'Belum ada transaksi yang siap dibatch. Terima (timbang ulang) kiriman pengumpul dulu.'
              : 'Siap dibatch: ${[for (final e in grup.entries) '${e.key.$1.label} ${e.key.$2.kode} · ${e.value.length} transaksi'].join(' · ')}',
          key: const Key('ringkasSiapBatch'),
          style: const TextStyle(color: Warna.abu, fontSize: 13),
        ),
        JudulBagian('Batch · ${d.batch.length}'),
        if (d.batch.isEmpty) const Text('Belum ada batch.', style: TextStyle(color: Warna.abu)),
        for (final b in d.batch) _KartuBatch(state: state, b: b),
      ],
    );
  }
}

class _KartuBatch extends StatelessWidget {
  const _KartuBatch({required this.state, required this.b});
  final AppState state;
  final BatchV b;

  @override
  Widget build(BuildContext context) => Card(
    key: Key('batch_${b.kode}'),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Batch ${b.kode} · ${b.komoditas.label} ${b.kelas.kode}', style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              LabelKirim(b.kirim),
            ],
          ),
          Text('${b.transaksi.length} transaksi · tercatat ${formatKg(b.beratTercatatGram)}'),
          Text(
            b.draf
                ? 'Draf, belum dikirim${b.catatan == null ? '' : ' · ${b.catatan}'}'
                : 'Dikirim ${formatTanggal(b.tanggalKirim!)} ke ${b.tujuan} · ${b.angkutan} · timbang ${formatKg(b.beratKirimGram!)}'
                      '${b.selisihPersen == null ? '' : ' (selisih ${b.selisihPersen!.toStringAsFixed(1).replaceAll('.', ',')}%)'}',
            style: TextStyle(color: b.draf ? Warna.kuningTua : Warna.teal, fontSize: 13),
          ),
          if (b.galat != null) Text(pesanTolak(b.galat), style: const TextStyle(color: Warna.merah, fontSize: 13)),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 4,
            children: [
              TextButton.icon(
                key: Key('label_${b.kode}'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => LabelBatch(b: b, tautan: state.parameter.tautanBatch(b.kode)),
                  ),
                ),
                icon: const Icon(Icons.qr_code_2),
                label: const Text('Label QR'),
              ),
              if (b.draf) ...[
                TextButton(
                  key: Key('ubah_${b.kode}'),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => FormBatch(state: state, b: b),
                    ),
                  ),
                  child: const Text('Ubah'),
                ),
                TextButton(key: Key('batal_${b.kode}'), onPressed: () => _batal(context), child: const Text('Batalkan')),
                FilledButton(
                  key: Key('kirim_${b.kode}'),
                  style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => FormKirimBatch(state: state, b: b),
                    ),
                  ),
                  child: const Text('Kirim'),
                ),
              ],
            ],
          ),
        ],
      ),
    ),
  );

  Future<void> _batal(BuildContext context) async {
    final c = TextEditingController();
    final al = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Batalkan batch ${b.kode}?'),
        content: TextField(
          key: const Key('alasanBatal'),
          controller: c,
          decoration: const InputDecoration(labelText: 'Alasan (tercatat)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Tidak')),
          FilledButton(
            key: const Key('okBatal'),
            style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
            onPressed: () => c.text.trim().length >= 3 ? Navigator.pop(d, c.text.trim()) : null,
            child: const Text('Batalkan'),
          ),
        ],
      ),
    );
    if (al == null) return;
    await state.data.batalBatch(b, al);
    state.sinkron();
  }
}

/// Menyusun / mengubah batch draf: pilih komoditas+kelas lalu transaksi yang sudah diterima gudang.
class FormBatch extends StatefulWidget {
  const FormBatch({super.key, required this.state, this.b});
  final AppState state;
  final BatchV? b;

  @override
  State<FormBatch> createState() => _FormBatchState();
}

class _FormBatchState extends State<FormBatch> {
  late (Komoditas, Kelas)? _jenis = widget.b == null ? null : (widget.b!.komoditas, widget.b!.kelas);
  late final Set<String> _pilih = {for (final t in widget.b?.transaksi ?? const <BatchTrxV>[]) t.id};
  late final _catatan = TextEditingController(text: widget.b?.catatan);
  String? _galat;

  List<BatchTrxV> get _calon {
    final j = _jenis;
    if (j == null) return const [];
    return [
      ...?widget.b?.transaksi,
      for (final t in widget.state.data.siapBatch)
        if (t.komoditas == j.$1 && t.kelas == j.$2) t,
    ];
  }

  Future<void> _simpan() async {
    if (_jenis == null || _pilih.isEmpty) {
      setState(() => _galat = 'Pilih komoditas & kelas, lalu minimal satu transaksi.');
      return;
    }
    final d = widget.state.data;
    final b = await d.simpanBatch(
      id: widget.b?.id,
      kode: widget.b?.kode,
      komoditas: _jenis!.$1,
      kelas: _jenis!.$2,
      transaksiIds: [
        for (final t in _calon)
          if (_pilih.contains(t.id)) t.id,
      ],
      catatan: _catatan.text,
    );
    widget.state.sinkron();
    if (!mounted) return;
    if (widget.b == null) {
      await Navigator.pushReplacement(
        context,
        MaterialPageRoute<void>(
          builder: (_) => LabelBatch(b: b, tautan: widget.state.parameter.tautanBatch(b.kode)),
        ),
      );
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final jenis = <(Komoditas, Kelas)>{
      for (final t in widget.state.data.siapBatch)
        if (t.komoditas != null && t.kelas != null) (t.komoditas!, t.kelas!),
    }.toList();
    final calon = _calon;
    final gram = calon.where((t) => _pilih.contains(t.id)).fold(0, (s, t) => s + t.beratGram);
    return Scaffold(
      appBar: AppBar(title: Text(widget.b == null ? 'Susun batch' : 'Ubah batch ${widget.b!.kode}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const JudulBagian('Komoditas & kelas (satu per batch)'),
          if (widget.b != null)
            Text('${widget.b!.komoditas.label} kelas ${widget.b!.kelas.kode}', style: const TextStyle(fontWeight: FontWeight.w600))
          else
            PilihChip<(Komoditas, Kelas)>(
              awalanKunci: 'jenisBatch_',
              pilihan: jenis,
              label: (j) => '${j.$1.label} ${j.$2.kode}',
              terpilih: _jenis,
              onPilih: (j) => setState(() {
                _jenis = j;
                _pilih.clear();
              }),
            ),
          if (_jenis != null) ...[
            Row(
              children: [
                Expanded(child: JudulBagian('Transaksi · ${_pilih.length} dipilih · ${formatKg(gram)}')),
                TextButton(
                  key: const Key('pilihSemua'),
                  onPressed: () => setState(() => _pilih.addAll(calon.map((t) => t.id))),
                  child: const Text('Pilih semua'),
                ),
              ],
            ),
            for (final t in calon)
              CheckboxListTile(
                key: Key('pilih_${t.kodeStruk}'),
                value: _pilih.contains(t.id),
                onChanged: (v) => setState(() => v! ? _pilih.add(t.id) : _pilih.remove(t.id)),
                title: Text('Struk ${t.kodeStruk} · ${formatKg(t.beratGram)}'),
                subtitle: Text(t.pengumpul),
                contentPadding: EdgeInsets.zero,
              ),
          ],
          TextField(
            key: const Key('catatanBatch'),
            controller: _catatan,
            maxLength: 200,
            decoration: const InputDecoration(labelText: 'Catatan (opsional, mis. jumlah karung)'),
          ),
          if (_galat != null)
            Text(
              _galat!,
              key: const Key('galatBatch'),
              style: const TextStyle(color: Warna.merah),
            ),
          const SizedBox(height: 12),
          FilledButton(key: const Key('simpanBatch'), onPressed: _simpan, child: Text(widget.b == null ? 'Simpan & tampilkan label' : 'Simpan perubahan')),
        ],
      ),
    );
  }
}

/// Pengiriman batch (F12): timbang saat kirim, tujuan, angkutan, tanggal. Setelah dikirim terkunci.
class FormKirimBatch extends StatefulWidget {
  const FormKirimBatch({super.key, required this.state, required this.b});
  final AppState state;
  final BatchV b;

  @override
  State<FormKirimBatch> createState() => _FormKirimBatchState();
}

class _FormKirimBatchState extends State<FormKirimBatch> {
  final _tujuan = TextEditingController();
  final _angkutan = TextEditingController();
  final _berat = TextEditingController();
  late DateTime _tanggal = widget.state.sekarang();
  String? _galat;

  Future<void> _kirim() async {
    final b = widget.b;
    final d = widget.state.data;
    final gram = bacaKg(_berat.text);
    final stok = d.stokGram(b.komoditas, b.kelas);
    final g = _tujuan.text.trim().length < 3
        ? 'Isi tujuan kirim (min. 3 huruf).'
        : _angkutan.text.trim().length < 2
        ? 'Isi angkutan (mis. truk + nomor polisi).'
        : gram == null || gram <= 0
        ? 'Isi berat timbang saat kirim.'
        : gram > stok
        ? 'Stok ${b.komoditas.label} ${b.kelas.kode} di gudang hanya ${formatKg(stok)}.'
        : null;
    if (g != null) {
      setState(() => _galat = g);
      return;
    }
    final selisih = selisihTimbangPersen(tercatatGram: b.beratTercatatGram, timbangUlangGram: gram!);
    final ya = await showDialog<bool>(
      context: context,
      builder: (dc) => AlertDialog(
        title: Text('Kirim batch ${b.kode}?'),
        content: Text(
          'Setelah dikirim batch terkunci dan stok berkurang ${formatKg(gram)}.'
          '${selisih > widget.state.parameter.ambangSelisihTimbangPersen ? '\n\nSelisih dengan berat tercatat ${selisih.toStringAsFixed(1).replaceAll('.', ',')}% (akan ditandai).' : ''}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dc, false), child: const Text('Periksa lagi')),
          FilledButton(
            key: const Key('yakinKirim'),
            style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
            onPressed: () => Navigator.pop(dc, true),
            child: const Text('Kirim'),
          ),
        ],
      ),
    );
    if (ya != true) return;
    await d.kirimBatch(b, tujuan: _tujuan.text, angkutan: _angkutan.text, tanggal: _tanggal, beratGram: gram);
    widget.state.sinkron();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.b;
    return Scaffold(
      appBar: AppBar(title: Text('Kirim batch ${b.kode}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('${b.komoditas.label} ${b.kelas.kode} · ${b.transaksi.length} transaksi · tercatat ${formatKg(b.beratTercatatGram)}'),
          const JudulBagian('Tujuan'),
          TextField(
            key: const Key('tujuanKirim'),
            controller: _tujuan,
            decoration: const InputDecoration(hintText: 'mis. PT Rempah Ekspor, Ambon'),
          ),
          const JudulBagian('Angkutan'),
          TextField(
            key: const Key('angkutanKirim'),
            controller: _angkutan,
            decoration: const InputDecoration(hintText: 'mis. Truk DE 1234 AB'),
          ),
          const JudulBagian('Tanggal kirim'),
          OutlinedButton.icon(
            key: const Key('tanggalKirim'),
            onPressed: () async {
              final h = widget.state.sekarang();
              final t = await showDatePicker(
                context: context,
                initialDate: _tanggal,
                firstDate: h.subtract(const Duration(days: 14)),
                lastDate: h.add(const Duration(days: 1)),
              );
              if (t != null) setState(() => _tanggal = t);
            },
            icon: const Icon(Icons.event),
            label: Text(formatTanggal(_tanggal)),
          ),
          const JudulBagian('Berat timbang saat kirim'),
          TextField(
            key: const Key('beratKirim'),
            controller: _berat,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
            decoration: const InputDecoration(suffixText: 'kg', hintText: '0,0'),
          ),
          if (_galat != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _galat!,
                key: const Key('galatKirim'),
                style: const TextStyle(color: Warna.merah),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton(key: const Key('simpanKirim'), onPressed: _kirim, child: const Text('Kirim batch')),
        ],
      ),
    );
  }
}

/// Label QR batch di layar (pengganti cetak di HP): ditunjukkan/difoto, atau dicetak dari web koperasi.
/// QR hanya berisi "NRB1:KODE" — tanpa nama petani, berat, atau harga.
class LabelBatch extends StatelessWidget {
  const LabelBatch({super.key, required this.b, this.tautan});
  final BatchV b;

  /// Alamat portal eksportir untuk batch ini (parameter alamat_portal); null = belum diisi admin, tidak ditampilkan.
  final String? tautan;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Label batch')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          key: const Key('labelBatch'),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                const Text('NusaRempah · Label batch', style: TextStyle(color: Warna.abu)),
                const SizedBox(height: 12),
                QrImageView(data: b.isiQr, size: 220, backgroundColor: Colors.white),
                const SizedBox(height: 8),
                Text(
                  b.kode,
                  style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: 3, fontFamily: 'monospace'),
                ),
                const SizedBox(height: 8),
                Text('${b.komoditas.label} kelas ${b.kelas.kode}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                Text('${b.transaksi.length} transaksi · tercatat ${formatKg(b.beratTercatatGram)}'),
                Text(b.draf ? 'Draf · disusun ${formatTanggal(b.waktu)}' : 'Dikirim ${formatTanggal(b.tanggalKirim!)} · ${b.tujuan}'),
                if (tautan != null) ...[
                  const SizedBox(height: 10),
                  const Text('Telusuri asal batch:', style: TextStyle(color: Warna.abu, fontSize: 13)),
                  SelectableText(
                    tautan!,
                    key: const Key('tautanPortal'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Tunjukkan atau foto label ini untuk ditempel di karung. Untuk label kertas, cetak dari web koperasi: menu Batch → Label.',
          style: TextStyle(color: Warna.abu, fontSize: 13),
        ),
      ],
    ),
  );
}
