import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../api.dart';
import 'umum_web.dart';

/// Bukti mutu publik: enam bulan terkunci terakhir (persentase batch tertelusur, penolakan pembeli, batch terkirim).
class BuktiMutu extends StatelessWidget {
  const BuktiMutu({super.key, required this.api});
  final Api api;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: api.rpc('bukti_mutu'),
    builder: (context, s) {
      if (s.connectionState != ConnectionState.done) return const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator());
      final bulan = s.hasData && s.data is Map ? baris((s.data as Map)['bulan']) : const <Map<String, dynamic>>[];
      if (bulan.isEmpty) {
        return const Card(
          key: Key('buktiMutuKosong'),
          margin: EdgeInsets.zero,
          child: Padding(
            padding: EdgeInsets.all(18),
            child: Text('Belum ada bulan yang dikunci. Angka mutu tampil di sini setelah laporan bulan pertama disahkan.'),
          ),
        );
      }
      String persen(Object? v) => v == null ? '–' : '${(v as num).toStringAsFixed(1).replaceAll('.', ',')}%';
      final akhir = bulan.first;
      return Card(
        key: const Key('buktiMutu'),
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 24,
                runSpacing: 12,
                children: [
                  _Angka(persen(akhir['telusur_persen']), 'batch sampel tertelusur ke petani & lahan'),
                  _Angka(persen(akhir['penolakan_persen']), 'berat turun kelas / ditolak pembeli'),
                  _Angka('${akhir['batch_dikirim'] ?? 0}', 'batch dikirim'),
                ],
              ),
              const SizedBox(height: 6),
              Text('Bulan ${namaBulanTahun(akhir['periode'])}', style: const TextStyle(color: Warna.abu, fontSize: 13)),
              if (bulan.length > 1) ...[
                const Divider(height: 24),
                for (final b in bulan.skip(1))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '${namaBulanTahun(b['periode'])}: tertelusur ${persen(b['telusur_persen'])} · penolakan ${persen(b['penolakan_persen'])} · '
                      '${b['batch_dikirim'] ?? 0} batch',
                      style: const TextStyle(fontSize: 14),
                    ),
                  ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

class _Angka extends StatelessWidget {
  const _Angka(this.nilai, this.ket);
  final String nilai;
  final String ket;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 200,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          nilai,
          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: Warna.teal),
        ),
        Text(ket, style: const TextStyle(fontSize: 13)),
      ],
    ),
  );
}

const _namaBulan = ['Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'];
String namaBulanTahun(Object? v) {
  final d = DateTime.tryParse('$v');
  return d == null ? '-' : '${_namaBulan[d.month - 1]} ${d.year}';
}

const statusPermintaan = {
  'baru': 'Diterima, menunggu dihubungi',
  'dihubungi': 'Sedang dibahas dengan koperasi',
  'penawaran': 'Penawaran dikirim',
  'diterima': 'Diterima pembeli, menunggu konfirmasi',
  'nego': 'Pembeli minta nego',
  'sepakat': 'Sepakat',
  'batal': 'Dibatalkan',
};

/// Panel di katalog: minta penawaran (formulir) dan cek bukti penawaran dengan kode PP.
class PanelPenawaran extends StatefulWidget {
  const PanelPenawaran({super.key, required this.api});
  final Api api;

  @override
  State<PanelPenawaran> createState() => _PanelPenawaranState();
}

class _PanelPenawaranState extends State<PanelPenawaran> {
  final _kode = TextEditingController();
  Map<String, dynamic>? _hasil;
  String? _galat;
  bool _sibuk = false;

