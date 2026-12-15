import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'data/backend.dart';
import 'data/backend_demo.dart';
import 'data/backend_supabase.dart';
import 'data/db.dart';
import 'data/penyimpanan_aman.dart';
import 'konfigurasi.dart';
import 'state/app_state.dart';
import 'ui/aplikasi.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final aman = PenyimpananKeystore();
  final kunciDb = await aman.ambilAtauBuat(PenyimpananAman.kunciDb);
  final dir = await getApplicationSupportDirectory();
  final db = DbLokal(bukaTerenkripsi(File(p.join(dir.path, 'nusarempah.db')), kunciDb));

  final paket = await PackageInfo.fromPlatform();
  final android = Platform.isAndroid ? await DeviceInfoPlugin().androidInfo : null;
  final info = InfoPerangkat(
    model: android == null ? 'tidak diketahui' : '${android.manufacturer} ${android.model}',
    versiApp: '${paket.version}+${paket.buildNumber}',
  );

  final Backend backend = Konfigurasi.modeDemo ? BackendDemo() : BackendSupabase(url: Konfigurasi.supabaseUrl, kunciPublik: Konfigurasi.supabaseKey);

  final state = AppState(db: db, aman: aman, backend: backend, info: info);
  runApp(AplikasiNusaRempah(state: state, modeDemo: Konfigurasi.modeDemo));
  await state.mulai();
}
