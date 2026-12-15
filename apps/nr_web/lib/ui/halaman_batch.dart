import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../api.dart';
import '../peramban/peramban.dart';
import '../sesi_web.dart';
import 'umum_web.dart';

/// Batch & pengiriman (F11, F12): disusun & dikirim gudang dari HP; web hanya membaca,
/// membuka rincian (nama petani tersamar), dan mencetak label QR.
class HalamanBatch extends StatefulWidget {
  const HalamanBatch({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  State<HalamanBatch> createState() => _HalamanBatchState();
}

class _HalamanBatchState extends State<HalamanBatch> {
  String? _status;
  Key _muat = UniqueKey();

  static String komoditas(Object? k) => Komoditas.values.where((x) => x.kode == '$k').firstOrNull?.label ?? '$k';
  static String kg(Object? g) => g == null ? '-' : formatKg((g as num).toInt());

  @override
  Widget build(BuildContext context) {
    final sesi = widget.sesi;
    return MuatData(
      key: _muat,
      muat: () async => [
        await sesi.api.rpc('daftar_batch', {'p_status': _status}),
        await sesi.api.rpc('ringkasan_penolakan', {'p_hari': 90}),
      ],
      isi: (context, data, ulang) {
        final d = baris((data as List)[0]);
        final rp = Map<String, dynamic>.from(data[1] as Map);
        return Halaman(
          judul: 'Batch & pengiriman',
          keterangan: 'Disusun dan dikirim gudang dari HP. Satu komoditas & kelas per batch; setelah dikirim terkunci dan stok berkurang otomatis.',
          aksi: [
            for (final (s, l) in const [(null, 'Semua'), ('draf', 'Draf'), ('dikirim', 'Dikirim'), ('batal', 'Batal')])
              ChoiceChip(
                key: Key('filterBatch_${s ?? 'semua'}'),
                label: Text(l),
                selected: _status == s,
                onSelected: (_) => setState(() {
                  _status = s;
                  _muat = UniqueKey();
                }),
              ),
          ],
          isi: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _RingkasPenolakan(rp: rp),
              const SizedBox(height: 12),
              Expanded(child: _tabel(context, d)),
            ],
          ),
        );
      },
    );
  }

  static String _alasanMutu(Object? m) =>
      (m as Map? ?? const {}).entries.map((e) => '${AlasanMutu.values.where((a) => a.kode == e.key).firstOrNull?.label ?? e.key} ${kg(e.value)}').join(', ');

