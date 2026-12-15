import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nr_core/nr_core.dart';

import '../data/backend.dart';
import '../state/app_state.dart';
import '../state/data_lapangan.dart';
import 'batch.dart';
import 'nota_kertas.dart';
import 'tema.dart';
import 'umum.dart';

/// Bagian "Gudang": Terima · Stok · Opname · Batch.
class TabGudang extends StatelessWidget {
  const TabGudang({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final nota = state.punya(Izin.notaKertasInput);
    return DefaultTabController(
      length: nota ? 5 : 4,
      child: Column(
        children: [
          Material(
            color: Colors.white,
            child: TabBar(
              isScrollable: true,
              tabs: [
                const Tab(text: 'Terima'),
                if (nota) const Tab(key: Key('tabNotaKertas'), text: 'Nota kertas'),
                const Tab(text: 'Stok'),
                const Tab(text: 'Opname'),
                const Tab(key: Key('tabBatch'), text: 'Batch'),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              children: [
                DaftarTerima(state: state),
                if (nota) LayarNotaKertas(state: state),
                LayarStok(state: state),
                LayarOpname(state: state),
                LayarBatch(state: state),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

typedef _Kelompok = ({String pengumpulId, String pengumpul, Komoditas komoditas, Kelas kelas});

class DaftarTerima extends StatelessWidget {
  const DaftarTerima({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final d = state.data;
    final grup = <_Kelompok, List<TrxGudangV>>{};
    for (final t in d.trxGudang) {
      grup.putIfAbsent((pengumpulId: t.pengumpulId, pengumpul: t.pengumpul, komoditas: t.komoditas, kelas: t.kelas), () => []).add(t);
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Kiriman pengumpul yang belum ditimbang ulang', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        if (grup.isEmpty)
          const Kosong(
            ikon: Icons.local_shipping_outlined,
            judul: 'Tidak ada kiriman menunggu',
            pesan: 'Transaksi pengumpul muncul di sini setelah mereka sinkron. Tekan sinkron untuk memperbarui.',
          ),
        for (final e in grup.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: ListTile(
                key: Key('terima_${e.key.pengumpul}_${e.key.kelas.kode}'),
                title: Text('${e.key.pengumpul} · ${e.key.komoditas.label} ${e.key.kelas.kode}', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${e.value.length} transaksi · ${formatKg(e.value.fold(0, (s, t) => s + t.beratGram))} tercatat'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => LayarPenerimaan(state: state, trx: e.value),
                  ),
                ),
              ),
            ),
          ),
        if (d.penerimaan.isNotEmpty) const JudulBagian('Penerimaan terakhir'),
        for (final p in d.penerimaan.take(20))
          Card(
            child: ListTile(
              title: Text('${p.pengumpul} · ${p.komoditas.label} ${p.kelas.kode} · ${formatKg(p.timbangGram)}'),
              subtitle: Text(
                'Tercatat ${formatKg(p.tercatatGram)} · selisih ${p.selisihPersen.toStringAsFixed(1).replaceAll('.', ',')}% · ${formatWaktu(p.waktu)}'
                '${p.galat == null ? '' : '\n${pesanTolak(p.galat)}'}',
              ),
              trailing: Wrap(
                direction: Axis.vertical,
                spacing: 4,
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  LabelKirim(p.status),
                  if (p.perluPeriksa) const Pil('Diperiksa', latar: Warna.kuning, warna: Warna.kuningTua, ikon: Icons.warning_amber),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class LayarPenerimaan extends StatefulWidget {
  const LayarPenerimaan({super.key, required this.state, required this.trx});
  final AppState state;
  final List<TrxGudangV> trx;

  @override
  State<LayarPenerimaan> createState() => _LayarPenerimaanState();
}

class _LayarPenerimaanState extends State<LayarPenerimaan> {
  late final Set<String> _pilih = {for (final t in widget.trx) t.id};
  final _timbang = TextEditingController();
  String? _galat;

  @override
  Widget build(BuildContext context) {
    final p = widget.state.parameter;
    final dipilih = widget.trx.where((t) => _pilih.contains(t.id)).toList();
    final tercatat = dipilih.fold<int>(0, (s, t) => s + t.beratGram);
    final timbang = bacaKg(_timbang.text);
    final persen = (timbang != null && tercatat > 0) ? selisihTimbangPersen(tercatatGram: tercatat, timbangUlangGram: timbang) : null;
    final t0 = widget.trx.first;
    return Scaffold(
      appBar: AppBar(title: const Text('Timbang ulang')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '${t0.pengumpul} · ${t0.komoditas.label} kelas ${t0.kelas.kode}',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          for (final t in widget.trx)
            CheckboxListTile(
              value: _pilih.contains(t.id),
              onChanged: (v) => setState(() => v! ? _pilih.add(t.id) : _pilih.remove(t.id)),
              title: Text('${t.petani} · ${formatKg(t.beratGram)}'),
              subtitle: Text('Struk ${t.kodeStruk} · ${formatWaktu(t.waktu)}'),
            ),
          const SizedBox(height: 8),
          BarisInfo('Tercatat', formatKg(tercatat), tebal: true),
          const SizedBox(height: 8),
          TextField(
            key: const Key('beratTimbang'),
            controller: _timbang,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
            decoration: const InputDecoration(labelText: 'Berat timbang ulang di gudang', suffixText: 'kg'),
            onChanged: (_) => setState(() {}),
          ),
          if (persen != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Selisih ${persen.toStringAsFixed(1).replaceAll('.', ',')}%'
                '${persen > p.ambangSelisihTimbangPersen ? ' — di atas ${p.ambangSelisihTimbangPersen}%: ditandai untuk diperiksa & menahan fee terkait.' : ''}',
                key: const Key('selisih'),
                style: TextStyle(color: persen > p.ambangSelisihTimbangPersen ? Warna.kuningTua : Warna.teal, fontWeight: FontWeight.w600),
              ),
            ),
          if (_galat != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_galat!, style: const TextStyle(color: Warna.merah)),
            ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('simpanPenerimaan'),
            onPressed: () async {
              if (dipilih.isEmpty) return setState(() => _galat = 'Pilih minimal satu transaksi.');
              if (timbang == null || timbang <= 0) return setState(() => _galat = 'Isi berat timbang ulang.');
              await widget.state.data.catatPenerimaan(trx: dipilih, beratTimbangGram: timbang, p: p);
              widget.state.sinkron();
              if (!context.mounted) return;
              pesanSingkat(context, 'Penerimaan tersimpan; stok bertambah ${formatKg(timbang)}.');
              Navigator.pop(context);
            },
            child: const Text('Terima & masukkan ke stok'),
          ),
        ],
      ),
    );
  }
}

class LayarStok extends StatelessWidget {
  const LayarStok({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final d = state.data;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final k in Komoditas.values) ...[
          JudulBagian(k.label),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(children: [for (final c in Kelas.values) BarisInfo('Kelas ${c.kode}', formatKg(d.stokGram(k, c)), tebal: true)]),
            ),
          ),
        ],
        const SizedBox(height: 16),
        if (d.tertunda > 0) Text('Termasuk ${d.tertunda} catatan yang belum terkirim.', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('barangKeluar'),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => FormKeluar(state: state))),
          icon: const Icon(Icons.outbox_outlined),
          label: const Text('Catat barang keluar'),
        ),
        const JudulBagian('Riwayat keluar-masuk'),
        if (d.mutasi.isEmpty)
          const Kosong(ikon: Icons.swap_vert, judul: 'Belum ada mutasi', pesan: 'Saldo awal, penerimaan, dan barang keluar tampil di sini.')
        else
          for (final m in d.mutasi)
            Card(
              key: Key('mutasi_${m.jenis}_${m.keterangan}'),
              child: ListTile(
                leading: Icon(m.gram < 0 ? Icons.north_east : Icons.south_west, color: m.gram < 0 ? Warna.merah : Warna.teal),
                title: Text('${m.label} · ${m.komoditas.label} ${m.kelas.kode}'),
                subtitle: Text('${m.keterangan}\n${formatWaktu(m.waktu)}'),
                isThreeLine: true,
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${m.gram < 0 ? '−' : '+'}${formatKg(m.gram.abs())}',
                      style: TextStyle(fontWeight: FontWeight.w700, color: m.gram < 0 ? Warna.merah : Warna.teal),
                    ),
                    if (m.status != StatusKirim.terkirim) LabelKirim(m.status),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

class FormKeluar extends StatefulWidget {
  const FormKeluar({super.key, required this.state});
  final AppState state;

  @override
  State<FormKeluar> createState() => _FormKeluarState();
}

class _FormKeluarState extends State<FormKeluar> {
  Komoditas _k = Komoditas.cengkeh;
  Kelas _c = Kelas.a;
  final _berat = TextEditingController();
  final _tujuan = TextEditingController();
  String? _galat;

  @override
  Widget build(BuildContext context) {
    final d = widget.state.data;
    return Scaffold(
      appBar: AppBar(title: const Text('Barang keluar')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          PilihChip<Komoditas>(pilihan: Komoditas.values, label: (k) => k.label, terpilih: _k, onPilih: (k) => setState(() => _k = k)),
          const SizedBox(height: 8),
          PilihChip<Kelas>(pilihan: Kelas.values, label: labelKelas, terpilih: _c, onPilih: (c) => setState(() => _c = c)),
          const SizedBox(height: 8),
          Text('Stok saat ini ${formatKg(d.stokGram(_k, _c))}', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          TextField(
            controller: _berat,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Berat', suffixText: 'kg'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _tujuan,
            decoration: const InputDecoration(labelText: 'Tujuan / pembeli'),
          ),
          if (_galat != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_galat!, style: const TextStyle(color: Warna.merah)),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () async {
              final g = bacaKg(_berat.text);
              if (g == null || g <= 0) return setState(() => _galat = 'Isi berat.');
              if (g > d.stokGram(_k, _c)) return setState(() => _galat = 'Melebihi stok yang tercatat.');
              if (_tujuan.text.trim().length < 3) return setState(() => _galat = 'Isi tujuan.');
              await d.catatKeluar(komoditas: _k, kelas: _c, beratGram: g, tujuan: _tujuan.text);
              widget.state.sinkron();
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
  }
}

class LayarOpname extends StatelessWidget {
  const LayarOpname({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final d = state.data;
    final saldoAwal = !d.saldoAwalAda;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: saldoAwal ? Warna.kuning : null,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  saldoAwal ? 'Saldo awal gudang (sekali saat go-live)' : 'Opname bulanan',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                ),
                const SizedBox(height: 6),
                Text(
                  saldoAwal
                      ? 'Timbang semua stok fisik per kelas. Setelah ditandatangani keuangan di web, angka ini menjadi stok awal.'
                      : 'Timbang stok fisik per kelas. Opname tidak menimpa stok; selisih dicatat sebagai penyesuaian beralasan setelah ditandatangani keuangan.',
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  key: const Key('mulaiOpname'),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => FormOpname(state: state, mode: saldoAwal ? 'saldo_awal' : 'bulanan'),
                    ),
                  ),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: Text(saldoAwal ? 'Catat saldo awal' : 'Mulai opname'),
                ),
              ],
            ),
          ),
        ),
        if (d.opname.isNotEmpty) const JudulBagian('Riwayat opname'),
        for (final o in d.opname)
          Card(
            child: ListTile(
              title: Text('${o.mode == 'saldo_awal' ? 'Saldo awal' : 'Opname'} ${o.periode.month}/${o.periode.year}'),
              subtitle: Text(
                o.galat != null ? pesanTolak(o.galat) : (o.status == 'terkunci' ? 'Ditandatangani keuangan, terkunci' : 'Menunggu tanda tangan keuangan'),
              ),
              trailing: LabelKirim(o.kirim),
            ),
          ),
      ],
    );
  }
}

class FormOpname extends StatefulWidget {
  const FormOpname({super.key, required this.state, required this.mode});
  final AppState state;
  final String mode;

  @override
  State<FormOpname> createState() => _FormOpnameState();
}

class _FormOpnameState extends State<FormOpname> {
  final Map<(Komoditas, Kelas), TextEditingController> _fisik = {
    for (final k in Komoditas.values)
      for (final c in Kelas.values) (k, c): TextEditingController(),
  };
  final Map<(Komoditas, Kelas), TextEditingController> _alasan = {
    for (final k in Komoditas.values)
      for (final c in Kelas.values) (k, c): TextEditingController(),
  };
  String? _galat;

  @override
  Widget build(BuildContext context) {
    final d = widget.state.data;
    final saldo = widget.mode == 'saldo_awal';
    return Scaffold(
      appBar: AppBar(title: Text(saldo ? 'Saldo awal' : 'Opname bulanan')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Isi berat fisik hasil timbang. Kosongkan bila tidak ada stok (dianggap 0).', style: Theme.of(context).textTheme.bodySmall),
          for (final k in Komoditas.values) ...[
            JudulBagian(k.label),
            for (final c in Kelas.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 72,
                      child: Padding(padding: const EdgeInsets.only(top: 16), child: Text('Kelas ${c.kode}')),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          TextField(
                            key: Key('fisik_${k.kode}_${c.kode}'),
                            controller: _fisik[(k, c)],
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(suffixText: 'kg', helperText: saldo ? null : 'Sistem ${formatKg(d.stokGram(k, c))}'),
                            onChanged: (_) => setState(() {}),
                          ),
                          if (!saldo && (bacaKg(_fisik[(k, c)]!.text) ?? d.stokGram(k, c)) != d.stokGram(k, c) && _fisik[(k, c)]!.text.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: TextField(
                                controller: _alasan[(k, c)],
                                decoration: const InputDecoration(labelText: 'Alasan selisih', isDense: true),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
          if (_galat != null) Text(_galat!, style: const TextStyle(color: Warna.merah)),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('simpanOpname'),
            onPressed: () async {
              final baris = <(Komoditas, Kelas, int, String?)>[];
              for (final e in _fisik.entries) {
                final teks = e.value.text.trim();
                final g = teks.isEmpty ? 0 : bacaKg(teks);
                if (g == null) return setState(() => _galat = 'Ada berat yang tidak valid.');
                final sistem = d.stokGram(e.key.$1, e.key.$2);
                final alasan = _alasan[e.key]!.text.trim();
                if (!saldo && g != sistem && alasan.isEmpty) return setState(() => _galat = 'Isi alasan untuk setiap selisih.');
                if (saldo || teks.isNotEmpty || sistem != 0) baris.add((e.key.$1, e.key.$2, g, alasan.isEmpty ? null : alasan));
              }
              if (!await konfirmasi(
                context,
                judul: 'Simpan ${saldo ? 'saldo awal' : 'opname'}?',
                isi: 'Setelah disimpan, keuangan menandatangani di web koperasi.',
              )) {
                return;
              }
              await d.catatOpname(mode: widget.mode, baris: baris);
              widget.state.sinkron();
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Simpan (tanda tangan petugas gudang)'),
          ),
        ],
      ),
    );
  }
}
