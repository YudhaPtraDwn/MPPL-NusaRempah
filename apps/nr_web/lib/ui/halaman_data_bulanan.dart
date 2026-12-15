import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nr_core/nr_core.dart';

import '../sesi_web.dart';
import 'umum_web.dart';

/// Data bulanan MOV dari luar aplikasi (P15; laporan Soal 1c): biaya per jenis, transaksi di luar sistem (cakupan),
/// survei transparansi harga per kecamatan, uji telusur 30 batch acak, dan angka awal indikator.
/// Dikunci per bulan oleh admin; setelah terkunci hanya koreksi beralasan.
class HalamanDataBulanan extends StatefulWidget {
  const HalamanDataBulanan({super.key, required this.sesi});
  final SesiWeb sesi;

  static const jenisBiaya = {
    'cloud': 'Layanan cloud',
    'kuota': 'Kuota internet',
    'sms': 'SMS/WhatsApp',
    'administrasi': 'Administrasi',
    'perangkat': 'Perangkat',
    'lainnya': 'Lainnya',
  };

  static const labelDasar = {
    'selisih_stok_persen': ('Selisih stok', '%'),
    'hari_bayar': ('Waktu pembayaran', 'hari'),
    'penolakan_persen': ('Penolakan mutu', '%'),
    'cakupan_persen': ('Cakupan transaksi', '%'),
    'telusur_persen': ('Ketertelusuran batch', '%'),
    'paham_harga_persen': ('Petani paham dasar harga', '%'),
    'biaya_per_transaksi_rp': ('Biaya per transaksi (indeks 100)', 'Rp'),
  };

  @override
  State<HalamanDataBulanan> createState() => _HalamanDataBulananState();
}