  Widget _tabel(BuildContext context, List<Map<String, dynamic>> d) => Tabel(
    kosong: 'Belum ada batch.',
    ekspor: EksporCsv(
      widget.sesi.api,
      'batch',
      kepala: const [
        'Kode',
        'Gudang',
        'Komoditas',
        'Kelas',
        'Status',
        'Transaksi',
        'Berat tercatat (g)',
        'Berat kirim (g)',
        'Selisih %',
        'Tujuan',
        'Angkutan',
        'Tanggal kirim',
        'Diterima pembeli (g)',
        'Turun kelas (g)',
        'Ditolak pembeli (g)',
        'Penolakan %',
        'Alasan mutu',
      ],
      baris: [
        for (final b in d)
          [
            b['kode'],
            b['gudang'],
            b['komoditas'],
            b['kelas'],
            b['status'],
            b['jumlah_transaksi'],
            b['berat_tercatat_gram'],
            b['berat_kirim_gram'],
            b['selisih_persen'],
            b['tujuan'],
            b['angkutan'],
            b['tanggal_kirim'],
            b['diterima_gram'],
            b['turun_kelas_gram'],
            b['ditolak_gram'],
            b['penolakan_persen'],
            _alasanMutu(b['alasan_mutu']),
          ],
      ],
    ),
    kolom: const ['Kode', 'Gudang', 'Isi', 'Berat', 'Kirim', 'Status', 'Pembeli', 'Aksi'],
    baris: [
      for (final b in d)
        [
          Text(
            '${b['kode']}',
            style: const TextStyle(fontWeight: FontWeight.w600, fontFamily: 'monospace'),
          ),
          Text('${b['gudang']}'),
          Text('${komoditas(b['komoditas'])} ${b['kelas']} · ${b['jumlah_transaksi']} transaksi'),
          Text(b['berat_kirim_gram'] == null ? kg(b['berat_tercatat_gram']) : '${kg(b['berat_kirim_gram'])} (tercatat ${kg(b['berat_tercatat_gram'])})'),
          Text(b['tanggal_kirim'] == null ? '-' : '${formatTanggal(b['tanggal_kirim'])} · ${b['tujuan']}', overflow: TextOverflow.ellipsis),
          switch (b['status']) {
            'dikirim' =>
              (b['selisih_persen'] as num? ?? 0) > 3
                  ? Lencana('Dikirim · selisih ${'${b['selisih_persen']}'.replaceAll('.', ',')}%', latar: lencanaKuning.$1, warna: lencanaKuning.$2)
                  : const Lencana('Dikirim'),
            'batal' => Tooltip(
              message: '${b['alasan_batal']}',
              child: Lencana('Batal', latar: lencanaMerah.$1, warna: lencanaMerah.$2),
            ),
            _ => const Text('Draf'),
          },
          if (b['status'] != 'dikirim')
            const Text('-')
          else if (b['penolakan_persen'] == null)
            Text('Belum dicatat', style: TextStyle(color: lencanaKuning.$2))
          else
            Tooltip(
              message: [
                'Diterima ${kg(b['diterima_gram'])} · turun kelas ${kg(b['turun_kelas_gram'])} · ditolak ${kg(b['ditolak_gram'])}',
                if ((b['alasan_mutu'] as Map? ?? const {}).isNotEmpty) 'Alasan: ${_alasanMutu(b['alasan_mutu'])}',
                if (b['dikoreksi'] == true) 'Sudah dikoreksi (riwayat tersimpan)',
              ].join('\n'),
              child: Text(
                'Tolak ${'${b['penolakan_persen']}'.replaceAll('.', ',')}%${b['dikoreksi'] == true ? ' · dikoreksi' : ''}',
                key: Key('pembeli_${b['kode']}'),
              ),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(key: Key('rinciBatch_${b['kode']}'), onPressed: () => _rinci(context, b), child: const Text('Rincian')),
              if (b['status'] != 'batal')
                TextButton(
                  key: Key('labelBatch_${b['kode']}'),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => DialogLabelBatch(b: b),
                  ),
                  child: const Text('Label'),
                ),
            ],
          ),
        ],
    ],
  );

  Future<void> _rinci(BuildContext context, Map<String, dynamic> b) async {
    final List<Map<String, dynamic>> r;
    try {
      r = baris(await widget.sesi.api.rpc('rinci_batch', {'p_batch': b['id']}));
    } catch (e) {
      if (context.mounted) pesan(context, pesanGalat(e));
      return;
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dc) => Dialog(
        key: const Key('dialogRinciBatch'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880, maxHeight: 620),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Batch ${b['kode']} · ${komoditas(b['komoditas'])} ${b['kelas']} · ${r.length} transaksi', style: Theme.of(context).textTheme.titleMedium),
                const Text('Nama petani tersamar. Telusur lengkap per transaksi ada di menu Transaksi.', style: TextStyle(color: Warna.abu)),
                const SizedBox(height: 8),
                Expanded(
                  child: Tabel(
                    ekspor: EksporCsv(
                      widget.sesi.api,
                      'rinci_batch',
                      kepala: const ['Kode struk', 'Pengumpul', 'Petani', 'Desa', 'Berat (g)', 'Waktu transaksi', 'Diterima gudang'],
                      baris: [
                        for (final x in r) [x['kode_struk'], x['pengumpul'], x['petani'], x['desa'], x['berat_gram'], x['waktu_transaksi'], x['diterima_pada']],
                      ],
                    ),
                    kolom: const ['Kode struk', 'Pengumpul', 'Petani', 'Desa', 'Berat', 'Transaksi', 'Diterima'],
                    baris: [
                      for (final x in r)
                        [
                          Text('${x['kode_struk']}'),
                          Text('${x['pengumpul']}'),
                          Text('${x['petani']}'),
                          Text('${x['desa']}'),
                          Text(kg(x['berat_gram'])),
                          Text(formatTanggal(x['waktu_transaksi'])),
                          Text(formatTanggal(x['diterima_pada'])),
                        ],
                    ],
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(onPressed: () => Navigator.pop(dc), child: const Text('Tutup')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Ringkasan penolakan mutu oleh pembeli 90 hari (F8): persen (turun kelas + ditolak) / berat kirim, Pareto alasan.
class _RingkasPenolakan extends StatelessWidget {
  const _RingkasPenolakan({required this.rp});
  final Map<String, dynamic> rp;

  @override
  Widget build(BuildContext context) {
    final pareto = [for (final x in (rp['pareto'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
    final total = pareto.fold<num>(0, (s, x) => s + (x['gram'] as num));
    final belum = (rp['batch_dikirim'] as num) - (rp['batch_dinilai'] as num);
    return Card(
      key: const Key('ringkasPenolakan'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          [
            rp['persen'] == null
                ? 'Penolakan mutu oleh pembeli (90 hari): belum ada hasil penerimaan yang dicatat petugas mutu.'
                : 'Penolakan mutu oleh pembeli (90 hari): ${'${rp['persen']}'.replaceAll('.', ',')}% dari ${rp['batch_dinilai']} batch '
                      '(turun kelas ${_HalamanBatchState.kg(rp['turun_kelas_gram'])} · ditolak ${_HalamanBatchState.kg(rp['ditolak_gram'])}).',
            if (belum > 0) '$belum batch terkirim belum dicatat hasilnya.',
            if (pareto.isNotEmpty)
              'Alasan terbanyak: ${pareto.map((x) => '${AlasanMutu.values.where((a) => a.kode == x['kategori']).firstOrNull?.label ?? x['kategori']} ${(x['gram'] as num) * 100 ~/ total}%').join(' · ')}',
          ].join('\n'),
        ),
      ),
    );
  }
}

/// Alamat portal eksportir untuk label: web koperasi ini sendiri (portal ada di alamat yang sama).
/// Null bila web tidak dibuka lewat http(s), mis. saat uji.
String? tautanPortalWeb(String kode, [Uri? dasar]) {
  final u = dasar ?? Uri.base;
  if (u.scheme != 'http' && u.scheme != 'https') return null;
  var jalur = u.path;
  if (jalur.endsWith('index.html')) jalur = jalur.substring(0, jalur.length - 'index.html'.length);
  while (jalur.endsWith('/')) {
    jalur = jalur.substring(0, jalur.length - 1);
  }
  return '${u.origin}$jalur/?batch=$kode';
}

/// Label QR batch untuk dicetak (kertas tempel karung). QR hanya berisi "NRB1:KODE".
class DialogLabelBatch extends StatelessWidget {
  const DialogLabelBatch({super.key, required this.b});
  final Map<String, dynamic> b;

  @override
  Widget build(BuildContext context) => Dialog(
    key: const Key('dialogLabelBatch'),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('NusaRempah · Label batch', style: TextStyle(color: Warna.abu)),
            const SizedBox(height: 12),
            QrImageView(key: const Key('qrBatch'), data: 'NRB1:${b['kode']}', size: 220),
            Text(
              '${b['kode']}',
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: 3, fontFamily: 'monospace'),
            ),
            const SizedBox(height: 6),
            Text('${_HalamanBatchState.komoditas(b['komoditas'])} kelas ${b['kelas']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            Text('${b['jumlah_transaksi']} transaksi · ${_HalamanBatchState.kg(b['berat_kirim_gram'] ?? b['berat_tercatat_gram'])} · ${b['gudang']}'),
            if (b['tanggal_kirim'] != null) Text('Dikirim ${formatTanggal(b['tanggal_kirim'])} · ${b['tujuan']}'),
            if (tautanPortalWeb('${b['kode']}') case final tautan?) ...[
              const SizedBox(height: 10),
              const Text('Telusuri asal batch:', style: TextStyle(color: Warna.abu, fontSize: 13)),
              SelectableText(
                tautan,
                key: const Key('tautanPortal'),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Tutup')),
                const SizedBox(width: 8),
                FilledButton.icon(key: const Key('cetakLabel'), onPressed: cetakHalaman, icon: const Icon(Icons.print), label: const Text('Cetak')),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
