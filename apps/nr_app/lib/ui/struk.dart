import 'dart:io';

import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../state/app_state.dart';
import '../state/data_lapangan.dart';
import 'tema.dart';
import 'umum.dart';

/// Isi slip WhatsApp (≤ 160 karakter, sama dengan format SMS dokumen).
/// Pengganti gratis untuk slip SMS (keputusan Rilis 1).
String teksSlip(TransaksiV t, {bool latihan = false}) {
  final tgl = '${t.waktu.day.toString().padLeft(2, '0')}/${t.waktu.month.toString().padLeft(2, '0')}';
  String susun(String nama) =>
      '${latihan ? 'LATIHAN ' : ''}NusaRempah $tgl struk ${t.kodeStruk}: $nama jual '
      '${t.komoditas.label} ${t.kelas.kode} ${formatKg(t.beratGram)} x ${formatRupiah(t.hargaPerKg)} = ${formatRupiah(t.total)}';
  var nama = t.petaniNama;
  var s = susun(nama);
  while (s.length > 160 && nama.length > 4) {
    nama = nama.substring(0, nama.length - 1);
    s = susun('$nama.');
  }
  return s.length > 160 ? s.substring(0, 160) : s;
}

/// Slip koreksi (F10): nilai berlaku setelah koreksi disetujui.
String teksSlipKoreksi(TransaksiV t, {bool latihan = false}) {
  final s =
      '${latihan ? 'LATIHAN ' : ''}NusaRempah KOREKSI struk ${t.kodeStruk} disetujui. Berlaku: ${t.komoditas.label} ${t.kelas.kode} '
      '${formatKg(t.beratGram)} x ${formatRupiah(t.hargaPerKg)} = ${formatRupiah(t.total)}';
  return s.length > 160 ? s.substring(0, 160) : s;
}

const _namaBulan = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
String labelBulan(DateTime b) => '${_namaBulan[b.month - 1]} ${b.year}';

/// Ringkasan bulanan (P12), ≤ 160 karakter.
String teksRingkasan(RingkasanBulananV r, {bool latihan = false}) {
  String susun(String nama) =>
      '${latihan ? 'LATIHAN ' : ''}NusaRempah ringkasan ${labelBulan(r.bulan)} $nama: ${r.transaksi} trx ${formatKg(r.beratGram)} '
      '${formatRupiah(r.total)}; dibayar ${formatRupiah(r.terbayar)}${r.sisa > 0 ? ', sisa ${formatRupiah(r.sisa)}' : ''}';
  var nama = r.petani;
  var s = susun(nama);
  while (s.length > 160 && nama.length > 4) {
    nama = nama.substring(0, nama.length - 1);
    s = susun('$nama.');
  }
  return s.length > 160 ? s.substring(0, 160) : s;
}

/// Pembuka tautan (diganti di uji).
Future<bool> Function(Uri) bukaTautan = (u) => launchUrl(u, mode: LaunchMode.externalApplication);

/// Membuka WhatsApp berisi [teks] ke nomor petani. true bila WhatsApp terbuka.
Future<bool> kirimWhatsApp(BuildContext context, String? noHp, String teks) async {
  final no = nomorWa(noHp);
  final isi = Uri.encodeComponent(teks);
  bool ok;
  try {
    ok = await bukaTautan(Uri.parse(no == null ? 'https://wa.me/?text=$isi' : 'https://wa.me/$no?text=$isi'));
  } catch (_) {
    ok = false;
  }
  if (!ok && context.mounted) pesanSingkat(context, 'WhatsApp tidak bisa dibuka di HP ini.');
  return ok;
}

/// Nomor HP Indonesia ke format wa.me (tanpa +).
String? nomorWa(String? hp) {
  if (hp == null || hp.isEmpty) return null;
  final d = hp.replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('0')) return '62${d.substring(1)}';
  return d;
}

class LayarStruk extends StatefulWidget {
  const LayarStruk({super.key, required this.state, required this.transaksiId, this.baru = false});
  final AppState state;
  final String transaksiId;

  /// Dibuka langsung setelah mencatat (bukan dari riwayat).
  final bool baru;

  @override
  State<LayarStruk> createState() => _LayarStrukState();
}

class _LayarStrukState extends State<LayarStruk> {
  int _cetakKe = 0;

  @override
  void initState() {
    super.initState();
    // Struk pertama = asli; dibuka lagi = SALINAN (jumlahnya dicatat ke server).
    widget.state.data.catatCetak(widget.transaksiId).then((n) {
      if (mounted) setState(() => _cetakKe = n);
    });
  }

  TransaksiV get _t => widget.state.data.cariTransaksi(widget.transaksiId)!;

  Future<void> _kirimWa() async {
    final t = _t;
    final p = widget.state.data.cariPetani(t.petaniId);
    if (await kirimWhatsApp(context, p?.noHp, teksSlip(t, latihan: widget.state.latihan))) {
      await widget.state.data.catatSlip(transaksiId: t.id);
    }
  }