  Future<void> _cek([String? kode]) async {
    final k = (kode ?? _kode.text).trim();
    if (k.isEmpty) return;
    setState(() {
      _sibuk = true;
      _galat = null;
    });
    try {
      final r = Map<String, dynamic>.from(await widget.api.rpc('cek_permintaan', {'p_kode': k}) as Map);
      setState(() {
        _hasil = r['ada'] == true ? r : null;
        _galat = r['galat'] != null ? pesanGalat(GalatApi('${r['galat']}')) : (r['ada'] == true ? null : 'Kode tidak ditemukan. Periksa lagi kode PP Anda.');
      });
    } catch (e) {
      setState(() => _galat = pesanGalat(e));
    } finally {
      if (mounted) setState(() => _sibuk = false);
    }
  }

  Future<void> _minta() async {
    final r = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => DialogPermintaan(api: widget.api),
    );
    if (r == null) return;
    _kode.text = '${r['kode']}';
    setState(() {
      _hasil = {'ada': true, ...r};
      _galat = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context).textTheme;
    return Card(
      key: const Key('katalogPesan'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Minta penawaran', style: tema.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            const Text(
              'Harga dan jumlah tersedia mengikuti musim panen. Kirim kebutuhan Anda; bagian pemasaran koperasi di Ambon akan menghubungi '
              'dan mengirim penawaran resmi. Simpan kode PP yang Anda terima: itu bukti permintaan, dan dengan kode itu Anda bisa melihat '
              'penawaran koperasi beserta masa berlakunya.',
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  key: const Key('mintaPenawaran'),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                  onPressed: _minta,
                  icon: const Icon(Icons.request_quote_outlined),
                  label: const Text('Minta penawaran'),
                ),
                SizedBox(
                  width: 260,
                  child: TextField(
                    key: const Key('kodePenawaran'),
                    controller: _kode,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(labelText: 'Sudah punya kode PP?', hintText: 'PPXXXXXXXX'),
                    onSubmitted: (_) => _cek(),
                  ),
                ),
                OutlinedButton(
                  key: const Key('cekPenawaran'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                  onPressed: _sibuk ? null : _cek,
                  child: const Text('Cek bukti'),
                ),
              ],
            ),
            if (_galat != null) ...[const SizedBox(height: 12), Text(_galat!, style: const TextStyle(color: Warna.merah))],
            if (_hasil != null) ...[const SizedBox(height: 16), BuktiPenawaran(data: _hasil!, api: widget.api, diperbarui: (r) => setState(() => _hasil = r))],
          ],
        ),
      ),
    );
  }
}

/// Bukti permintaan dan (bila ada) penawaran koperasi. Tanpa kontak pembeli.
class BuktiPenawaran extends StatelessWidget {
  const BuktiPenawaran({super.key, required this.data, this.api, this.diperbarui});
  final Map<String, dynamic> data;

  /// Bila diisi, pembeli bisa membalas penawaran yang masih berlaku.
  final Api? api;
  final void Function(Map<String, dynamic>)? diperbarui;

