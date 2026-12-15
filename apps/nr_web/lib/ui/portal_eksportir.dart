import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../api.dart';
import 'katalog_pembeli.dart';
import 'umum_web.dart';

String _komoditas(Object? k) => Komoditas.values.where((x) => x.kode == k).firstOrNull?.label ?? '$k';
String _ha(Object? v) => v == null ? 'lahan tidak tercatat' : 'lahan ${'${num.parse('$v')}'.replaceAll('.', ',')} ha';

/// Portal baca-saja untuk pembeli & eksportir (P6): telusur satu batch terkirim dari kode di label QR (NRB1:KODE)
/// sampai desa dan luas lahan petani. Nama petani disamarkan; kontak & data pribadi tidak pernah ditampilkan.
class LayarPortalEksportir extends StatefulWidget {
  const LayarPortalEksportir({super.key, required this.api, this.awal});
  final Api api;
  final String? awal;

  @override
  State<LayarPortalEksportir> createState() => _LayarPortalEksportirState();
}

class _LayarPortalEksportirState extends State<LayarPortalEksportir> {
  late final _kode = TextEditingController(text: widget.awal ?? '');
  Map<String, dynamic>? _hasil;
  String? _galat;

  @override
  void initState() {
    super.initState();
    if ((widget.awal ?? '').isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _cek());
  }

  Future<void> _cek() async {
    setState(() => _galat = null);
    if (_kode.text.trim().length < 6) return setState(() => _galat = 'Ketik kode batch (10 huruf/angka di bawah QR label karung).');
    try {
      final r = Map<String, dynamic>.from(await widget.api.rpc('telusur_batch', {'p_kode': _kode.text.trim()}) as Map);
      setState(() {
        _hasil = r['galat'] == null ? r : null;
        _galat = r['galat'] == null ? null : pesanGalat(r['galat'] as String);
      });
    } catch (e) {
      setState(() => _galat = pesanGalat(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = _hasil;
    final asal = baris(h?['asal']);
    final ut = h?['uji_telusur'] as Map?;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Telusur batch NusaRempah'),
        actions: [
          TextButton.icon(
            key: const Key('eksportirKeKatalog'),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LayarKatalog(api: widget.api))),
            icon: const Icon(Icons.storefront_outlined),
            label: const Text('Katalog'),
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Baca-saja untuk pembeli dan eksportir. Ketik kode batch di bawah QR pada label karung untuk melihat asal rempah.'),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('kodeTelusurBatch'),
                  controller: _kode,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'Kode batch', hintText: 'contoh: BX7K2M9QRA'),
                  onSubmitted: (_) => _cek(),
                ),
                const SizedBox(height: 12),
                FilledButton(key: const Key('tombolTelusurBatch'), onPressed: _cek, child: const Text('Telusuri')),
                if (_galat != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_galat!, style: const TextStyle(color: Warna.merah)),
                  ),
                if (h != null) ...[
                  const SizedBox(height: 16),
                  if (h['sah'] != true)
                    const Card(
                      key: Key('batchTidakDitemukan'),
                      color: Warna.merahMuda,
                      child: ListTile(
                        leading: Icon(Icons.gpp_bad_outlined, color: Warna.merah),
                        title: Text('Batch tidak ditemukan'),
                        subtitle: Text('Periksa kembali kodenya. Hanya batch yang sudah dikirim koperasi yang bisa ditelusuri.'),
                      ),
                    )
                  else
                    Card(
                      key: const Key('hasilTelusurBatch'),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Batch ${h['kode']}', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                            const SizedBox(height: 4),
                            Text(
                              '${_komoditas(h['komoditas'])} kelas ${h['kelas']} · ${formatKg((h['berat_kirim_gram'] as num).toInt())} · '
                              'dikirim ${formatTanggal(h['tanggal_kirim'])} dari ${h['wilayah']} ke ${h['tujuan']}',
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              children: [
                                if (h['terlacak_sistem'] == true)
                                  const Lencana('Semua asal tercatat sampai lahan')
                                else
                                  Lencana('Sebagian asal belum tercatat lengkap', latar: lencanaKuning.$1, warna: lencanaKuning.$2),
                                if (ut != null)
                                  ut['tertelusur'] == true
                                      ? const Lencana('Lolos uji telusur petugas mutu')
                                      : Lencana('Uji telusur petugas mutu: belum lolos', latar: lencanaMerah.$1, warna: lencanaMerah.$2),
                              ],
                            ),
                            const Divider(height: 24),
                            Text('Asal petani dalam batch ini (${asal.length})', style: const TextStyle(fontWeight: FontWeight.w600)),
                            for (final a in asal)
                              ListTile(
                                key: Key('asal_${a['petani']}'),
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.agriculture_outlined, color: Warna.teal),
                                title: Text('${a['petani']} · Desa ${a['desa']}'),
                                subtitle: Text('${formatKg((a['berat_gram'] as num).toInt())} dari ${a['transaksi']} transaksi · ${_ha(a['lahan_ha'])}'),
                              ),
                            const SizedBox(height: 8),
                            const Text(
                              'Nama petani disamarkan. Kontak dan data pribadi petani tidak ditampilkan di portal ini, sesuai kebijakan data koperasi.',
                              style: TextStyle(color: Warna.abu, fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