  Future<void> _bagikanPdf() async {
    final t = _t;
    final s = widget.state;
    final doc = pw.Document();
    final salinan = _cetakKe > 1;
    pw.Widget baris(String a, String b, {bool tebal = false}) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(a, style: const pw.TextStyle(fontSize: 9)),
          pw.Text(
            b,
            style: pw.TextStyle(fontSize: tebal ? 11 : 9, fontWeight: tebal ? pw.FontWeight.bold : null),
          ),
        ],
      ),
    );
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.roll80,
        build: (c) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            if (s.latihan)
              pw.Text(
                'LATIHAN - BUKAN STRUK SAH',
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
              ),
            pw.Text(
              'KOPERASI NUSAREMPAH',
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12),
            ),
            pw.Text('Struk pembelian${salinan ? ' - SALINAN ke-${_cetakKe - 1}' : ''}', textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
            pw.Divider(),
            baris('Waktu', formatWaktu(t.waktu)),
            baris('Petani', t.petaniNama),
            baris('Pengumpul', s.sesi?.nama ?? '-'),
            baris('Komoditas', '${t.komoditas.label} kelas ${t.kelas.kode}'),
            if (t.alasan.isNotEmpty) baris('Alasan mutu', t.alasan.map((a) => a.label).join(', ')),
            baris('Berat', formatKg(t.beratGram)),
            baris('Harga/kg${t.hargaVersi == null ? '' : ' (v${t.hargaVersi})'}', formatRupiah(t.hargaPerKg)),
            pw.Divider(),
            baris('TOTAL', formatRupiah(t.total), tebal: true),
            pw.SizedBox(height: 8),
            pw.Center(
              child: pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: isiQrStruk(t.kodeStruk), width: 90, height: 90),
            ),
            pw.SizedBox(height: 4),
            pw.Text('Kode struk ${t.kodeStruk}', textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
            pw.Text('Harga di struk ini final bagi petani.', textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 8)),
          ],
        ),
      ),
    );
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/struk-${t.kodeStruk}.pdf');
    await f.writeAsBytes(await doc.save());
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(f.path, mimeType: 'application/pdf')],
        text: teksSlip(t, latihan: s.latihan),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final t = _t;
        final salinan = _cetakKe > 1;
        return Scaffold(
          appBar: AppBar(title: Text(widget.baru ? 'Transaksi tersimpan' : 'Struk')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (widget.baru)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Pil('Tersimpan di HP. Terkirim otomatis saat ada sinyal.', ikon: Icons.check_circle),
                ),
              Card(
                key: const Key('struk'),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (s.latihan)
                        const Text(
                          'LATIHAN · BUKAN STRUK SAH',
                          key: Key('strukLatihan'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Warna.merah, fontWeight: FontWeight.w800, letterSpacing: 1),
                        ),
                      const Text(
                        'KOPERASI NUSAREMPAH',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                      ),
                      Text(
                        salinan ? 'Struk pembelian · SALINAN ke-${_cetakKe - 1}' : 'Struk pembelian',
                        key: const Key('jenisStruk'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Warna.abu),
                      ),
                      const Divider(height: 24),
                      BarisInfo('Waktu', formatWaktu(t.waktu)),
                      BarisInfo('Petani', t.petaniNama),
                      BarisInfo('Pengumpul', s.sesi?.nama ?? '-'),
                      BarisInfo('Komoditas', '${t.komoditas.label} · kelas ${t.kelas.kode}'),
                      if (t.alasan.isNotEmpty) BarisInfo('Alasan mutu', t.alasan.map((a) => a.label).join(', ')),
                      BarisInfo('Berat', formatKg(t.beratGram)),
                      BarisInfo('Harga/kg', '${formatRupiah(t.hargaPerKg)}${t.hargaVersi == null ? '' : ' (versi ${t.hargaVersi})'}'),
                      const Divider(height: 24),
                      BarisInfo('TOTAL', formatRupiah(t.total), tebal: true),
                      const SizedBox(height: 16),
                      Center(
                        child: QrImageView(data: isiQrStruk(t.kodeStruk), size: 168, backgroundColor: Colors.white),
                      ),
                      Text(
                        'Kode struk ${t.kodeStruk}',
                        key: const Key('kodeStruk'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w600, letterSpacing: 1),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Harga di struk ini final bagi petani. QR hanya berisi kode acak.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: Warna.abu),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const Key('kirimWa'),
                onPressed: _kirimWa,
                icon: const Icon(Icons.chat_outlined),
                label: Text(s.data.slipTransaksi(t.id) == 0 ? 'Kirim slip lewat WhatsApp' : 'Kirim ulang slip WhatsApp'),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  s.data.slipTransaksi(t.id) == 0 ? 'Slip belum dikirim ke petani.' : 'Slip sudah dibuka di WhatsApp ${s.data.slipTransaksi(t.id)} kali.',
                  key: const Key('statusSlip'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: Warna.abu),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('bagikanPdf'),
                onPressed: _bagikanPdf,
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('Bagikan / cetak PDF'),
              ),
              const SizedBox(height: 8),
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Selesai')),
            ],
          ),
        );
      },
    );
  }
}
