import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../state/app_state.dart';
import '../state/data_lapangan.dart';
import 'tema.dart';
import 'umum.dart';

/// Tab "Bayar & fee" pengumpul: uang tunai yang harus diserahkan, status bayar petani (F5),
/// dan pendapatan fee (P2). Semua dari data terakhir di HP; konfirmasi serah tunai bisa tanpa sinyal.
class TabBayarFee extends StatelessWidget {
  const TabBayarFee({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state.data,
    builder: (context, _) {
      final d = state.data;
      final tunai = d.bayarTunai.where((b) => b.status == 'dijadwalkan').toList();
      final selesai = d.bayarTunai.where((b) => b.status == 'dibayar').toList();
      final hitung = <String, int>{};
      for (final t in d.transaksi) {
        final st = d.statusBayar[t.id]?.status ?? 'belum';
        hitung[st] = (hitung[st] ?? 0) + 1;
      }
      final f = d.fee;
      return ListView(
        key: const Key('tabBayar'),
        padding: const EdgeInsets.all(16),
        children: [
          const JudulBagian('Uang tunai untuk diserahkan'),
          if (tunai.isEmpty)
            const Card(
              child: ListTile(
                leading: Icon(Icons.payments_outlined),
                title: Text('Tidak ada uang tunai yang harus diserahkan'),
                subtitle: Text('Bila koperasi membayar petani tunai lewat Anda, daftarnya muncul di sini.'),
              ),
            )
          else
            for (final b in tunai) _KartuTunai(state: state, b: b),
          if (selesai.isNotEmpty)
            for (final b in selesai)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.check_circle, color: Warna.teal),
                  title: Text('${b.petani} · ${formatRupiah(b.jumlah)}'),
                  subtitle: Text('Sudah diserahkan${b.dibayarPada == null ? '' : ' · ${formatWaktu(b.dibayarPada!)}'}'),
                ),
              ),
          const JudulBagian('Status bayar petani (90 hari)'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  BarisInfo('Lunas', '${hitung['dibayar'] ?? 0} transaksi'),
                  BarisInfo('Dijadwalkan', '${hitung['dijadwalkan'] ?? 0} transaksi'),
                  BarisInfo('Belum dibayar', '${hitung['belum'] ?? 0} transaksi'),
                  if ((hitung['sebagian'] ?? 0) > 0) BarisInfo('Kurang bayar (setelah koreksi)', '${hitung['sebagian']} transaksi'),
                  if ((hitung['lebih_bayar'] ?? 0) > 0) BarisInfo('Lebih bayar (setelah koreksi)', '${hitung['lebih_bayar']} transaksi'),
                  const SizedBox(height: 4),
                  const Text('Status per transaksi tampil di Riwayat.', style: TextStyle(fontSize: 12, color: Warna.abu)),
                ],
              ),
            ),
          ),
          JudulBagian('Pendapatan saya (fee ${(f.basisPoin / 100).toStringAsFixed(1).replaceAll('.', ',')}%)'),
          Card(
            key: const Key('kartuFee'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BarisInfo('Siap dibayar', '${formatRupiah(f.siap)} (${f.nSiap} trx)', tebal: true),
                  BarisInfo('Ditahan (selisih timbang)', '${formatRupiah(f.ditahan)} (${f.nDitahan} trx)'),
                  BarisInfo('Menyusul (belum sampai gudang)', '± ${formatRupiah(f.menyusul)} (${f.nMenyusul} trx)'),
                  const SizedBox(height: 6),
                  const Text(
                    'Fee dihitung dari berat yang diterima gudang setelah timbang ulang. Selisih di atas batas menahan fee sampai diperiksa keuangan. Dibayar mingguan.',
                    style: TextStyle(fontSize: 12, color: Warna.abu),
                  ),
                ],
              ),
            ),
          ),
          if (f.dibayar.isNotEmpty) ...[
            const JudulBagian('Fee yang sudah dibayar'),
            for (final (w, jumlah, n, ruj) in f.dibayar)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.account_balance_wallet_outlined),
                  title: Text(formatRupiah(jumlah)),
                  subtitle: Text('${formatWaktu(w)} · $n transaksi${ruj == null ? '' : ' · $ruj'}'),
                ),
              ),
          ],
          const SizedBox(height: 8),
          Text(
            d.waktuCermin == null ? 'Belum pernah sinkron.' : 'Data per ${formatWaktu(d.waktuCermin!)}. Sinkron untuk memperbarui.',
            style: const TextStyle(fontSize: 12, color: Warna.abu),
          ),
        ],
      );
    },
  );
}

class _KartuTunai extends StatelessWidget {
  const _KartuTunai({required this.state, required this.b});
  final AppState state;
  final BayarTunaiV b;

  @override
  Widget build(BuildContext context) => Card(
    key: Key('tunai_${b.kode}'),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${b.petani} · ${formatRupiah(b.jumlah)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          Text('Kode ${b.kode} · jadwal ${formatTanggal(b.tanggalJadwal)}'),
          Text('Struk: ${b.struk.join(', ')}', style: const TextStyle(fontSize: 12, color: Warna.abu)),
          const SizedBox(height: 8),
          if (b.kirim != null)
            Wrap(
              spacing: 6,
              children: [
                const Pil('Sudah diserahkan', ikon: Icons.check),
                LabelKirim(b.kirim!),
              ],
            )
          else
            FilledButton.icon(
              key: Key('serahkan_${b.kode}'),
              onPressed: () async {
                final ok = await konfirmasi(
                  context,
                  judul: 'Uang sudah diserahkan?',
                  isi: 'Pastikan ${formatRupiah(b.jumlah)} sudah diterima ${b.petani}. Konfirmasi ini tercatat dan tidak bisa dibatalkan dari HP.',
                  ya: 'Sudah diserahkan',
                );
                if (!ok) return;
                await state.data.serahkanTunai(b.id);
                state.sinkron();
              },
              icon: const Icon(Icons.handshake_outlined),
              label: const Text('Sudah diserahkan ke petani'),
            ),
        ],
      ),
    ),
  );
}
