import 'package:flutter/material.dart';

import '../state/app_state.dart';
import 'layar_aktivasi.dart';
import 'layar_pin.dart';
import 'layar_utama.dart';
import 'tema.dart';

class AplikasiNusaRempah extends StatelessWidget {
  const AplikasiNusaRempah({super.key, required this.state, this.modeDemo = false});
  final AppState state;
  final bool modeDemo;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NusaRempah',
      debugShowCheckedModeBanner: false,
      theme: temaNusaRempah(),
      home: ListenableBuilder(
        listenable: state,
        builder: (context, _) => switch (state.fase) {
          Fase.memuat => const Scaffold(body: Center(child: CircularProgressIndicator())),
          Fase.aktivasi => LayarAktivasi(state: state, modeDemo: modeDemo),
          Fase.terkunci => LayarAktivasi(state: state, terkunci: true, modeDemo: modeDemo),
          Fase.buatPin => LayarPin(key: const ValueKey('buat'), state: state, buat: true),
          Fase.masukPin => LayarPin(key: const ValueKey('masuk'), state: state, buat: false),
          Fase.utama => LayarUtama(state: state, modeDemo: modeDemo),
        },
      ),
    );
  }
}