  @override
  Widget build(BuildContext context) {
    final d = data;
    final pn = d['penawaran'] is Map ? Map<String, dynamic>.from(d['penawaran'] as Map) : null;
    final kedaluwarsa = pn?['kedaluwarsa'] == true;
    final status = '${d['status']}';
    return Container(
      key: const Key('buktiPenawaran'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: Warna.teal),
        borderRadius: BorderRadius.circular(10),
        color: Warna.tealMuda,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  '${d['kode']}',
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: 1.5, color: Warna.navy),
                ),
              ),
              Lencana(
                kedaluwarsa ? 'Penawaran kedaluwarsa' : (statusPermintaan[status] ?? status),
                latar: status == 'batal' || kedaluwarsa ? Warna.merahMuda : Warna.tealMuda,
                warna: status == 'batal' || kedaluwarsa ? Warna.merah : Warna.teal,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('${d['perusahaan']} (${d['negara']}) · dikirim ${formatTanggal(d['dibuat_pada'])}'),
          Text(
            '${Komoditas.dariKode('${d['komoditas']}').label} kelas ${d['kelas']} · ${_angka(d['jumlah_kg'])} kg · kirim ${namaBulanTahun(d['bulan_kirim'])}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          if (d['catatan'] != null) Text('Catatan Anda: ${d['catatan']}', style: const TextStyle(color: Warna.abu)),
          const Divider(height: 24),
          if (pn == null)
            const Text('Penawaran koperasi belum ada. Kami menghubungi kontak yang Anda isi paling lambat 3 hari kerja.')
          else
            Column(
              key: const Key('rincianPenawaran'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Penawaran koperasi: ${rp(pn['harga_per_kg'])} per kg', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                Text('Nilai total ${rp(pn['nilai'])} · berlaku sampai ${formatTanggal(pn['berlaku_sampai'])}'),
                Text('Ditawarkan ${formatTanggal(pn['ditawarkan_pada'])}', style: const TextStyle(color: Warna.abu)),
                if (pn['catatan'] != null) Text('Syarat: ${pn['catatan']}'),
              ],
            ),
          if (d['nego_sebelumnya'] is Map) ...[
            const SizedBox(height: 8),
            Text(
              key: const Key('negoSebelumnya'),
              'Permintaan nego Anda sebelumnya (${formatWaktu((d['nego_sebelumnya'] as Map)['dibalas_pada'])}): '
              '${(d['nego_sebelumnya'] as Map)['harga_diminta_per_kg'] != null ? '${rp((d['nego_sebelumnya'] as Map)['harga_diminta_per_kg'])} per kg' : 'tanpa harga'}'
              '${(d['nego_sebelumnya'] as Map)['catatan'] != null ? ' · "${(d['nego_sebelumnya'] as Map)['catatan']}"' : ''}',
              style: const TextStyle(color: Warna.abu),
            ),
          ],
          if (d['balasan'] is Map) ...[const SizedBox(height: 8), _RincianBalasan(Map<String, dynamic>.from(d['balasan'] as Map))],
          if (api != null && status == 'penawaran' && pn != null && !kedaluwarsa) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (jenis, label, ikon) in const [
                  ('terima', 'Terima penawaran', Icons.check_circle_outline),
                  ('nego', 'Minta nego', Icons.forum_outlined),
                  ('tolak', 'Tolak', Icons.cancel_outlined),
                ])
                  (jenis == 'terima' ? FilledButton.icon : OutlinedButton.icon)(
                    key: Key('balas_$jenis'),
                    onPressed: () async {
                      final r = await showDialog<Map<String, dynamic>>(
                        context: context,
                        builder: (_) => DialogBalasPenawaran(api: api!, kode: '${d['kode']}', jenis: jenis, penawaran: pn),
                      );
                      if (r != null) diperbarui?.call(r);
                    },
                    icon: Icon(ikon),
                    label: Text(label),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          const Text('Bukti ini dari basis data koperasi. Kontak Anda tidak ditampilkan di sini.', style: TextStyle(fontSize: 12, color: Warna.abu)),
        ],
      ),
    );
  }
}

class _RincianBalasan extends StatelessWidget {
  const _RincianBalasan(this.b);
  final Map<String, dynamic> b;

  @override
  Widget build(BuildContext context) {
    final teks = switch (b['jenis']) {
      'terima' => 'Anda menerima penawaran ini',
      'nego' => 'Anda meminta nego${b['harga_diminta_per_kg'] != null ? ' (${rp(b['harga_diminta_per_kg'])} per kg)' : ''}',
      _ => 'Anda menolak penawaran ini',
    };
    return Container(
      key: const Key('balasanPembeli'),
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$teks · ${formatWaktu(b['dibalas_pada'])}', style: const TextStyle(fontWeight: FontWeight.w600)),
          if (b['catatan'] != null) Text('"${b['catatan']}"'),
          if (b['jenis'] == 'terima') const Text('Koperasi akan mengonfirmasi dan menghubungi Anda untuk kontrak.', style: TextStyle(color: Warna.abu)),
        ],
      ),
    );
  }
}

