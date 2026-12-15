import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../state/data_lapangan.dart';
import 'tema.dart';

/// Spanduk peringatan di bawah judul.
class Spanduk extends StatelessWidget {
  const Spanduk({super.key, required this.warna, required this.teks, required this.ikon, required this.pesan});
  final Color warna;
  final Color teks;
  final IconData ikon;
  final String pesan;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: warna,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(ikon, size: 20, color: teks),
        const SizedBox(width: 10),
        Expanded(
          child: Text(pesan, style: TextStyle(color: teks, fontSize: 14)),
        ),
      ],
    ),
  );
}

class BarisInfo extends StatelessWidget {
  const BarisInfo(this.label, this.isi, {super.key, this.tebal = false, this.lebarLabel = 112});
  final String label;
  final String isi;
  final bool tebal;
  final double lebarLabel;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: lebarLabel,
          child: Text(label, style: const TextStyle(fontSize: 14, color: Warna.abu)),
        ),
        Expanded(
          child: Text(
            isi,
            style: TextStyle(fontSize: tebal ? 16 : 14, fontWeight: tebal ? FontWeight.w700 : FontWeight.w400),
          ),
        ),
      ],
    ),
  );
}

/// Keadaan kosong yang menjelaskan langkah berikutnya.
class Kosong extends StatelessWidget {
  const Kosong({super.key, required this.ikon, required this.judul, required this.pesan, this.aksi});
  final IconData ikon;
  final String judul;
  final String pesan;
  final Widget? aksi;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(ikon, size: 48, color: Warna.abu),
          const SizedBox(height: 12),
          Text(
            judul,
            textAlign: TextAlign.center,
            style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            pesan,
            textAlign: TextAlign.center,
            style: t.bodyMedium?.copyWith(color: Warna.abu),
          ),
          if (aksi != null) ...[const SizedBox(height: 16), aksi!],
        ],
      ),
    );
  }
}

/// Layar yang dibangun di rilis berikutnya: jujur menyebut rilisnya.
class RilisNanti extends StatelessWidget {
  const RilisNanti({super.key, required this.judul, required this.rilis, required this.ikon});
  final String judul;
  final String rilis;
  final IconData ikon;

  @override
  Widget build(BuildContext context) => Center(
    child: Kosong(ikon: ikon, judul: judul, pesan: 'Layar ini dibangun di $rilis.'),
  );
}

/// Label kecil status kirim (tidak tampil untuk data yang sudah di server).
class LabelKirim extends StatelessWidget {
  const LabelKirim(this.status, {super.key});
  final StatusKirim status;

  @override
  Widget build(BuildContext context) => switch (status) {
    StatusKirim.terkirim => const SizedBox.shrink(),
    StatusKirim.tertunda => const _Pil('Belum terkirim', Warna.kuning, Warna.kuningTua, Icons.cloud_upload_outlined),
    StatusKirim.ditolak => const _Pil('Ditolak server', Warna.merahMuda, Warna.merah, Icons.error_outline),
  };
}

class _Pil extends StatelessWidget {
  const _Pil(this.teks, this.latar, this.warna, this.ikon);
  final String teks;
  final Color latar;
  final Color warna;
  final IconData ikon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: latar, borderRadius: BorderRadius.circular(20)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(ikon, size: 14, color: warna),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            teks,
            style: TextStyle(fontSize: 12, color: warna, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}

class Pil extends StatelessWidget {
  const Pil(this.teks, {super.key, this.latar = Warna.tealMuda, this.warna = Warna.teal, this.ikon = Icons.check_circle_outline});
  final String teks;
  final Color latar;
  final Color warna;
  final IconData ikon;

  @override
  Widget build(BuildContext context) => _Pil(teks, latar, warna, ikon);
}

/// Pilihan tunggal berupa chip besar (sedikit ketikan, target sentuh ≥ 48 dp).
class PilihChip<T> extends StatelessWidget {
  const PilihChip({super.key, required this.pilihan, required this.label, required this.terpilih, required this.onPilih, this.awalanKunci});
  final List<T> pilihan;
  final String Function(T) label;
  final T? terpilih;
  final void Function(T) onPilih;
  final String? awalanKunci;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final p in pilihan)
        ChoiceChip(
          key: awalanKunci == null ? null : Key('$awalanKunci${label(p)}'),
          label: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Text(label(p), style: const TextStyle(fontSize: 15)),
          ),
          selected: p == terpilih,
          onSelected: (_) => onPilih(p),
        ),
    ],
  );
}

class JudulBagian extends StatelessWidget {
  const JudulBagian(this.teks, {super.key});
  final String teks;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Text(teks, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
  );
}

void pesanSingkat(BuildContext context, String pesan) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pesan)));

Future<bool> konfirmasi(BuildContext context, {required String judul, required String isi, String ya = 'Ya', String tidak = 'Batal'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(judul),
        content: Text(isi),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tidak)),
          FilledButton(
            key: const Key('konfirmasiYa'),
            style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
            onPressed: () => Navigator.pop(c, true),
            child: Text(ya),
          ),
        ],
      ),
    ) ??
    false;

String labelKelas(Kelas k) => 'Kelas ${k.kode}';

/// "13 Des 2027" (tanpa jam).
String formatTanggal(DateTime t) => formatWaktu(t).split(',').first;
