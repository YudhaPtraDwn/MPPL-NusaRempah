import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:nr_core/nr_core.dart';

import '../data/backend.dart';
import '../state/app_state.dart';
import '../state/data_lapangan.dart';
import 'tema.dart';
import 'umum.dart';

/// Pengambil foto nota; bisa diganti di uji (kamera tidak ada di uji widget).
Future<Uint8List?> Function() ambilFotoNota = () async {
  final picker = ImagePicker();
  XFile? f;
  try {
    f = await picker.pickImage(source: ImageSource.camera, maxWidth: 1280, imageQuality: 55);
  } catch (_) {
    f = await picker.pickImage(source: ImageSource.gallery, maxWidth: 1280, imageQuality: 55);
  }
  return f?.readAsBytes();
};

String _tgl(DateTime t) => formatTanggal(t);

/// Tab gudang "Nota kertas" (P11): input nota masa transisi + pencocokan harian uji paralel.
class LayarNotaKertas extends StatelessWidget {
  const LayarNotaKertas({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final d = state.data;
    final ditutup = d.notaKertasDitutup;
    return ListView(
      key: const Key('layarNotaKertas'),
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: ditutup ? Warna.kuning : Warna.tealMuda,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              ditutup
                  ? 'Masa nota kertas berakhir ${_tgl(d.akhirNotaKertas)}. Input hanya dengan nomor pengecualian tertulis dari manajer.'
                  : 'Masa transisi: nota kertas diterima sampai ${_tgl(d.akhirNotaKertas)}. Foto nota wajib; harga mengikuti tanggal di nota.',
              key: const Key('infoAkhirNota'),
              style: TextStyle(color: ditutup ? Warna.kuningTua : Warna.teal),
            ),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const Key('inputNota'),
          onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => FormNotaKertas(state: state))),
          icon: const Icon(Icons.post_add),
          label: const Text('Input nota kertas'),
        ),
        JudulBagian('Cocokkan nota (uji paralel) · ${d.perluCocok.length}'),
        if (d.perluCocok.isEmpty)
          const Text('Tidak ada transaksi aplikasi bernomor nota yang menunggu dicocokkan.', style: TextStyle(color: Warna.abu))
        else
          const Text('Bandingkan dengan nota kertasnya: berat, kelas, dan petani harus sama.', style: TextStyle(color: Warna.abu, fontSize: 13)),
        for (final c in d.perluCocok)
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Nota ${c.noNota} · ${c.pengumpul}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text('${c.petani} · ${c.komoditas.label} ${c.kelas.kode} · ${formatKg(c.beratGram)} · ${formatTanggal(c.waktu)}'),
                  Text('Struk ${c.kodeStruk}', style: const TextStyle(color: Warna.abu, fontSize: 13)),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        key: Key('tidakCocok_${c.noNota}'),
                        onPressed: () async {
                          final cat = await _mintaCatatan(context, c);
                          if (cat == null) return;
                          await d.cocokkanNota(c.id, cocok: false, catatan: cat);
                          state.sinkron();
                        },
                        child: const Text('Tidak cocok'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        key: Key('cocok_${c.noNota}'),
                        style: FilledButton.styleFrom(minimumSize: const Size(96, 44)),
                        onPressed: () async {
                          await d.cocokkanNota(c.id, cocok: true);
                          state.sinkron();
                        },
                        child: const Text('Cocok'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        JudulBagian('Nota kertas diinput (60 hari) · ${d.notaKertas.length}'),
        if (d.notaKertas.isEmpty) const Text('Belum ada nota kertas.', style: TextStyle(color: Warna.abu)),
        for (final n in d.notaKertas)
          Card(
            child: ListTile(
              key: Key('nota_${n.noNota}'),
              title: Text('Nota ${n.noNota} · ${n.pengumpul}'),
              subtitle: Text(
                '${_tgl(n.tanggalNota)} · ${n.petani} · ${n.komoditas.label} ${n.kelas.kode} · ${formatKg(n.beratGram)}'
                '${n.total == null ? '' : ' · ${formatRupiah(n.total!)}'}\nKode struk ${n.kodeStruk}'
                '${n.pengecualian == null ? '' : ' · pengecualian ${n.pengecualian}'}'
                '${n.galat == null ? '' : '\n${pesanTolak(n.galat)}'}',
              ),
              isThreeLine: true,
              trailing: LabelKirim(n.status),
            ),
          ),
      ],
    );
  }

  Future<String?> _mintaCatatan(BuildContext context, CocokNotaV c) {
    final t = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Nota ${c.noNota} tidak cocok'),
        content: TextField(
          key: const Key('catatanTidakCocok'),
          controller: t,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Apa bedanya? (mis. nota 5,5 kg)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(
            key: const Key('simpanTidakCocok'),
            style: FilledButton.styleFrom(minimumSize: const Size(96, 44)),
            onPressed: () => t.text.trim().length < 3 ? null : Navigator.pop(ctx, t.text.trim()),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
  }
}

class FormNotaKertas extends StatefulWidget {
  const FormNotaKertas({super.key, required this.state});
  final AppState state;

  @override
  State<FormNotaKertas> createState() => _FormNotaKertasState();
}

class _FormNotaKertasState extends State<FormNotaKertas> {
  ({String id, String nama})? _pengumpul;
  PetaniV? _petani;
  Komoditas _komoditas = Komoditas.cengkeh;
  Kelas? _kelas;
  final _berat = TextEditingController(), _no = TextEditingController(), _kecuali = TextEditingController();
  late DateTime _tanggal = () {
    final h = widget.state.sekarang();
    return DateTime(h.year, h.month, h.day);
  }();
  String? _foto;
  String? _galat;
  bool _menyimpan = false;

  @override
  void initState() {
    super.initState();
    final p = widget.state.data.pengumpulWilayah;
    if (p.length == 1) _pengumpul = p.single;
  }

  Future<void> _ambilFoto() async {
    final b = await ambilFotoNota();
    if (b == null) return;
    if (b.length > 380000) return setState(() => _galat = 'Foto terlalu besar. Ambil ulang dari jarak sedikit lebih jauh.');
    setState(() {
      _foto = base64Encode(b);
      _galat = null;
    });
  }

  Future<void> _pilihTanggal() async {
    final h = widget.state.sekarang();
    final hariIni = DateTime(h.year, h.month, h.day);
    final t = await showDatePicker(
      context: context,
      initialDate: _tanggal,
      firstDate: hariIni.subtract(const Duration(days: 90)),
      lastDate: hariIni,
      helpText: 'Tanggal yang tertulis di nota',
    );
    if (t != null) setState(() => _tanggal = t);
  }

  Future<void> _simpan() async {
    final d = widget.state.data;
    final gram = bacaKg(_berat.text);
    final no = _no.text.trim().toUpperCase();
    String? g;
    if (_pengumpul == null) {
      g = 'Pilih pengumpul yang menulis nota.';
    } else if (_petani == null) {
      g = 'Pilih petani.';
    } else if (_kelas == null) {
      g = 'Pilih kelas mutu sesuai nota.';
    } else if (gram == null || gram <= 0) {
      g = 'Isi berat di nota dalam kg, contoh 12,5.';
    } else if (!RegExp(r'^[A-Z0-9/-]{1,20}$').hasMatch(no)) {
      g = 'Isi nomor nota (huruf, angka, / atau -).';
    } else if (d.notaSudahDipakai(_pengumpul!.id, no)) {
      g = pesanTolak('nota_ganda');
    } else if (_foto == null) {
      g = 'Foto nota wajib.';
    } else if (d.notaKertasDitutup && _kecuali.text.trim().length < 3) {
      g = 'Isi nomor pengecualian tertulis dari manajer.';
    }
    if (g != null) return setState(() => _galat = g);
    setState(() => _menyimpan = true);
    final kode = await d.inputNotaKertas(
      pengumpul: _pengumpul!,
      petani: _petani!,
      komoditas: _komoditas,
      kelas: _kelas!,
      beratGram: gram!,
      noNota: no,
      tanggalNota: _tanggal,
      fotoBase64: _foto!,
      pengecualian: d.notaKertasDitutup ? _kecuali.text : null,
    );
    widget.state.sinkron();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nota tersimpan'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Tulis kode ini di nota kertas supaya petani bisa memeriksanya di web koperasi:'),
            const SizedBox(height: 8),
            SelectableText(
              kode,
              key: const Key('kodeNotaBaru'),
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: 2),
            ),
          ],
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Selesai'))],
      ),
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.state.data;
    final harga = d.hargaBerlaku(_komoditas, _tanggal);
    final gram = bacaKg(_berat.text);
    final perKg = (harga != null && _kelas != null) ? harga.perKg(_kelas!) : null;
    final petani = d.petani.where((p) => p.status != StatusKirim.ditolak).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Input nota kertas')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            key: const Key('pengumpulNota'),
            initialValue: _pengumpul?.id,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Pengumpul (penulis nota)'),
            items: [for (final p in d.pengumpulWilayah) DropdownMenuItem(value: p.id, child: Text(p.nama))],
            onChanged: (v) => setState(() => _pengumpul = d.pengumpulWilayah.where((p) => p.id == v).firstOrNull),
          ),
          if (d.pengumpulWilayah.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('Daftar pengumpul belum ada. Sinkron dulu saat ada sinyal.', style: TextStyle(color: Warna.kuningTua)),
            ),
          const SizedBox(height: 12),
          Autocomplete<PetaniV>(
            key: const Key('petaniNota'),
            displayStringForOption: (p) => '${p.nama} · ${p.desa}',
            optionsBuilder: (v) {
              final q = v.text.trim().toLowerCase();
              return q.isEmpty ? petani.take(20) : petani.where((p) => p.nama.toLowerCase().contains(q) || (p.kode ?? '').toLowerCase().contains(q));
            },
            onSelected: (p) => setState(() => _petani = p),
            fieldViewBuilder: (context, c, f, _) => TextField(
              key: const Key('cariPetaniNota'),
              controller: c,
              focusNode: f,
              decoration: InputDecoration(
                labelText: 'Petani (ketik nama)',
                suffixIcon: _petani == null ? null : const Icon(Icons.check_circle, color: Warna.teal),
              ),
              onChanged: (_) {
                if (_petani != null) setState(() => _petani = null);
              },
            ),
          ),
          const JudulBagian('Isi nota'),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('noNota'),
                  controller: _no,
                  textCapitalization: TextCapitalization.characters,
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9/-]')), LengthLimitingTextInputFormatter(20)],
                  decoration: const InputDecoration(labelText: 'Nomor nota'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('tanggalNota'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
                  onPressed: _pilihTanggal,
                  icon: const Icon(Icons.event),
                  label: Text(_tgl(_tanggal)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          PilihChip<Komoditas>(pilihan: Komoditas.values, label: (k) => k.label, terpilih: _komoditas, onPilih: (k) => setState(() => _komoditas = k)),
          const SizedBox(height: 12),
          PilihChip<Kelas>(
            awalanKunci: 'kelasNota_',
            pilihan: Kelas.values,
            label: (k) => k.kode,
            terpilih: _kelas,
            onPilih: (k) => setState(() => _kelas = k),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('beratNota'),
            controller: _berat,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            decoration: const InputDecoration(labelText: 'Berat di nota', suffixText: 'kg'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const Key('fotoNota'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _ambilFoto,
            icon: Icon(_foto == null ? Icons.photo_camera_outlined : Icons.check_circle, color: _foto == null ? null : Warna.teal),
            label: Text(_foto == null ? 'Foto nota (wajib)' : 'Foto tersimpan · ambil ulang'),
          ),
          if (d.notaKertasDitutup) ...[
            const SizedBox(height: 12),
            TextField(
              key: const Key('pengecualianNota'),
              controller: _kecuali,
              decoration: const InputDecoration(labelText: 'Nomor pengecualian tertulis manajer'),
            ),
          ],
          const SizedBox(height: 12),
          Card(
            color: Warna.tealMuda,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  BarisInfo('Harga/kg (${_tgl(_tanggal)})', perKg != null ? formatRupiah(perKg) : (harga == null ? 'dihitung server' : 'pilih kelas')),
                  BarisInfo(
                    'Perkiraan nilai',
                    perKg != null && gram != null && gram > 0 ? formatRupiah(hitungTotal(beratGram: gram, hargaPerKg: perKg)) : '-',
                    tebal: true,
                  ),
                  const Text('Harga resmi dihitung server dari versi harga pada tanggal di nota.', style: TextStyle(fontSize: 12, color: Warna.abu)),
                ],
              ),
            ),
          ),
          if (_galat != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _galat!,
                key: const Key('galatNota'),
                style: const TextStyle(color: Warna.merah),
              ),
            ),
          const SizedBox(height: 16),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(key: const Key('simpanNota'), onPressed: _menyimpan ? null : _simpan, child: const Text('Simpan nota')),
        ),
      ),
    );
  }
}
