import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'tema.dart';

/// Memindai QR. Bawaan: QR aktivasi dari web koperasi (berlaku 15 menit), isi "NR1:XXXX-XXXX".
/// [LayarPindaiQr.struk]: QR struk transaksi "NRS1:KODE" (cek grading petugas mutu).
class LayarPindaiQr extends StatefulWidget {
  const LayarPindaiQr({super.key})
    : pola = r'^NR1:[A-Z2-9]{4}-?[A-Z2-9]{4}$',
      judul = 'Pindai QR dari admin',
      petunjuk = 'Arahkan kamera ke QR di layar admin koperasi.',
      salah = 'Ini bukan QR aktivasi NusaRempah.';
  const LayarPindaiQr.struk({super.key})
    : pola = r'^NRS1:[A-Z2-9]{10}$',
      judul = 'Pindai QR struk',
      petunjuk = 'Arahkan kamera ke QR di struk atau label karung.',
      salah = 'Ini bukan QR struk NusaRempah.';
  const LayarPindaiQr.batch({super.key})
    : pola = r'^NRB1:[A-Z2-9]{10}$',
      judul = 'Pindai label batch',
      petunjuk = 'Arahkan kamera ke QR di label batch.',
      salah = 'Ini bukan label batch NusaRempah.';
  final String pola, judul, petunjuk, salah;

  @override
  State<LayarPindaiQr> createState() => _LayarPindaiQrState();
}

class _LayarPindaiQrState extends State<LayarPindaiQr> {
  bool _selesai = false;
  String? _pesan;

  void _deteksi(BarcodeCapture c) {
    if (_selesai) return;
    for (final b in c.barcodes) {
      final v = b.rawValue;
      if (v == null) continue;
      if (RegExp(widget.pola).hasMatch(v)) {
        _selesai = true;
        Navigator.pop(context, v);
        return;
      }
      setState(() => _pesan = widget.salah);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.judul)),
    body: Stack(
      children: [
        MobileScanner(
          onDetect: _deteksi,
          errorBuilder: (context, e) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Kamera tidak bisa dibuka (${e.errorCode.name}). Izinkan kamera, atau ketik kode secara manual.', textAlign: TextAlign.center),
            ),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            width: double.infinity,
            color: Colors.black54,
            padding: const EdgeInsets.all(16),
            child: Text(
              _pesan ?? widget.petunjuk,
              textAlign: TextAlign.center,
              style: TextStyle(color: _pesan == null ? Colors.white : Warna.kuning, fontSize: 15),
            ),
          ),
        ),
      ],
    ),
  );
}