String _tgl(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-01';
const _bulan = ['Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'];
String namaPeriode(Object? p) {
  final d = DateTime.parse('$p');
  return '${_bulan[d.month - 1]} ${d.year}';
}

String _persen(Object? v) => v == null ? '-' : '${'$v'.replaceAll('.', ',')}%';

class _HalamanDataBulananState extends State<HalamanDataBulanan> {
  late final List<String> _periode = () {
    final h = DateTime.now();
    return [for (var i = 0; i < 12; i++) _tgl(DateTime(h.year, h.month - i))];
  }();
  late String _p = _periode[1]; // bulan lalu: yang biasanya sedang dilengkapi
  Key _muat = UniqueKey();

  void _ulang() => setState(() => _muat = UniqueKey());

  @override
  Widget build(BuildContext context) {
    final api = widget.sesi.api;
    return MuatData(
      key: _muat,
      muat: () async => [
        await api.rpc('data_bulanan', {'p_periode': _p}),
        await api.rpc('daftar_data_bulanan'),
      ],
      isi: (context, data, ulang) {
        final d = Map<String, dynamic>.from((data as List)[0] as Map);
        final riwayat = baris(data[1]);
        final boleh = Map<String, dynamic>.from(d['boleh'] as Map);
        final terkunci = d['terkunci'] == true;
        final bulanIni = _p == _periode.first;
        return Halaman(
          judul: 'Data bulanan MOV',
          keterangan: 'Masukan dari luar aplikasi untuk indikator MOV. Dikunci per bulan oleh admin; setelah dikunci hanya koreksi beralasan.',
          aksi: [
            DropdownButton<String>(
              key: const Key('periodeBulanan'),
              value: _p,
              items: [for (final p in _periode) DropdownMenuItem(value: p, child: Text(namaPeriode(p)))],
              onChanged: (v) {
                _p = v!;
                _ulang();
              },
            ),
            if (terkunci)
              Lencana('Terkunci ${formatTanggal(d['dikunci_pada'])}', latar: lencanaKuning.$1, warna: lencanaKuning.$2)
            else if (boleh['kunci'] == true)
              FilledButton.icon(
                key: const Key('kunciBulanan'),
                onPressed: bulanIni ? null : () => _kunci(context, d),
                icon: const Icon(Icons.lock_outline),
                label: Text(bulanIni ? 'Kunci (setelah bulan selesai)' : 'Kunci ${namaPeriode(_p)}'),
              ),
          ],
          isi: ListView(
            children: [
              if (boleh['isi'] == true || boleh['kunci'] == true || boleh['survei'] != true) ...[
                _KartuBiaya(sesi: widget.sesi, d: d, boleh: boleh, ulang: _ulang),
                const SizedBox(height: 16),
              ],
              _judul('Survei transparansi harga', 'Skala Likert pada sampel acak petani tiap kecamatan, oleh pelaksana di luar tim (mis. pendamping Pemda).'),
              Text(
                key: const Key('ringkasSurvei'),
                d['paham_persen'] == null
                    ? 'Belum ada survei untuk ${namaPeriode(_p)}.'
                    : '${d['survei_paham']} dari ${d['survei_sampel']} petani paham dasar harga (${_persen(d['paham_persen'])}) · target ≥ 75%.',
              ),
              const SizedBox(height: 8),
              Tabel(
                kolom: const ['Kecamatan', 'Gudang', 'Sampel', 'Paham', '%', 'Pelaksana', 'Aksi'],
                baris: [
                  for (final s in baris(d['survei']))
                    [
                      Text('${s['kecamatan']}'),
                      Text('${s['gudang']}'),
                      Text('${s['sampel'] ?? '-'}'),
                      Text('${s['paham'] ?? '-'}'),
                      Text(s['sampel'] == null ? '-' : _persen(((s['paham'] as num) * 1000 / (s['sampel'] as num)).round() / 10)),
                      Text('${s['pelaksana'] ?? '-'}'),
                      if (s['boleh_isi'] == true && !terkunci)
                        TextButton(
                          key: Key('isiSurvei_${s['wilayah_id']}'),
                          onPressed: () => _survei(context, s),
                          child: Text(s['sampel'] == null ? 'Isi' : 'Ubah'),
                        )
                      else
                        const Text('-'),
                    ],
                ],
              ),
              const SizedBox(height: 16),
              _KartuTelusur(sesi: widget.sesi, d: d, boleh: boleh, periode: _p, ulang: _ulang),
              const SizedBox(height: 16),
              _judul('Angka awal (baseline)', 'Data kasus dipakai sementara; diperbarui setelah pengukuran bulan pertama. Perubahan beralasan dan tercatat.'),
              Tabel(
                kolom: const ['Indikator', 'Angka awal', 'Sumber', 'Diubah', 'Aksi'],
                baris: [
                  for (final e in HalamanDataBulanan.labelDasar.entries)
                    () {
                      final x = Map<String, dynamic>.from((d['dasar'] as Map)[e.key] as Map);
                      return [
                        Text(e.value.$1),
                        Text(
                          x['nilai'] == null
                              ? 'Belum diukur'
                              : e.value.$2 == 'Rp'
                              ? rp(x['nilai'])
                              : '${'${x['nilai']}'.replaceAll('.', ',')} ${e.value.$2}',
                        ),
                        Text('${x['sumber']}'),
                        Text(formatTanggal(x['diubah_pada'])),
                        if (boleh['kunci'] == true)
                          TextButton(key: Key('ubahDasar_${e.key}'), onPressed: () => _dasar(context, e.key, x), child: const Text('Ubah'))
                        else
                          const Text('-'),
                      ];
                    }(),
                ],
              ),
              const SizedBox(height: 16),
              _judul('Riwayat 12 bulan', null),
              Tabel(
                ekspor: EksporCsv(
                  widget.sesi.api,
                  'data_bulanan',
                  kepala: const [
                    'Periode',
                    'Terkunci',
                    'Biaya total (Rp)',
                    'Transaksi aplikasi',
                    'Transaksi nota kertas',
                    'Transaksi di luar sistem',
                    'Cakupan %',
                    'Biaya per transaksi (Rp)',
                    'Indeks biaya',
                    'Survei sampel',
                    'Survei paham',
                    'Paham %',
                    'Telusur sampel',
                    'Telusur dicek',
                    'Tertelusur',
                    'Tertelusur %',
                  ],
                  baris: [
                    for (final r in riwayat)
                      [
                        r['periode'],
                        r['terkunci'],
                        r['biaya_total'],
                        r['transaksi_aplikasi'],
                        r['transaksi_kertas'],
                        r['transaksi_luar_sistem'],
                        r['cakupan_persen'],
                        r['biaya_per_transaksi'],
                        r['indeks_biaya'],
                        r['survei_sampel'],
                        r['survei_paham'],
                        r['paham_persen'],
                        r['telusur_sampel'],
                        r['telusur_dicek'],
                        r['telusur_ya'],
                        r['telusur_persen'],
                      ],
                  ],
                ),
                kolom: const ['Periode', 'Status', 'Cakupan', 'Indeks biaya', 'Paham harga', 'Tertelusur'],
                baris: [
                  for (final r in riwayat)
                    [
                      Text(namaPeriode(r['periode'])),
                      r['terkunci'] == true ? const Lencana('Terkunci') : const Text('Terbuka'),
                      Text(_persen(r['cakupan_persen'])),
                      Text('${r['indeks_biaya'] ?? '-'}'.replaceAll('.', ',')),
                      Text(_persen(r['paham_persen'])),
                      Text(r['telusur_dicek'] == 0 ? '-' : '${_persen(r['telusur_persen'])} (${r['telusur_ya']}/${r['telusur_dicek']})'),
                    ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _judul(String j, String? k) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          j,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: Warna.navy),
        ),
        if (k != null) Text(k, style: const TextStyle(color: Warna.abu, fontSize: 13)),
      ],
    ),
  );

  Future<void> _kunci(BuildContext context, Map<String, dynamic> d) async {
    final belum = [
      if ((d['biaya'] as Map).isEmpty) 'biaya belum diisi',
      if (d['transaksi_luar_sistem'] == null) 'transaksi di luar sistem belum diisi',
      if ((d['survei_sampel'] as num) == 0) 'survei belum ada',
      if ((d['telusur_sampel'] as num) == 0)
        'uji telusur belum diambil'
      else if (d['telusur_dicek'] != d['telusur_sampel'])
        'uji telusur baru ${d['telusur_dicek']} dari ${d['telusur_sampel']} batch',
      if ((d['indikator_tanpa_data'] as List? ?? const []).isNotEmpty)
        'indikator MOV tanpa data: ${(d['indikator_tanpa_data'] as List).join(', ')} (angka dibekukan apa adanya)',
    ];
    final al = await mintaAlasan(
      context,
      judul: 'Kunci data ${namaPeriode(_p)}?',
      isi:
          'Setelah dikunci, biaya, survei, dan uji telusur bulan ini tidak bisa diubah lagi. '
          'Perbaikan hanya lewat koreksi beralasan oleh admin dan tercatat sebelum/sesudahnya.'
          '${belum.isEmpty ? '' : '\n\nPerhatian: ${belum.join('; ')}.'}',
      tombol: 'Kunci',
    );
    if (al == null || !context.mounted) return;
    if (await jalankan(
      context,
      () => widget.sesi.api.rpc('kunci_data_bulanan', {'p_periode': _p, 'p_alasan': al}),
      berhasil: 'Data ${namaPeriode(_p)} dikunci.',
    )) {
      _ulang();
    }
  }

  Future<void> _survei(BuildContext context, Map<String, dynamic> s) async {
    final sampel = TextEditingController(text: s['sampel'] == null ? '' : '${s['sampel']}');
    final paham = TextEditingController(text: s['paham'] == null ? '' : '${s['paham']}');
    final pelaksana = TextEditingController(text: '${s['pelaksana'] ?? ''}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (dc) => AlertDialog(
        title: Text('Survei ${s['kecamatan']} · ${namaPeriode(_p)}'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('sampelSurvei'),
                controller: sampel,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(labelText: 'Jumlah petani disurvei'),
              ),
              TextField(
                key: const Key('pahamSurvei'),
                controller: paham,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(labelText: 'Yang paham dasar harga (skor setuju/sangat setuju)'),
              ),
              TextField(
                key: const Key('pelaksanaSurvei'),
                controller: pelaksana,
                decoration: const InputDecoration(labelText: 'Pelaksana (di luar tim proyek)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dc), child: const Text('Batal')),
          FilledButton(
            key: const Key('simpanSurvei'),
            onPressed: () async {
              if (await jalankan(
                dc,
                () => widget.sesi.api.rpc('simpan_survei', {
                  'p_periode': _p,
                  'p_wilayah': s['wilayah_id'],
                  'p_sampel': int.tryParse(sampel.text),
                  'p_paham': int.tryParse(paham.text),
                  'p_pelaksana': pelaksana.text,
                }),
              )) {
                if (dc.mounted) Navigator.pop(dc, true);
              }
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (ok == true) _ulang();
  }

  Future<void> _dasar(BuildContext context, String kunci, Map<String, dynamic> x) async {
    final nilai = TextEditingController(text: x['nilai'] == null ? '' : '${x['nilai']}'.replaceAll('.', ','));
    final sumber = TextEditingController(text: '${x['sumber']}');
    final alasan = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dc) => AlertDialog(
        title: Text('Angka awal: ${HalamanDataBulanan.labelDasar[kunci]!.$1}'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('nilaiDasar'),
                controller: nilai,
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,]'))],
                decoration: InputDecoration(labelText: 'Nilai', suffixText: HalamanDataBulanan.labelDasar[kunci]!.$2),
              ),
              TextField(
                key: const Key('sumberDasar'),
                controller: sumber,
                decoration: const InputDecoration(labelText: 'Sumber'),
              ),
              TextField(
                key: const Key('alasan'),
                controller: alasan,
                decoration: const InputDecoration(labelText: 'Alasan (tercatat di audit)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dc), child: const Text('Batal')),
          FilledButton(
            key: const Key('simpanDasar'),
            onPressed: () async {
              if (await jalankan(
                dc,
                () => widget.sesi.api.rpc('simpan_mov_dasar', {
                  'p_kunci': kunci,
                  'p_nilai': num.tryParse(nilai.text.replaceAll(',', '.')),
                  'p_sumber': sumber.text,
                  'p_alasan': alasan.text,
                }),
              )) {
                if (dc.mounted) Navigator.pop(dc, true);
              }
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (ok == true) _ulang();
  }
}

/// Biaya bulanan & cakupan. Isi oleh keuangan/admin sebelum dikunci; koreksi beralasan oleh admin sesudahnya.
class _KartuBiaya extends StatefulWidget {
  const _KartuBiaya({required this.sesi, required this.d, required this.boleh, required this.ulang});
  final SesiWeb sesi;
  final Map<String, dynamic> d;
  final Map<String, dynamic> boleh;
  final VoidCallback ulang;

  @override
  State<_KartuBiaya> createState() => _KartuBiayaState();
}

class _KartuBiayaState extends State<_KartuBiaya> {
  late final _biaya = {
    for (final k in HalamanDataBulanan.jenisBiaya.keys)
      k: TextEditingController(text: (widget.d['biaya'] as Map)[k] == null ? '' : '${(widget.d['biaya'] as Map)[k]}'),
  };
  late final _luar = TextEditingController(text: widget.d['transaksi_luar_sistem'] == null ? '' : '${widget.d['transaksi_luar_sistem']}');
  late final _catatan = TextEditingController(text: '${widget.d['catatan'] ?? ''}');
  bool _koreksi = false;

  bool get _terkunci => widget.d['terkunci'] == true;
  bool get _bisaUbah => (!_terkunci && widget.boleh['isi'] == true) || (_terkunci && _koreksi);

  Future<void> _simpan() async {
    final biaya = {
      for (final e in _biaya.entries)
        if (e.value.text.trim().isNotEmpty) e.key: int.parse(e.value.text),
    };
    final luar = _luar.text.trim().isEmpty ? null : int.parse(_luar.text);
    final api = widget.sesi.api;
    final p = widget.d['periode'];
    if (_terkunci) {
      final al = await mintaAlasan(context, judul: 'Koreksi data ${namaPeriode(p)}', isi: 'Nilai sebelum dan sesudah tercatat di jejak audit.');
      if (al == null || !mounted) return;
      if (await jalankan(
        context,
        () => api.rpc('koreksi_data_bulanan', {'p_periode': p, 'p_biaya': biaya, 'p_transaksi_luar_sistem': luar, 'p_alasan': al}),
        berhasil: 'Koreksi tersimpan.',
      )) {
        widget.ulang();
      }
      return;
    }
    if (await jalankan(
      context,
      () => api.rpc('simpan_data_bulanan', {'p_periode': p, 'p_biaya': biaya, 'p_transaksi_luar_sistem': luar, 'p_catatan': _catatan.text}),
      berhasil: 'Data bulanan tersimpan.',
    )) {
      widget.ulang();
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    final n = (d['transaksi_aplikasi'] as num) + (d['transaksi_kertas'] as num);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Biaya operasional & cakupan transaksi',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: Warna.navy),
            ),
            const SizedBox(height: 4),
            Text(
              key: const Key('ringkasBiaya'),
              [
                'Transaksi di sistem: ${d['transaksi_aplikasi']} lewat aplikasi + ${d['transaksi_kertas']} nota kertas.',
                d['cakupan_persen'] == null
                    ? 'Cakupan: isi jumlah transaksi di luar sistem (dari pencocokan nota & bukti bayar).'
                    : 'Cakupan aplikasi: ${_persen(d['cakupan_persen'])} · target ≥ 80%.',
                'Biaya total ${rp(d['biaya_total'])}'
                    '${d['biaya_per_transaksi'] == null ? '' : ' · ${rp(d['biaya_per_transaksi'])} per transaksi ($n transaksi)'}'
                    '${d['indeks_biaya'] == null ? '' : ' · indeks ${'${d['indeks_biaya']}'.replaceAll('.', ',')} (awal = 100, target ≤ 100)'}',
              ].join('\n'),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                for (final e in HalamanDataBulanan.jenisBiaya.entries)
                  SizedBox(
                    width: 200,
                    child: TextField(
                      key: Key('biaya_${e.key}'),
                      controller: _biaya[e.key],
                      enabled: _bisaUbah,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: InputDecoration(labelText: e.value, prefixText: 'Rp '),
                    ),
                  ),
                SizedBox(
                  width: 260,
                  child: TextField(
                    key: const Key('transaksiLuar'),
                    controller: _luar,
                    enabled: _bisaUbah,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(labelText: 'Transaksi di luar sistem', helperText: 'Hasil pencocokan nota & bukti bayar'),
                  ),
                ),
                if (!_terkunci)
                  SizedBox(
                    width: 412,
                    child: TextField(
                      key: const Key('catatanBulanan'),
                      controller: _catatan,
                      enabled: _bisaUbah,
                      decoration: const InputDecoration(labelText: 'Catatan (opsional)'),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (_bisaUbah)
                  FilledButton(key: const Key('simpanBulanan'), onPressed: _simpan, child: Text(_terkunci ? 'Simpan koreksi' : 'Simpan'))
                else if (_terkunci && widget.boleh['kunci'] == true)
                  OutlinedButton(key: const Key('koreksiBulanan'), onPressed: () => setState(() => _koreksi = true), child: const Text('Koreksi (beralasan)')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Uji telusur: sistem memilih acak ≤ 30 batch terkirim di bulan itu; hasil diperiksa petugas mutu dari HP.
class _KartuTelusur extends StatelessWidget {
  const _KartuTelusur({required this.sesi, required this.d, required this.boleh, required this.periode, required this.ulang});
  final SesiWeb sesi;
  final Map<String, dynamic> d;
  final Map<String, dynamic> boleh;
  final String periode;
  final VoidCallback ulang;

  @override
  Widget build(BuildContext context) {
    final t = baris(d['telusur']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Uji telusur batch',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: Warna.navy),
                  ),
                  Text(
                    'Sistem memilih acak 30 batch terkirim; petugas mutu memindai label dan menelusuri sampai petani & lahan dari HP.',
                    style: TextStyle(color: Warna.abu, fontSize: 13),
                  ),
                ],
              ),
            ),
            if (t.isEmpty && boleh['isi'] == true && d['terkunci'] != true)
              FilledButton.icon(
                key: const Key('ambilSampel'),
                onPressed: () async {
                  if (await jalankan(
                    context,
                    () => sesi.api.rpc('ambil_sampel_telusur', {'p_periode': periode}),
                    berhasil: 'Sampel diambil acak oleh sistem.',
                  )) {
                    ulang();
                  }
                },
                icon: const Icon(Icons.shuffle),
                label: const Text('Ambil sampel acak'),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          key: const Key('ringkasTelusur'),
          t.isEmpty
              ? 'Belum ada sampel. Batch terkirim ${namaPeriode(periode)}: ${d['batch_dikirim']}.'
              : 'Dicek ${d['telusur_dicek']} dari ${t.length} batch · tertelusur ${d['telusur_ya']}'
                    '${d['telusur_persen'] == null ? '' : ' (${_persen(d['telusur_persen'])})'} · target ≥ 90%.',
        ),
        const SizedBox(height: 8),
        Tabel(
          kosong: 'Belum ada sampel uji telusur.',
          ekspor: EksporCsv(
            sesi.api,
            'uji_telusur',
            kepala: const [
              'Periode',
              'Kode batch',
              'Gudang',
              'Komoditas',
              'Kelas',
              'Tanggal kirim',
              'Transaksi',
              'Terlacak sistem',
              'Tertelusur',
              'Catatan',
              'Dicek oleh',
              'Dicek pada',
            ],
            baris: [
              for (final x in t)
                [
                  periode,
                  x['kode'],
                  x['gudang'],
                  x['komoditas'],
                  x['kelas'],
                  x['tanggal_kirim'],
                  x['jumlah_transaksi'],
                  x['terlacak_sistem'],
                  x['tertelusur'],
                  x['catatan'],
                  x['dicek_oleh'],
                  x['dicek_pada'],
                ],
            ],
          ),
          kolom: const ['Batch', 'Gudang', 'Isi', 'Data sistem', 'Hasil mutu', 'Catatan'],
          baris: [
            for (final x in t)
              [
                Text(
                  '${x['kode']}',
                  style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w600),
                ),
                Text('${x['gudang']}'),
                Text(
                  '${Komoditas.values.where((k) => k.kode == x['komoditas']).firstOrNull?.label ?? x['komoditas']} ${x['kelas']} · '
                  '${x['jumlah_transaksi']} transaksi · kirim ${formatTanggal(x['tanggal_kirim'])}',
                ),
                x['terlacak_sistem'] == true ? const Text('Lengkap') : Text('Tidak lengkap', style: TextStyle(color: lencanaMerah.$2)),
                switch (x['tertelusur']) {
                  true => const Lencana('Tertelusur'),
                  false => Lencana('Gagal', latar: lencanaMerah.$1, warna: lencanaMerah.$2),
                  _ => const Text('Belum dicek', style: TextStyle(color: Warna.abu)),
                },
                Text('${x['catatan'] ?? '-'}', overflow: TextOverflow.ellipsis),
              ],
          ],
        ),
      ],
    );
  }
}
