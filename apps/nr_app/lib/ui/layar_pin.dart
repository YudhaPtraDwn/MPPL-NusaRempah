import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../state/app_state.dart';
import 'tema.dart';

/// Membuat PIN (dua kali) atau membuka aplikasi dengan PIN. Bekerja tanpa internet.
class LayarPin extends StatefulWidget {
  const LayarPin({super.key, required this.state, required this.buat});

  final AppState state;
  final bool buat;

  @override
  State<LayarPin> createState() => _LayarPinState();
}

class _LayarPinState extends State<LayarPin> {
  String _isi = '';
  String? _pertama;
  String? _pesan;
  bool _memeriksa = false;

  Future<void> _tekan(String d) async {
    if (_memeriksa || _isi.length >= 6) return;
    setState(() {
      _isi += d;
      _pesan = null;
    });
    if (_isi.length == 6) await _selesai();
  }

  void _hapus() {
    if (_isi.isEmpty || _memeriksa) return;
    setState(() => _isi = _isi.substring(0, _isi.length - 1));
  }

  Future<void> _selesai() async {
    final pin = _isi;
    setState(() => _memeriksa = true);
    String? pesan;
    if (widget.buat) {
      if (_pertama == null) {
        final m = periksaPinBaru(pin);
        if (m == MasalahPin.terlaluMudah) {
          pesan = 'PIN terlalu mudah ditebak. Hindari angka sama atau berurutan.';
        } else {
          _pertama = pin;
        }
      } else if (_pertama != pin) {
        _pertama = null;
        pesan = 'PIN tidak sama. Ulangi dari awal.';
      } else {
        await widget.state.simpanPin(pin);
        return;
      }
    } else {
      final benar = await widget.state.bukaPin(pin);
      if (benar || !mounted) return;
      final sisa = widget.state.sisaPercobaanPin;
      pesan = 'PIN salah. Sisa $sisa kali percobaan sebelum aplikasi terkunci.';
    }
    if (!mounted) return;
    setState(() {
      _isi = '';
      _pesan = pesan;
      _memeriksa = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final nama = widget.state.sesi?.nama ?? '';
    final judul = widget.buat ? (_pertama == null ? 'Buat PIN 6 angka' : 'Ulangi PIN') : 'Masukkan PIN';
    final sub = widget.buat ? 'PIN dipakai untuk membuka aplikasi, juga saat tidak ada sinyal. Jangan beri tahu siapa pun.' : 'Halo, $nama';
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            const Spacer(),
            const Icon(Icons.lock_outline, size: 40, color: Warna.teal),
            const SizedBox(height: 12),
            Text(
              judul,
              key: const Key('judulPin'),
              style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(sub, style: t.bodyMedium, textAlign: TextAlign.center),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < 6; i++)
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 8),
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < _isi.length ? Warna.teal : Colors.transparent,
                      border: Border.all(color: Warna.teal, width: 2),
                    ),
                  ),
              ],
            ),
            SizedBox(
              height: 64,
              child: Center(
                child: _pesan == null
                    ? null
                    : Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(
                          _pesan!,
                          key: const Key('pesanPin'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Warna.merah, fontSize: 14),
                        ),
                      ),
              ),
            ),
            _Papan(onAngka: _tekan, onHapus: _hapus),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _Papan extends StatelessWidget {
  const _Papan({required this.onAngka, required this.onHapus});
  final void Function(String) onAngka;
  final VoidCallback onHapus;

  @override
  Widget build(BuildContext context) {
    Widget tombol(String label, {VoidCallback? aksi, Widget? ikon}) => SizedBox(
      width: 84,
      height: 64,
      child: TextButton(
        key: Key('pin_$label'),
        onPressed: aksi,
        style: TextButton.styleFrom(shape: const CircleBorder(), foregroundColor: Warna.navy),
        child: ikon ?? Text(label, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w500)),
      ),
    );
    final baris = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
    ];
    return Column(
      children: [
        for (final b in baris)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [for (final d in b) tombol(d, aksi: () => onAngka(d))],
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(width: 84, height: 64),
            tombol('0', aksi: () => onAngka('0')),
            tombol(
              'hapus',
              aksi: onHapus,
              ikon: const Icon(Icons.backspace_outlined, semanticLabel: 'Hapus'),
            ),
          ],
        ),
      ],
    );
  }
}