/// Balasan pembeli: wajib mengetik ulang kontak yang diisi saat meminta penawaran.
class DialogBalasPenawaran extends StatefulWidget {
  const DialogBalasPenawaran({super.key, required this.api, required this.kode, required this.jenis, required this.penawaran});
  final Api api;
  final String kode;
  final String jenis;
  final Map<String, dynamic> penawaran;

  @override
  State<DialogBalasPenawaran> createState() => _DialogBalasPenawaranState();
}

class _DialogBalasPenawaranState extends State<DialogBalasPenawaran> {
  final _kontak = TextEditingController();
  final _catatan = TextEditingController();
  final _harga = TextEditingController();
  String? _galat;
  bool _sibuk = false;

  Future<void> _kirim() async {
    setState(() {
      _sibuk = true;
      _galat = null;
    });
    try {
      final h = int.tryParse(_harga.text.replaceAll(RegExp(r'[^0-9]'), ''));
      final r = Map<String, dynamic>.from(
        await widget.api.rpc('balas_penawaran', {
              'p_kode': widget.kode,
              'p_kontak': _kontak.text.trim(),
              'p_balasan': widget.jenis,
              'p_catatan': _catatan.text.trim().isEmpty ? null : _catatan.text.trim(),
              'p_harga_diminta_per_kg': widget.jenis == 'nego' ? h : null,
            })
            as Map,
      );
      if (r['galat'] != null) throw GalatApi('${r['galat']}');
      if (mounted) Navigator.of(context).pop(r);
    } catch (e) {
      setState(() => _galat = pesanGalat(e));
    } finally {
      if (mounted) setState(() => _sibuk = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final j = widget.jenis;
    final pn = widget.penawaran;
    return AlertDialog(
      title: Text(switch (j) {
        'terima' => 'Terima penawaran ${widget.kode}',
        'nego' => 'Minta nego ${widget.kode}',
        _ => 'Tolak penawaran ${widget.kode}',
      }),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            Text('Penawaran: ${rp(pn['harga_per_kg'])} per kg · total ${rp(pn['nilai'])} · berlaku sampai ${formatTanggal(pn['berlaku_sampai'])}'),
            TextField(
              key: const Key('bpKontak'),
              controller: _kontak,
              decoration: const InputDecoration(labelText: 'Email atau WhatsApp saat meminta penawaran', helperText: 'Untuk memastikan balasan ini dari Anda'),
            ),
            if (j == 'nego')
              TextField(
                key: const Key('bpHarga'),
                controller: _harga,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Harga yang Anda minta per kg (Rp, opsional)'),
              ),
            TextField(
              key: const Key('bpCatatan'),
              controller: _catatan,
              maxLength: 300,
              decoration: InputDecoration(
                labelText: switch (j) {
                  'terima' => 'Catatan (opsional)',
                  'nego' => 'Yang ingin dinegosiasikan (wajib)',
                  _ => 'Alasan menolak (wajib)',
                },
              ),
            ),
            if (j == 'terima')
              const Text(
                'Dengan menerima, Anda menyetujui harga dan syarat di atas. Koperasi akan mengonfirmasi kesepakatan.',
                style: TextStyle(fontSize: 13, color: Warna.abu),
              ),
            if (_galat != null)
              Text(
                _galat!,
                key: const Key('bpGalat'),
                style: const TextStyle(color: Warna.merah),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Batal')),
        FilledButton(key: const Key('bpKirim'), onPressed: _sibuk ? null : _kirim, child: const Text('Kirim balasan')),
      ],
    );
  }
}

String _angka(Object? v) => v == null ? '-' : formatRupiah((v as num).toInt()).replaceFirst('Rp', '').trim();

/// Formulir permintaan penawaran (publik).
class DialogPermintaan extends StatefulWidget {
  const DialogPermintaan({super.key, required this.api});
  final Api api;

  @override
  State<DialogPermintaan> createState() => _DialogPermintaanState();
}

class _DialogPermintaanState extends State<DialogPermintaan> {
  final _perusahaan = TextEditingController();
  final _negara = TextEditingController(text: 'Indonesia');
  final _kontak = TextEditingController();
  final _jumlah = TextEditingController();
  final _catatan = TextEditingController();
  String _komoditas = 'cengkeh';
  String _kelas = 'A';
  late DateTime _bulan;
  String? _galat;
  bool _sibuk = false;

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    _bulan = DateTime(n.year, n.month + 1);
  }

  Future<void> _kirim() async {
    setState(() {
      _sibuk = true;
      _galat = null;
    });
    try {
      final r = Map<String, dynamic>.from(
        await widget.api.rpc('kirim_permintaan', {
              'p_perusahaan': _perusahaan.text.trim(),
              'p_negara': _negara.text.trim(),
              'p_kontak': _kontak.text.trim(),
              'p_komoditas': _komoditas,
              'p_kelas': _kelas,
              'p_jumlah_kg': int.tryParse(_jumlah.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0,
              'p_bulan_kirim': '${_bulan.year}-${'${_bulan.month}'.padLeft(2, '0')}-01',
              'p_catatan': _catatan.text.trim().isEmpty ? null : _catatan.text.trim(),
            })
            as Map,
      );
      if (r['galat'] != null) throw GalatApi('${r['galat']}');
      if (mounted) Navigator.of(context).pop(r);
    } catch (e) {
      setState(() => _galat = pesanGalat(e));
    } finally {
      if (mounted) setState(() => _sibuk = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = DateTime.now();
    final pilihanBulan = [for (var i = 0; i <= 18; i++) DateTime(n.year, n.month + i)];
    return AlertDialog(
      title: const Text('Minta penawaran'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 14,
            children: [
              const SizedBox(height: 4),
              TextField(
                key: const Key('ppPerusahaan'),
                controller: _perusahaan,
                decoration: const InputDecoration(labelText: 'Nama perusahaan'),
              ),
              TextField(
                key: const Key('ppNegara'),
                controller: _negara,
                decoration: const InputDecoration(labelText: 'Negara'),
              ),
              TextField(
                key: const Key('ppKontak'),
                controller: _kontak,
                decoration: const InputDecoration(labelText: 'Email atau WhatsApp', helperText: 'Hanya dipakai koperasi untuk menghubungi Anda'),
              ),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      key: const Key('ppKomoditas'),
                      initialValue: _komoditas,
                      decoration: const InputDecoration(labelText: 'Komoditas'),
                      items: [for (final k in Komoditas.values) DropdownMenuItem(value: k.kode, child: Text(k.label))],
                      onChanged: (v) => setState(() => _komoditas = v!),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      key: const Key('ppKelas'),
                      initialValue: _kelas,
                      decoration: const InputDecoration(labelText: 'Kelas'),
                      items: [for (final k in Kelas.values) DropdownMenuItem(value: k.kode, child: Text('Kelas ${k.kode}'))],
                      onChanged: (v) => setState(() => _kelas = v!),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('ppJumlah'),
                      controller: _jumlah,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Jumlah (kg)', helperText: 'Minimal 50 kg'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<DateTime>(
                      key: const Key('ppBulan'),
                      initialValue: _bulan,
                      decoration: const InputDecoration(labelText: 'Bulan kirim'),
                      items: [for (final b in pilihanBulan) DropdownMenuItem(value: b, child: Text(namaBulanTahun(b.toIso8601String())))],
                      onChanged: (v) => setState(() => _bulan = v!),
                    ),
                  ),
                ],
              ),
              TextField(
                key: const Key('ppCatatan'),
                controller: _catatan,
                maxLength: 300,
                decoration: const InputDecoration(labelText: 'Catatan (opsional)'),
              ),
              if (_galat != null)
                Text(
                  _galat!,
                  key: const Key('ppGalat'),
                  style: const TextStyle(color: Warna.merah),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Batal')),
        FilledButton(key: const Key('ppKirim'), onPressed: _sibuk ? null : _kirim, child: const Text('Kirim permintaan')),
      ],
    );
  }
}
