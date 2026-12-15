import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nr_core/nr_core.dart';

import '../api.dart';
import '../peramban/peramban.dart';
import '../sesi_web.dart';
import 'umum_web.dart';

String _kom(Object? k) => Komoditas.values.where((x) => x.kode == '$k').firstOrNull?.label ?? '$k';
String _tgl(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
Uint8List? _foto(Object? b64) => b64 == null ? null : base64Decode('$b64'.replaceAll(RegExp(r'\s'), ''));

/// Harga acuan berversi per komoditas & wilayah (P9), draf sebelum terbit, papan harga gudang
/// (F13), dan panduan foto kelas mutu (F7).
class HalamanHarga extends StatelessWidget {
  const HalamanHarga({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  Widget build(BuildContext context) {
    final kelola = sesi.punya('harga.kelola');
    return MuatData(
      muat: () async => (
        await sesi.api.rpc('daftar_harga'),
        await sesi.api.rpc('daftar_wilayah'),
        kelola ? await sesi.api.rpc('daftar_draf_harga') : const [],
        await sesi.api.rpc('panduan_mutu', {'p_sejak': null}),
      ),
      isi: (context, data, ulang) {
        final (h, w, dr, pm) = data as (dynamic, dynamic, dynamic, dynamic);
        final harga = baris(h), wilayah = baris(w), draf = baris(dr), panduan = baris(pm);
        String namaWilayah(Object? id) =>
            id == null ? 'Semua wilayah' : (wilayah.where((x) => x['id'] == id).map((x) => '${x['kecamatan']}').firstOrNull ?? 'Wilayah $id');
        final hariIni = DateTime.now();
        bool berlaku(Map<String, dynamic> x) =>
            !DateTime.parse('${x['berlaku_dari']}').isAfter(hariIni) &&
            !DateTime.parse('${x['berlaku_sampai']}').isBefore(DateTime(hariIni.year, hariIni.month, hariIni.day));

        Future<void> buatBaru() async {
          if (await showDialog<bool>(
                context: context,
                builder: (_) => DialogHarga(sesi: sesi, wilayah: wilayah),
              ) ==
              true) {
            ulang();
          }
        }

        Future<void> terbitDraf(Map<String, dynamic> d, {bool konfirmasi = false}) async {
          final al = await mintaAlasan(
            context,
            judul: 'Terbitkan draf ${_kom(d['komoditas'])} · ${namaWilayah(d['wilayah_id'])}?',
            isi: 'HP lapangan memakai harga ini saat sinkron. Harga terbit tidak bisa diubah, hanya diganti versi berikutnya.',
            tombol: 'Terbitkan',
          );
          if (al == null || !context.mounted) return;
          try {
            final r = await sesi.api.rpc('terbitkan_draf_harga', {'p_id': d['id'], 'p_alasan': al, 'p_konfirmasi': konfirmasi});
            if (context.mounted) pesan(context, 'Diterbitkan sebagai versi ${(r as Map)['versi']}.');
            ulang();
          } on GalatApi catch (e) {
            if (!context.mounted) return;
            if (e.kode == 'perlu_konfirmasi_harga' &&
                await konfirmasiYa(context, judul: 'Perubahan lebih dari 15%', isi: 'Harga draf ini berbeda > 15% dari harga yang berlaku. Tetap terbitkan?')) {
              if (context.mounted) await terbitDraf(d, konfirmasi: true);
            } else if (context.mounted) {
              pesan(context, pesanGalat(e));
            }
          }
        }

        Future<void> batalDraf(Map<String, dynamic> d) async {
          final al = await mintaAlasan(context, judul: 'Batalkan draf ini?', tombol: 'Batalkan draf');
          if (al == null) return;
          await sesi.api.rpc('batalkan_draf_harga', {'p_id': d['id'], 'p_alasan': al});
          ulang();
        }

        return Halaman(
          judul: 'Harga acuan',
          keterangan:
              'Harga per kg per kelas, bisa khusus per wilayah. Harga wilayah mengalahkan harga semua wilayah. '
              'Tidak boleh tumpang tindih; perubahan > 15% butuh konfirmasi kedua.',
          aksi: [
            OutlinedButton.icon(
              key: const Key('papanHarga'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => DialogPapanHarga(sesi: sesi, wilayah: wilayah),
              ),
              icon: const Icon(Icons.print_outlined),
              label: const Text('Papan harga gudang'),
            ),
            if (kelola) FilledButton.icon(key: const Key('terbitkanHarga'), onPressed: buatBaru, icon: const Icon(Icons.add), label: const Text('Harga baru')),
          ],
          isi: ListView(
            children: [
              if (draf.isNotEmpty) ...[
                Text('Draf menunggu terbit', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                for (final d in draf)
                  Card(
                    key: Key('draf_${d['id']}'),
                    child: ListTile(
                      title: Text(
                        '${_kom(d['komoditas'])} · ${namaWilayah(d['wilayah_id'])} · A ${rp(d['harga_a'])} / B ${rp(d['harga_b'])} / C ${rp(d['harga_c'])}',
                      ),
                      subtitle: Text(
                        'Berlaku ${formatTanggal(d['berlaku_dari'])} – ${formatTanggal(d['berlaku_sampai'])} · ${d['catatan'] ?? ''} · oleh ${d['dibuat_oleh']}',
                      ),
                      trailing: Wrap(
                        spacing: 8,
                        children: [
                          TextButton(key: Key('batalDraf_${d['id']}'), onPressed: () => batalDraf(d), child: const Text('Batalkan')),
                          FilledButton(key: Key('terbitDraf_${d['id']}'), onPressed: () => terbitDraf(d), child: const Text('Terbitkan')),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
              ],
              Text('Riwayat versi', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              SizedBox(
                height: 340,
                child: Tabel(
                  ekspor: EksporCsv(
                    sesi.api,
                    'harga',
                    kepala: const [
                      'Komoditas',
                      'Versi',
                      'Wilayah',
                      'Kelas A (Rp/kg)',
                      'Kelas B (Rp/kg)',
                      'Kelas C (Rp/kg)',
                      'Berlaku dari',
                      'Berlaku sampai',
                      'Berlaku sekarang',
                      'Oleh',
                    ],
                    baris: [
                      for (final x in harga)
                        [
                          x['komoditas'],
                          x['versi'],
                          namaWilayah(x['wilayah_id']),
                          x['harga_a'],
                          x['harga_b'],
                          x['harga_c'],
                          x['berlaku_dari'],
                          x['berlaku_sampai'],
                          berlaku(x) ? 'ya' : 'tidak',
                          x['dibuat_oleh'],
                        ],
                    ],
                  ),
                  kolom: const ['Komoditas', 'Versi', 'Wilayah', 'Kelas A', 'Kelas B', 'Kelas C', 'Berlaku', 'Status', 'Oleh'],
                  baris: [
                    for (final x in harga)
                      [
                        Text(_kom(x['komoditas'])),
                        Text('v${x['versi']}'),
                        Text(namaWilayah(x['wilayah_id'])),
                        Text(rp(x['harga_a'])),
                        Text(rp(x['harga_b'])),
                        Text(rp(x['harga_c'])),
                        Text('${formatTanggal(x['berlaku_dari'])} – ${formatTanggal(x['berlaku_sampai'])}'),
                        berlaku(x) ? const Lencana('Berlaku') : const Text('-'),
                        Text('${x['dibuat_oleh'] ?? '-'}'),
                      ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text('Panduan foto kelas mutu', style: Theme.of(context).textTheme.titleMedium),
              const Text(
                'Dipakai pengumpul & gudang saat menentukan kelas. Diunduh ke HP saat sinkron dan bisa dibuka tanpa sinyal.',
                style: TextStyle(color: Warna.abu),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final k in Komoditas.values)
                    for (final c in Kelas.values)
                      _KartuPanduan(
                        sesi: sesi,
                        komoditas: k,
                        kelas: c,
                        data: panduan.where((p) => p['komoditas'] == k.kode && p['kelas'] == c.kode).firstOrNull,
                        ulang: ulang,
                      ),
                ],
              ),
              const SizedBox(height: 24),
            ],
          ),
        );
      },
    );
  }
}

Future<bool> konfirmasiYa(BuildContext context, {required String judul, required String isi}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(judul),
        content: Text(isi),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          FilledButton(key: const Key('yaKonfirmasi'), onPressed: () => Navigator.pop(c, true), child: const Text('Ya, lanjutkan')),
        ],
      ),
    ) ??
    false;

class _KartuPanduan extends StatelessWidget {
  const _KartuPanduan({required this.sesi, required this.komoditas, required this.kelas, required this.data, required this.ulang});
  final SesiWeb sesi;
  final Komoditas komoditas;
  final Kelas kelas;
  final Map<String, dynamic>? data;
  final VoidCallback ulang;

  @override
  Widget build(BuildContext context) {
    final foto = _foto(data?['foto']);
    return SizedBox(
      width: 240,
      child: Card(
        key: Key('panduan_${komoditas.kode}_${kelas.kode}'),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (foto != null)
              Image.memory(foto, height: 140, fit: BoxFit.cover)
            else
              Container(
                height: 140,
                color: Warna.tealMuda,
                alignment: Alignment.center,
                child: const Text('Belum ada foto', style: TextStyle(color: Warna.abu)),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${komoditas.label} · Kelas ${kelas.kode}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text('${data?['ciri'] ?? 'Ciri belum diisi.'}', maxLines: 4, overflow: TextOverflow.ellipsis),
                  if (sesi.punya('harga.kelola'))
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        key: Key('ubahPanduan_${komoditas.kode}_${kelas.kode}'),
                        onPressed: () async {
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (_) => DialogPanduan(sesi: sesi, komoditas: komoditas, kelas: kelas, ciri: data?['ciri'] as String?),
                          );
                          if (ok == true) ulang();
                        },
                        child: const Text('Ubah'),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DialogPanduan extends StatefulWidget {
  const DialogPanduan({super.key, required this.sesi, required this.komoditas, required this.kelas, this.ciri});
  final SesiWeb sesi;
  final Komoditas komoditas;
  final Kelas kelas;
  final String? ciri;

  @override
  State<DialogPanduan> createState() => _DialogPanduanState();
}

class _DialogPanduanState extends State<DialogPanduan> {
  late final _ciri = TextEditingController(text: widget.ciri);
  final _alasan = TextEditingController();
  Uint8List? _foto;
  String? _galat;
  bool _sibuk = false;

  Future<void> _pilih() async {
    final b = await pilihGambar();
    if (b == null) return;
    final jpeg = b.length > 3 && b[0] == 0xff && b[1] == 0xd8 && b[2] == 0xff;
    final png = b.length > 4 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4e && b[3] == 0x47;
    setState(() {
      if (!jpeg && !png) {
        _galat = 'Pilih foto JPEG atau PNG.';
      } else if (b.length > 300000) {
        _galat = 'Foto terlalu besar (${(b.length / 1000).round()} KB). Maksimal 300 KB supaya ringan diunduh HP; perkecil dulu.';
      } else {
        _foto = b;
        _galat = null;
      }
    });
  }

  Future<void> _simpan() async {
    setState(() => _sibuk = true);
    try {
      await widget.sesi.api.rpc('simpan_panduan_mutu', {
        'p_komoditas': widget.komoditas.kode,
        'p_kelas': widget.kelas.kode,
        'p_ciri': _ciri.text.trim(),
        'p_foto_base64': _foto == null ? null : base64Encode(_foto!),
        'p_alasan': _alasan.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } on GalatApi catch (e) {
      setState(() => _galat = pesanGalat(e));
    } finally {
      if (mounted) setState(() => _sibuk = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Panduan ${widget.komoditas.label} kelas ${widget.kelas.kode}'),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('ciriPanduan'),
            controller: _ciri,
            maxLines: 3,
            maxLength: 600,
            decoration: const InputDecoration(labelText: 'Ciri kelas (kadar air, warna, ukuran, benda asing)'),
          ),
          Row(
            children: [
              OutlinedButton.icon(
                key: const Key('pilihFotoPanduan'),
                onPressed: _pilih,
                icon: const Icon(Icons.photo_outlined),
                label: Text(_foto == null ? 'Pilih foto contoh' : 'Ganti foto'),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _foto == null ? 'Tanpa foto baru: foto lama dipertahankan.' : 'Foto baru ${(_foto!.length / 1000).round()} KB',
                  style: const TextStyle(color: Warna.abu, fontSize: 13),
                ),
              ),
            ],
          ),
          if (_foto != null) Padding(padding: const EdgeInsets.only(top: 8), child: Image.memory(_foto!, height: 120)),
          const SizedBox(height: 8),
          TextField(
            key: const Key('alasanPanduan'),
            controller: _alasan,
            decoration: const InputDecoration(labelText: 'Alasan / dasar (mis. disahkan kepala mutu)'),
          ),
          if (_galat != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _galat!,
                key: const Key('galatPanduan'),
                style: const TextStyle(color: Warna.merah),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
      FilledButton(key: const Key('simpanPanduan'), onPressed: _sibuk ? null : _simpan, child: const Text('Simpan')),
    ],
  );
}

// ---------------------------------------------------------------- Harga baru
class DialogHarga extends StatefulWidget {
  const DialogHarga({super.key, required this.sesi, this.wilayah = const []});
  final SesiWeb sesi;
  final List<Map<String, dynamic>> wilayah;

  @override
  State<DialogHarga> createState() => _DialogHargaState();
}

class _DialogHargaState extends State<DialogHarga> {
  Komoditas _k = Komoditas.cengkeh;
  int? _wilayah; // null = semua wilayah
  final _a = TextEditingController(), _b = TextEditingController(), _c = TextEditingController(), _alasan = TextEditingController();
  // Server: versi baru mulai SETELAH versi terakhir (komoditas & wilayah yang sama) berakhir, dan wajib punya tanggal akhir.
  DateTime _dari = DateTime.now().add(const Duration(days: 1));
  late DateTime _sampai = _dari.add(const Duration(days: 30));
  bool _perluKonfirmasi = false, _konfirmasi = false;
  String? _galat;

  int? _angka(TextEditingController c) => int.tryParse(c.text.replaceAll(RegExp(r'\D'), ''));

  Future<void> _simpan({required bool draf}) async {
    final a = _angka(_a), b = _angka(_b), c = _angka(_c);
    if (a == null || b == null || c == null) return setState(() => _galat = 'Isi ketiga harga.');
    final m = periksaTabelHarga(a: a, b: b, c: c);
    if (m != null) return setState(() => _galat = pesanGalat(m));
    if (_alasan.text.trim().length < 3) return setState(() => _galat = 'Alasan / nomor keputusan wajib.');
    try {
      await widget.sesi.api.rpc('simpan_harga', {
        'p_komoditas': _k.kode,
        'p_wilayah': _wilayah,
        'p_a': a,
        'p_b': b,
        'p_c': c,
        'p_dari': _tgl(_dari),
        'p_sampai': _tgl(_sampai),
        'p_alasan': _alasan.text.trim(),
        'p_draf': draf,
        'p_konfirmasi': _konfirmasi,
      });
      if (mounted) {
        pesan(
          context,
          draf
              ? 'Draf harga ${_k.label} disimpan. Belum dipakai HP sampai diterbitkan.'
              : 'Harga ${_k.label} diterbitkan. HP lapangan menerimanya saat sinkron.',
        );
        Navigator.pop(context, true);
      }
    } on GalatApi catch (e) {
      setState(() {
        _perluKonfirmasi = e.kode == 'perlu_konfirmasi_harga' || _perluKonfirmasi;
        _galat = pesanGalat(e);
      });
    }
  }

  Widget _isian(String label, TextEditingController c, String k) => Expanded(
    child: TextField(
      key: Key(k),
      controller: c,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(labelText: label, prefixText: 'Rp'),
    ),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Harga acuan baru'),
    content: SizedBox(
      width: 540,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedButton<Komoditas>(
            segments: [for (final k in Komoditas.values) ButtonSegment(value: k, label: Text(k.label))],
            selected: {_k},
            onSelectionChanged: (s) => setState(() => _k = s.first),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int?>(
            key: const Key('wilayahHarga'),
            isExpanded: true,
            initialValue: _wilayah,
            decoration: const InputDecoration(labelText: 'Berlaku untuk'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Semua wilayah')),
              for (final w in widget.wilayah) DropdownMenuItem(value: (w['id'] as num).toInt(), child: Text('${w['kecamatan']} (${w['provinsi']}) saja')),
            ],
            onChanged: (v) => setState(() => _wilayah = v),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _isian('Kelas A /kg', _a, 'hargaA'),
              const SizedBox(width: 8),
              _isian('Kelas B /kg', _b, 'hargaB'),
              const SizedBox(width: 8),
              _isian('Kelas C /kg', _c, 'hargaC'),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    final t = await showDatePicker(
                      context: context,
                      firstDate: DateTime.now().subtract(const Duration(days: 1)),
                      lastDate: DateTime(2100),
                      initialDate: _dari,
                    );
                    if (t != null) {
                      setState(() {
                        _dari = t;
                        if (_sampai.isBefore(t)) _sampai = t.add(const Duration(days: 30));
                      });
                    }
                  },
                  child: Text('Berlaku dari ${formatTanggal(_dari)}'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    final t = await showDatePicker(context: context, firstDate: _dari, lastDate: DateTime(2100), initialDate: _sampai);
                    if (t != null) setState(() => _sampai = t);
                  },
                  child: Text('Sampai ${formatTanggal(_sampai)}'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('alasanHarga'),
            controller: _alasan,
            decoration: const InputDecoration(labelText: 'Alasan / no. keputusan pengurus'),
          ),
          if (_perluKonfirmasi)
            CheckboxListTile(
              key: const Key('konfirmasiHarga'),
              contentPadding: EdgeInsets.zero,
              value: _konfirmasi,
              onChanged: (v) => setState(() => _konfirmasi = v ?? false),
              title: const Text('Saya sudah memeriksa: perubahan lebih dari 15% ini memang benar.'),
            ),
          if (_galat != null)
            Text(
              _galat!,
              key: const Key('galatHarga'),
              style: const TextStyle(color: Warna.merah),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
      OutlinedButton(key: const Key('simpanDrafHarga'), onPressed: () => _simpan(draf: true), child: const Text('Simpan draf')),
      FilledButton(key: const Key('simpanHarga'), onPressed: () => _simpan(draf: false), child: const Text('Terbitkan')),
    ],
  );
}

// ---------------------------------------------------------------- Papan harga (F13)
class DialogPapanHarga extends StatefulWidget {
  const DialogPapanHarga({super.key, required this.sesi, required this.wilayah});
  final SesiWeb sesi;
  final List<Map<String, dynamic>> wilayah;

  @override
  State<DialogPapanHarga> createState() => _DialogPapanHargaState();
}

class _DialogPapanHargaState extends State<DialogPapanHarga> {
  late int? _w = widget.wilayah.isEmpty ? null : (widget.wilayah.first['id'] as num).toInt();
  Future<dynamic>? _f;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  void _muat() => _f = _w == null ? Future.value(const []) : widget.sesi.api.rpc('papan_harga', {'p_wilayah': _w});

  @override
  Widget build(BuildContext context) {
    final w = widget.wilayah.where((x) => x['id'] == _w).firstOrNull;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: DropdownButton<int?>(
                      key: const Key('wilayahPapan'),
                      value: _w,
                      isExpanded: true,
                      items: [
                        for (final x in widget.wilayah) DropdownMenuItem(value: (x['id'] as num).toInt(), child: Text('${x['gudang']} · ${x['kecamatan']}')),
                      ],
                      onChanged: (v) => setState(() {
                        _w = v;
                        _muat();
                      }),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(key: const Key('cetakPapan'), onPressed: cetakHalaman, icon: const Icon(Icons.print), label: const Text('Cetak')),
                ],
              ),
              const SizedBox(height: 16),
              FutureBuilder(
                future: _f,
                builder: (context, snap) {
                  if (snap.hasError) return Text(pesanGalat(snap.error!), style: const TextStyle(color: Warna.merah));
                  if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                  final papan = baris(snap.data);
                  return Container(
                    key: const Key('isiPapan'),
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      border: Border.all(color: Warna.navy, width: 2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('HARGA BELI KOPERASI HARI INI', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                        Text('${w?['gudang'] ?? ''} · ${w?['kecamatan'] ?? ''}, ${w?['provinsi'] ?? ''} · ${formatTanggal(DateTime.now())}'),
                        const SizedBox(height: 16),
                        if (papan.isEmpty) const Text('Belum ada harga berlaku untuk wilayah ini.'),
                        for (final p in papan) ...[
                          Text(
                            '${p['nama_komoditas']} (versi ${p['versi']})',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              for (final (k, v) in [('A', p['harga_a']), ('B', p['harga_b']), ('C', p['harga_c'])])
                                Expanded(
                                  child: Column(
                                    children: [
                                      Text('Kelas $k', style: const TextStyle(fontSize: 16)),
                                      Text('${rp(v)}/kg', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          Text(
                            'Berlaku ${formatTanggal(p['berlaku_dari'])} – ${formatTanggal(p['berlaku_sampai'])} · ${p['berlaku_untuk']}',
                            style: const TextStyle(color: Warna.abu),
                          ),
                          const SizedBox(height: 14),
                        ],
                        const Text('Harga di struk sama dengan papan ini. Ada perbedaan? Laporkan ke koperasi.', style: TextStyle(fontStyle: FontStyle.italic)),
                      ],
                    ),
                  );
                },
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: () => Navigator.pop(context), child: const Text('Tutup')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
