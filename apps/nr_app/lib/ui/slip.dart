import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../state/app_state.dart';
import 'struk.dart';
import 'tema.dart';
import 'umum.dart';

/// Daftar slip yang perlu dikirim ke petani lewat WhatsApp (F10, P12):
/// ringkasan bulan lalu (tiap tanggal 1), slip koreksi, dan slip transaksi yang belum terkirim.
final _tombolKecil = FilledButton.styleFrom(minimumSize: const Size(80, 44), padding: const EdgeInsets.symmetric(horizontal: 16));

class LayarSlip extends StatelessWidget {
  const LayarSlip({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Slip & ringkasan petani')),
    body: ListenableBuilder(
      listenable: state.data,
      builder: (context, _) {
        final d = state.data;
        final ringkasan = d.ringkasanBulanan;
        final koreksi = d.slipKoreksiBelum;
        final belum = d.slipBelumDikirim;
        return ListView(
          key: const Key('layarSlip'),
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Slip dikirim lewat WhatsApp Anda ke nomor petani (gratis, pengganti SMS). Setelah WhatsApp terbuka, tekan Kirim di WhatsApp.',
              style: TextStyle(color: Warna.abu),
            ),
            JudulBagian(ringkasan.isEmpty ? 'Ringkasan bulanan' : 'Ringkasan ${labelBulan(ringkasan.first.bulan)}'),
            if (ringkasan.isEmpty)
              const Card(child: ListTile(title: Text('Tidak ada petani binaan yang bertransaksi bulan lalu.')))
            else
              for (final r in ringkasan)
                Card(
                  key: Key('ringkasan_${r.petaniId}'),
                  child: ListTile(
                    title: Text(r.petani),
                    subtitle: Text(
                      '${r.transaksi} transaksi · ${formatKg(r.beratGram)} · ${formatRupiah(r.total)}\n'
                      'Dibayar ${formatRupiah(r.terbayar)}${r.sisa > 0 ? ' · sisa ${formatRupiah(r.sisa)}' : ''}${r.noHp == null ? '\nNomor HP belum ada' : ''}',
                    ),
                    isThreeLine: true,
                    trailing: r.terkirim
                        ? const Pil('Terkirim', ikon: Icons.check)
                        : FilledButton(
                            key: Key('kirimRingkasan_${r.petaniId}'),
                            onPressed: () async {
                              if (await kirimWhatsApp(context, r.noHp, teksRingkasan(r, latihan: state.latihan))) {
                                await d.catatSlip(petaniId: r.petaniId, bulan: r.bulan);
                              }
                            },
                            style: _tombolKecil,
                            child: const Text('Kirim'),
                          ),
                  ),
                ),
            if (koreksi.isNotEmpty) ...[
              const JudulBagian('Slip koreksi belum dikirim'),
              for (final k in koreksi)
                if (d.cariTransaksi(k.transaksiId) case final t?)
                  Card(
                    child: ListTile(
                      title: Text('${t.petaniNama} · struk ${t.kodeStruk}'),
                      subtitle: Text('Berlaku: ${formatKg(t.beratGram)} · ${formatRupiah(t.total)}'),
                      trailing: FilledButton(
                        key: Key('kirimKoreksi_${t.kodeStruk}'),
                        onPressed: () async {
                          if (await kirimWhatsApp(context, d.cariPetani(t.petaniId)?.noHp, teksSlipKoreksi(t, latihan: state.latihan))) {
                            await d.catatSlip(koreksiId: k.id);
                          }
                        },
                        style: _tombolKecil,
                        child: const Text('Kirim'),
                      ),
                    ),
                  ),
            ],
            JudulBagian('Slip transaksi belum dikirim (${belum.length})'),
            if (belum.isEmpty)
              const Card(
                child: ListTile(
                  leading: Icon(Icons.check_circle, color: Warna.teal),
                  title: Text('Semua slip 30 hari terakhir sudah dikirim.'),
                ),
              )
            else
              for (final t in belum)
                Card(
                  child: ListTile(
                    title: Text('${t.petaniNama} · ${formatRupiah(t.total)}'),
                    subtitle: Text('${t.komoditas.label} ${t.kelas.kode} · ${formatKg(t.beratGram)} · ${formatWaktu(t.waktu)}'),
                    trailing: FilledButton(
                      key: Key('kirimSlip_${t.kodeStruk}'),
                      onPressed: () async {
                        if (await kirimWhatsApp(context, d.cariPetani(t.petaniId)?.noHp, teksSlip(t, latihan: state.latihan))) {
                          await d.catatSlip(transaksiId: t.id);
                        }
                      },
                      style: _tombolKecil,
                      child: const Text('Kirim'),
                    ),
                  ),
                ),
          ],
        );
      },
    ),
  );
}
