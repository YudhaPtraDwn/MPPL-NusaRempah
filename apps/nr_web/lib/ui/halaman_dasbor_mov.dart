import 'package:flutter/material.dart';

import '../sesi_web.dart';
import 'halaman_data_bulanan.dart' show namaPeriode;
import 'umum_web.dart';

/// Dasbor 7 indikator MOV (F14; laporan Soal 1c). Angka dihitung server dari sumber yang sama dengan halaman
/// rekonsiliasinya (Gate 4: "angka dasbor sama dengan rekonsiliasi"); bulan terkunci memakai angka beku.
class HalamanDasborMov extends StatefulWidget {
  const HalamanDasborMov({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  State<HalamanDasborMov> createState() => _HalamanDasborMovState();
}

String _tgl(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-01';
const _bulanPendek = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];

/// 6 → "6", 24.8 → "24,8".
String angkaMov(Object? v) {
  if (v == null) return '-';
  final n = num.parse('$v');
  return n == n.roundToDouble() ? '${n.round()}' : n.toStringAsFixed(1).replaceAll('.', ',');
}

String nilaiMov(Map<String, dynamic> x, Object? v) => v == null
    ? '-'
    : switch (x['satuan']) {
        '%' => '${angkaMov(v)}%',
        'hari' => '${angkaMov(v)} hari',
        _ => angkaMov(v),
      };

String _target(Map<String, dynamic> x, Object? t) => t == null ? '-' : '${x['arah'] == 'turun' ? '≤' : '≥'} ${nilaiMov(x, t)}';

const _labelStatus = {
  'tercapai_6': 'Target 6 bulan tercapai',
  'tercapai_3': 'Target 3 bulan tercapai',
  'belum': 'Belum mencapai target',
  'tanpa_data': 'Belum ada data',
};

(Color, Color) _warnaStatus(Object? s) => switch (s) {
  'tercapai_6' => (Warna.tealMuda, Warna.teal),
  'tercapai_3' => (Warna.tealMuda, Warna.teal),
  'belum' => lencanaMerah,
  _ => (Warna.latar, Warna.abu),
};

const _labelAlasan = {'kadar_air': 'kadar air', 'benda_asing': 'benda asing', 'ukuran': 'ukuran', 'lainnya': 'lainnya'};

class _HalamanDasborMovState extends State<HalamanDasborMov> {
  late final List<String> _periode = () {
    final h = DateTime.now();
    return [for (var i = 0; i < 12; i++) _tgl(DateTime(h.year, h.month - i))];
  }();
  late String _p = _periode[1]; // bulan lalu: bulan terakhir yang sudah lengkap
  Key _muat = UniqueKey();

  @override
  Widget build(BuildContext context) {
    final api = widget.sesi.api;
    return MuatData(
      key: _muat,
      muat: () => api.rpc('dasbor_mov', {'p_periode': _p}),
      isi: (context, data, ulang) {
        final d = Map<String, dynamic>.from(data as Map);
        final ind = baris(d['indikator']);
        final tren = baris(d['tren']);
        int n(String st) => ind.where((x) => x['status'] == st).length;
        return Halaman(
          judul: 'Dasbor MOV',
          keterangan:
              'Tujuh indikator nilai proyek dengan target 3 dan 6 bulan dari laporan. Angka dihitung dari data yang sama '
              'dengan halaman rekonsiliasinya; bulan yang sudah dikunci admin memakai angka beku.',
          aksi: [
            DropdownButton<String>(
              key: const Key('periodeDasbor'),
              value: _p,
              items: [for (final p in _periode) DropdownMenuItem(value: p, child: Text(namaPeriode(p)))],
              onChanged: (v) => setState(() {
                _p = v!;
                _muat = UniqueKey();
              }),
            ),
            if (d['terkunci'] == true)
              Lencana('Terkunci ${formatTanggal(d['dikunci_pada'])}', latar: lencanaKuning.$1, warna: lencanaKuning.$2)
            else
              Lencana(d['berjalan'] == true ? 'Bulan berjalan · angka sementara' : 'Belum dikunci · angka bisa berubah', latar: Warna.latar, warna: Warna.abu),
          ],
          isi: ListView(
            children: [
              Text(
                key: const Key('ringkasMov'),
                '${namaPeriode(d['periode'])}: ${n('tercapai_3') + n('tercapai_6')} dari 7 indikator mencapai target 3 bulan, '
                '${n('tercapai_6')} sudah mencapai target 6 bulan'
                '${n('belum') > 0 ? ', ${n('belum')} belum' : ''}'
                '${n('tanpa_data') > 0 ? ', ${n('tanpa_data')} belum ada data' : ''}.',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 12, runSpacing: 12, children: [for (final x in ind) _KartuIndikator(x: x)]),
              const SizedBox(height: 24),
              Text('Tren 6 bulan', style: Theme.of(context).textTheme.titleMedium),
              const Text(
                'Bulan bertanda (terkunci) sudah dikunci; angkanya tidak berubah lagi kecuali lewat koreksi beralasan.',
                style: TextStyle(color: Warna.abu),
              ),
              const SizedBox(height: 8),
              Tabel(
                key: const Key('trenMov'),
                kolom: [
                  'Indikator',
                  for (final t in tren) '${_bulanPendek[DateTime.parse('${t['periode']}').month - 1]}${t['terkunci'] == true ? ' (terkunci)' : ''}',
                  'Target 3 bln',
                  'Target 6 bln',
                ],
                baris: [
                  for (final x in ind)
                    [
                      Text('${x['nama']}'),
                      for (final t in tren) Text(nilaiMov(x, (t['nilai'] as Map)[x['kunci']])),
                      Text(_target(x, x['target_3'])),
                      Text(_target(x, x['target_6'])),
                    ],
                ],
                ekspor: EksporCsv(
                  api,
                  'dasbor_mov',
                  kepala: ['indikator', 'satuan', for (final t in tren) '${t['periode']}'.substring(0, 7), 'awal', 'target_3_bulan', 'target_6_bulan'],
                  baris: [
                    for (final x in ind)
                      [x['nama'], x['satuan'], for (final t in tren) (t['nilai'] as Map)[x['kunci']], x['dasar'], x['target_3'], x['target_6']],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _KartuIndikator extends StatelessWidget {
  const _KartuIndikator({required this.x});
  final Map<String, dynamic> x;

  @override
  Widget build(BuildContext context) {
    final w = _warnaStatus(x['status']);
    final pareto = baris(x['pareto']);
    return SizedBox(
      width: 300,
      child: Card(
        key: Key('mov_${x['kunci']}'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${x['nama']}', style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(
                x['satuan'] == 'indeks' && x['nilai'] != null ? 'Indeks ${angkaMov(x['nilai'])}' : nilaiMov(x, x['nilai']),
                key: Key('nilai_${x['kunci']}'),
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Lencana(_labelStatus[x['status']] ?? '${x['status']}', latar: w.$1, warna: w.$2),
              const SizedBox(height: 8),
              Text(
                'Target 3 bln ${_target(x, x['target_3'])} · 6 bln ${_target(x, x['target_6'])}\n'
                'Awal ${x['dasar'] == null ? 'belum diukur' : nilaiMov(x, x['dasar'])}',
                style: const TextStyle(fontSize: 13),
              ),
              if (pareto.isNotEmpty)
                Text(
                  'Penyebab: ${pareto.map((p) => '${_labelAlasan[p['kategori']] ?? p['kategori']} ${angkaMov((p['gram'] as num) / 1000)} kg').join(' · ')}',
                  style: const TextStyle(fontSize: 13),
                ),
              const SizedBox(height: 4),
              Text('Dari ${x['n']} ${x['basis']} · cocokkan di menu ${x['halaman']}', style: const TextStyle(fontSize: 12, color: Warna.abu)),
            ],
          ),
        ),
      ),
    );
  }
}
