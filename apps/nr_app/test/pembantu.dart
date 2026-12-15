import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:nr_app/data/backend_demo.dart';
import 'package:nr_app/data/db.dart';
import 'package:nr_app/data/penyimpanan_aman.dart';
import 'package:nr_app/domain/hash_pin.dart';
import 'package:nr_app/state/app_state.dart';

/// Jam yang bisa dimajukan dalam pengujian.
class JamUji {
  DateTime sekarang = DateTime(2027, 12, 13, 9);
  DateTime call() => sekarang;
  void maju(Duration d) => sekarang = sekarang.add(d);
}

class Rakitan {
  Rakitan({DbLokal? db, PenyimpananMemori? aman, BackendDemo? backend, JamUji? jam})
    : jam = jam ?? JamUji(),
      db = db ?? DbLokal(NativeDatabase.memory()),
      aman = aman ?? PenyimpananMemori() {
    // Setiap uji memakai DB memori sendiri; peringatan "dibuat berkali-kali" tidak relevan.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    this.backend = backend ?? BackendDemo(jam: this.jam.call);
  }

  final JamUji jam;
  final DbLokal db;
  final PenyimpananMemori aman;
  late final BackendDemo backend;

  /// State baru di atas DB & penyimpanan yang sama (= aplikasi dibuka ulang).
  AppState buatState() => AppState(
    db: db,
    aman: aman,
    backend: backend,
    info: const InfoPerangkat(model: 'Uji', versiApp: '0.1.0+1'),
    hashPin: const HashPin(iterasi: 1000),
    jam: jam.call,
  );
}
