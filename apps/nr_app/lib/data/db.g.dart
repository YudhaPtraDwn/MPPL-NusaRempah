// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'db.dart';

// ignore_for_file: type=lint
class $SesiTable extends Sesi with TableInfo<$SesiTable, SesiData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SesiTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _penggunaIdMeta = const VerificationMeta('penggunaId');
  @override
  late final GeneratedColumn<String> penggunaId = GeneratedColumn<String>(
    'pengguna_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _namaMeta = const VerificationMeta('nama');
  @override
  late final GeneratedColumn<String> nama = GeneratedColumn<String>('nama', aliasedName, false, type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _peranMeta = const VerificationMeta('peran');
  @override
  late final GeneratedColumn<String> peran = GeneratedColumn<String>('peran', aliasedName, false, type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _izinMeta = const VerificationMeta('izin');
  @override
  late final GeneratedColumn<String> izin = GeneratedColumn<String>(
    'izin',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _wilayahMeta = const VerificationMeta('wilayah');
  @override
  late final GeneratedColumn<String> wilayah = GeneratedColumn<String>('wilayah', aliasedName, true, type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _emailMeta = const VerificationMeta('email');
  @override
  late final GeneratedColumn<String> email = GeneratedColumn<String>('email', aliasedName, false, type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _perangkatIdMeta = const VerificationMeta('perangkatId');
  @override
  late final GeneratedColumn<String> perangkatId = GeneratedColumn<String>(
    'perangkat_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pinHashMeta = const VerificationMeta('pinHash');
  @override
  late final GeneratedColumn<Uint8List> pinHash = GeneratedColumn<Uint8List>(
    'pin_hash',
    aliasedName,
    true,
    type: DriftSqlType.blob,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _pinGaramMeta = const VerificationMeta('pinGaram');
  @override
  late final GeneratedColumn<Uint8List> pinGaram = GeneratedColumn<Uint8List>(
    'pin_garam',
    aliasedName,
    true,
    type: DriftSqlType.blob,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _pinIterasiMeta = const VerificationMeta('pinIterasi');
  @override
  late final GeneratedColumn<int> pinIterasi = GeneratedColumn<int>('pin_iterasi', aliasedName, true, type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _gagalPinMeta = const VerificationMeta('gagalPin');
  @override
  late final GeneratedColumn<int> gagalPin = GeneratedColumn<int>(
    'gagal_pin',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _nonaktifMeta = const VerificationMeta('nonaktif');
  @override
  late final GeneratedColumn<bool> nonaktif = GeneratedColumn<bool>(
    'nonaktif',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("nonaktif" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _terakhirSinkronMeta = const VerificationMeta('terakhirSinkron');
  @override
  late final GeneratedColumn<DateTime> terakhirSinkron = GeneratedColumn<DateTime>(
    'terakhir_sinkron',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _diaktifkanPadaMeta = const VerificationMeta('diaktifkanPada');
  @override
  late final GeneratedColumn<DateTime> diaktifkanPada = GeneratedColumn<DateTime>(
    'diaktifkan_pada',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    penggunaId,
    nama,
    peran,
    izin,
    wilayah,
    email,
    perangkatId,
    pinHash,
    pinGaram,
    pinIterasi,
    gagalPin,
    nonaktif,
    terakhirSinkron,
    diaktifkanPada,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sesi';
  @override
  VerificationContext validateIntegrity(Insertable<SesiData> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('pengguna_id')) {
      context.handle(_penggunaIdMeta, penggunaId.isAcceptableOrUnknown(data['pengguna_id']!, _penggunaIdMeta));
    } else if (isInserting) {
      context.missing(_penggunaIdMeta);
    }
    if (data.containsKey('nama')) {
      context.handle(_namaMeta, nama.isAcceptableOrUnknown(data['nama']!, _namaMeta));
    } else if (isInserting) {
      context.missing(_namaMeta);
    }
    if (data.containsKey('peran')) {
      context.handle(_peranMeta, peran.isAcceptableOrUnknown(data['peran']!, _peranMeta));
    } else if (isInserting) {
      context.missing(_peranMeta);
    }
    if (data.containsKey('izin')) {
      context.handle(_izinMeta, izin.isAcceptableOrUnknown(data['izin']!, _izinMeta));
    }
    if (data.containsKey('wilayah')) {
      context.handle(_wilayahMeta, wilayah.isAcceptableOrUnknown(data['wilayah']!, _wilayahMeta));
    }
    if (data.containsKey('email')) {
      context.handle(_emailMeta, email.isAcceptableOrUnknown(data['email']!, _emailMeta));
    } else if (isInserting) {
      context.missing(_emailMeta);
    }
    if (data.containsKey('perangkat_id')) {
      context.handle(_perangkatIdMeta, perangkatId.isAcceptableOrUnknown(data['perangkat_id']!, _perangkatIdMeta));
    } else if (isInserting) {
      context.missing(_perangkatIdMeta);
    }
    if (data.containsKey('pin_hash')) {
      context.handle(_pinHashMeta, pinHash.isAcceptableOrUnknown(data['pin_hash']!, _pinHashMeta));
    }
    if (data.containsKey('pin_garam')) {
      context.handle(_pinGaramMeta, pinGaram.isAcceptableOrUnknown(data['pin_garam']!, _pinGaramMeta));
    }
    if (data.containsKey('pin_iterasi')) {
      context.handle(_pinIterasiMeta, pinIterasi.isAcceptableOrUnknown(data['pin_iterasi']!, _pinIterasiMeta));
    }
    if (data.containsKey('gagal_pin')) {
      context.handle(_gagalPinMeta, gagalPin.isAcceptableOrUnknown(data['gagal_pin']!, _gagalPinMeta));
    }
    if (data.containsKey('nonaktif')) {
      context.handle(_nonaktifMeta, nonaktif.isAcceptableOrUnknown(data['nonaktif']!, _nonaktifMeta));
    }
    if (data.containsKey('terakhir_sinkron')) {
      context.handle(_terakhirSinkronMeta, terakhirSinkron.isAcceptableOrUnknown(data['terakhir_sinkron']!, _terakhirSinkronMeta));
    }
    if (data.containsKey('diaktifkan_pada')) {
      context.handle(_diaktifkanPadaMeta, diaktifkanPada.isAcceptableOrUnknown(data['diaktifkan_pada']!, _diaktifkanPadaMeta));
    } else if (isInserting) {
      context.missing(_diaktifkanPadaMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SesiData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SesiData(
      id: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}id'])!,
      penggunaId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}pengguna_id'])!,
      nama: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}nama'])!,
      peran: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}peran'])!,
      izin: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}izin'])!,
      wilayah: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}wilayah']),
      email: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}email'])!,
      perangkatId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}perangkat_id'])!,
      pinHash: attachedDatabase.typeMapping.read(DriftSqlType.blob, data['${effectivePrefix}pin_hash']),
      pinGaram: attachedDatabase.typeMapping.read(DriftSqlType.blob, data['${effectivePrefix}pin_garam']),
      pinIterasi: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}pin_iterasi']),
      gagalPin: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}gagal_pin'])!,
      nonaktif: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}nonaktif'])!,
      terakhirSinkron: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}terakhir_sinkron']),
      diaktifkanPada: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}diaktifkan_pada'])!,
    );
  }

  @override
  $SesiTable createAlias(String alias) {
    return $SesiTable(attachedDatabase, alias);
  }
}

class SesiData extends DataClass implements Insertable<SesiData> {
  final int id;
  final String penggunaId;
  final String nama;

  /// Semua peran HP orang ini, dipisah koma (multi-peran: menu gabungan).
  final String peran;

  /// Gabungan izin semua peran di kanal aplikasi, dipisah koma.
  final String izin;
  final String? wilayah;
  final String email;
  final String perangkatId;
  final Uint8List? pinHash;
  final Uint8List? pinGaram;
  final int? pinIterasi;
  final int gagalPin;

  /// Akun dinonaktifkan admin: pencatatan baru berhenti, data tertunda tetap dikirim.
  final bool nonaktif;
  final DateTime? terakhirSinkron;
  final DateTime diaktifkanPada;
  const SesiData({
    required this.id,
    required this.penggunaId,
    required this.nama,
    required this.peran,
    required this.izin,
    this.wilayah,
    required this.email,
    required this.perangkatId,
    this.pinHash,
    this.pinGaram,
    this.pinIterasi,
    required this.gagalPin,
    required this.nonaktif,
    this.terakhirSinkron,
    required this.diaktifkanPada,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['pengguna_id'] = Variable<String>(penggunaId);
    map['nama'] = Variable<String>(nama);
    map['peran'] = Variable<String>(peran);
    map['izin'] = Variable<String>(izin);
    if (!nullToAbsent || wilayah != null) {
      map['wilayah'] = Variable<String>(wilayah);
    }
    map['email'] = Variable<String>(email);
    map['perangkat_id'] = Variable<String>(perangkatId);
    if (!nullToAbsent || pinHash != null) {
      map['pin_hash'] = Variable<Uint8List>(pinHash);
    }
    if (!nullToAbsent || pinGaram != null) {
      map['pin_garam'] = Variable<Uint8List>(pinGaram);
    }
    if (!nullToAbsent || pinIterasi != null) {
      map['pin_iterasi'] = Variable<int>(pinIterasi);
    }
    map['gagal_pin'] = Variable<int>(gagalPin);
    map['nonaktif'] = Variable<bool>(nonaktif);
    if (!nullToAbsent || terakhirSinkron != null) {
      map['terakhir_sinkron'] = Variable<DateTime>(terakhirSinkron);
    }
    map['diaktifkan_pada'] = Variable<DateTime>(diaktifkanPada);
    return map;
  }

  SesiCompanion toCompanion(bool nullToAbsent) {
    return SesiCompanion(
      id: Value(id),
      penggunaId: Value(penggunaId),
      nama: Value(nama),
      peran: Value(peran),
      izin: Value(izin),
      wilayah: wilayah == null && nullToAbsent ? const Value.absent() : Value(wilayah),
      email: Value(email),
      perangkatId: Value(perangkatId),
      pinHash: pinHash == null && nullToAbsent ? const Value.absent() : Value(pinHash),
      pinGaram: pinGaram == null && nullToAbsent ? const Value.absent() : Value(pinGaram),
      pinIterasi: pinIterasi == null && nullToAbsent ? const Value.absent() : Value(pinIterasi),
      gagalPin: Value(gagalPin),
      nonaktif: Value(nonaktif),
      terakhirSinkron: terakhirSinkron == null && nullToAbsent ? const Value.absent() : Value(terakhirSinkron),
      diaktifkanPada: Value(diaktifkanPada),
    );
  }

  factory SesiData.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SesiData(
      id: serializer.fromJson<int>(json['id']),
      penggunaId: serializer.fromJson<String>(json['penggunaId']),
      nama: serializer.fromJson<String>(json['nama']),
      peran: serializer.fromJson<String>(json['peran']),
      izin: serializer.fromJson<String>(json['izin']),
      wilayah: serializer.fromJson<String?>(json['wilayah']),
      email: serializer.fromJson<String>(json['email']),
      perangkatId: serializer.fromJson<String>(json['perangkatId']),
      pinHash: serializer.fromJson<Uint8List?>(json['pinHash']),
      pinGaram: serializer.fromJson<Uint8List?>(json['pinGaram']),
      pinIterasi: serializer.fromJson<int?>(json['pinIterasi']),
      gagalPin: serializer.fromJson<int>(json['gagalPin']),
      nonaktif: serializer.fromJson<bool>(json['nonaktif']),
      terakhirSinkron: serializer.fromJson<DateTime?>(json['terakhirSinkron']),
      diaktifkanPada: serializer.fromJson<DateTime>(json['diaktifkanPada']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'penggunaId': serializer.toJson<String>(penggunaId),
      'nama': serializer.toJson<String>(nama),
      'peran': serializer.toJson<String>(peran),
      'izin': serializer.toJson<String>(izin),
      'wilayah': serializer.toJson<String?>(wilayah),
      'email': serializer.toJson<String>(email),
      'perangkatId': serializer.toJson<String>(perangkatId),
      'pinHash': serializer.toJson<Uint8List?>(pinHash),
      'pinGaram': serializer.toJson<Uint8List?>(pinGaram),
      'pinIterasi': serializer.toJson<int?>(pinIterasi),
      'gagalPin': serializer.toJson<int>(gagalPin),
      'nonaktif': serializer.toJson<bool>(nonaktif),
      'terakhirSinkron': serializer.toJson<DateTime?>(terakhirSinkron),
      'diaktifkanPada': serializer.toJson<DateTime>(diaktifkanPada),
    };
  }

  SesiData copyWith({
    int? id,
    String? penggunaId,
    String? nama,
    String? peran,
    String? izin,
    Value<String?> wilayah = const Value.absent(),
    String? email,
    String? perangkatId,
    Value<Uint8List?> pinHash = const Value.absent(),
    Value<Uint8List?> pinGaram = const Value.absent(),
    Value<int?> pinIterasi = const Value.absent(),
    int? gagalPin,
    bool? nonaktif,
    Value<DateTime?> terakhirSinkron = const Value.absent(),
    DateTime? diaktifkanPada,
  }) => SesiData(
    id: id ?? this.id,
    penggunaId: penggunaId ?? this.penggunaId,
    nama: nama ?? this.nama,
    peran: peran ?? this.peran,
    izin: izin ?? this.izin,
    wilayah: wilayah.present ? wilayah.value : this.wilayah,
    email: email ?? this.email,
    perangkatId: perangkatId ?? this.perangkatId,
    pinHash: pinHash.present ? pinHash.value : this.pinHash,
    pinGaram: pinGaram.present ? pinGaram.value : this.pinGaram,
    pinIterasi: pinIterasi.present ? pinIterasi.value : this.pinIterasi,
    gagalPin: gagalPin ?? this.gagalPin,
    nonaktif: nonaktif ?? this.nonaktif,
    terakhirSinkron: terakhirSinkron.present ? terakhirSinkron.value : this.terakhirSinkron,
    diaktifkanPada: diaktifkanPada ?? this.diaktifkanPada,
  );
  SesiData copyWithCompanion(SesiCompanion data) {
    return SesiData(
      id: data.id.present ? data.id.value : this.id,
      penggunaId: data.penggunaId.present ? data.penggunaId.value : this.penggunaId,
      nama: data.nama.present ? data.nama.value : this.nama,
      peran: data.peran.present ? data.peran.value : this.peran,
      izin: data.izin.present ? data.izin.value : this.izin,
      wilayah: data.wilayah.present ? data.wilayah.value : this.wilayah,
      email: data.email.present ? data.email.value : this.email,
      perangkatId: data.perangkatId.present ? data.perangkatId.value : this.perangkatId,
      pinHash: data.pinHash.present ? data.pinHash.value : this.pinHash,
      pinGaram: data.pinGaram.present ? data.pinGaram.value : this.pinGaram,
      pinIterasi: data.pinIterasi.present ? data.pinIterasi.value : this.pinIterasi,
      gagalPin: data.gagalPin.present ? data.gagalPin.value : this.gagalPin,
      nonaktif: data.nonaktif.present ? data.nonaktif.value : this.nonaktif,
      terakhirSinkron: data.terakhirSinkron.present ? data.terakhirSinkron.value : this.terakhirSinkron,
      diaktifkanPada: data.diaktifkanPada.present ? data.diaktifkanPada.value : this.diaktifkanPada,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SesiData(')
          ..write('id: $id, ')
          ..write('penggunaId: $penggunaId, ')
          ..write('nama: $nama, ')
          ..write('peran: $peran, ')
          ..write('izin: $izin, ')
          ..write('wilayah: $wilayah, ')
          ..write('email: $email, ')
          ..write('perangkatId: $perangkatId, ')
          ..write('pinHash: $pinHash, ')
          ..write('pinGaram: $pinGaram, ')
          ..write('pinIterasi: $pinIterasi, ')
          ..write('gagalPin: $gagalPin, ')
          ..write('nonaktif: $nonaktif, ')
          ..write('terakhirSinkron: $terakhirSinkron, ')
          ..write('diaktifkanPada: $diaktifkanPada')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    penggunaId,
    nama,
    peran,
    izin,
    wilayah,
    email,
    perangkatId,
    $driftBlobEquality.hash(pinHash),
    $driftBlobEquality.hash(pinGaram),
    pinIterasi,
    gagalPin,
    nonaktif,
    terakhirSinkron,
    diaktifkanPada,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SesiData &&
          other.id == this.id &&
          other.penggunaId == this.penggunaId &&
          other.nama == this.nama &&
          other.peran == this.peran &&
          other.izin == this.izin &&
          other.wilayah == this.wilayah &&
          other.email == this.email &&
          other.perangkatId == this.perangkatId &&
          $driftBlobEquality.equals(other.pinHash, this.pinHash) &&
          $driftBlobEquality.equals(other.pinGaram, this.pinGaram) &&
          other.pinIterasi == this.pinIterasi &&
          other.gagalPin == this.gagalPin &&
          other.nonaktif == this.nonaktif &&
          other.terakhirSinkron == this.terakhirSinkron &&
          other.diaktifkanPada == this.diaktifkanPada);
}

class SesiCompanion extends UpdateCompanion<SesiData> {
  final Value<int> id;
  final Value<String> penggunaId;
  final Value<String> nama;
  final Value<String> peran;
  final Value<String> izin;
  final Value<String?> wilayah;
  final Value<String> email;
  final Value<String> perangkatId;
  final Value<Uint8List?> pinHash;
  final Value<Uint8List?> pinGaram;
  final Value<int?> pinIterasi;
  final Value<int> gagalPin;
  final Value<bool> nonaktif;
  final Value<DateTime?> terakhirSinkron;
  final Value<DateTime> diaktifkanPada;
  const SesiCompanion({
    this.id = const Value.absent(),
    this.penggunaId = const Value.absent(),
    this.nama = const Value.absent(),
    this.peran = const Value.absent(),
    this.izin = const Value.absent(),
    this.wilayah = const Value.absent(),
    this.email = const Value.absent(),
    this.perangkatId = const Value.absent(),
    this.pinHash = const Value.absent(),
    this.pinGaram = const Value.absent(),
    this.pinIterasi = const Value.absent(),
    this.gagalPin = const Value.absent(),
    this.nonaktif = const Value.absent(),
    this.terakhirSinkron = const Value.absent(),
    this.diaktifkanPada = const Value.absent(),
  });
  SesiCompanion.insert({
    this.id = const Value.absent(),
    required String penggunaId,
    required String nama,
    required String peran,
    this.izin = const Value.absent(),
    this.wilayah = const Value.absent(),
    required String email,
    required String perangkatId,
    this.pinHash = const Value.absent(),
    this.pinGaram = const Value.absent(),
    this.pinIterasi = const Value.absent(),
    this.gagalPin = const Value.absent(),
    this.nonaktif = const Value.absent(),
    this.terakhirSinkron = const Value.absent(),
    required DateTime diaktifkanPada,
  }) : penggunaId = Value(penggunaId),
       nama = Value(nama),
       peran = Value(peran),
       email = Value(email),
       perangkatId = Value(perangkatId),
       diaktifkanPada = Value(diaktifkanPada);
  static Insertable<SesiData> custom({
    Expression<int>? id,
    Expression<String>? penggunaId,
    Expression<String>? nama,
    Expression<String>? peran,
    Expression<String>? izin,
    Expression<String>? wilayah,
    Expression<String>? email,
    Expression<String>? perangkatId,
    Expression<Uint8List>? pinHash,
    Expression<Uint8List>? pinGaram,
    Expression<int>? pinIterasi,
    Expression<int>? gagalPin,
    Expression<bool>? nonaktif,
    Expression<DateTime>? terakhirSinkron,
    Expression<DateTime>? diaktifkanPada,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (penggunaId != null) 'pengguna_id': penggunaId,
      if (nama != null) 'nama': nama,
      if (peran != null) 'peran': peran,
      if (izin != null) 'izin': izin,
      if (wilayah != null) 'wilayah': wilayah,
      if (email != null) 'email': email,
      if (perangkatId != null) 'perangkat_id': perangkatId,
      if (pinHash != null) 'pin_hash': pinHash,
      if (pinGaram != null) 'pin_garam': pinGaram,
      if (pinIterasi != null) 'pin_iterasi': pinIterasi,
      if (gagalPin != null) 'gagal_pin': gagalPin,
      if (nonaktif != null) 'nonaktif': nonaktif,
      if (terakhirSinkron != null) 'terakhir_sinkron': terakhirSinkron,
      if (diaktifkanPada != null) 'diaktifkan_pada': diaktifkanPada,
    });
  }

  SesiCompanion copyWith({
    Value<int>? id,
    Value<String>? penggunaId,
    Value<String>? nama,
    Value<String>? peran,
    Value<String>? izin,
    Value<String?>? wilayah,
    Value<String>? email,
    Value<String>? perangkatId,
    Value<Uint8List?>? pinHash,
    Value<Uint8List?>? pinGaram,
    Value<int?>? pinIterasi,
    Value<int>? gagalPin,
    Value<bool>? nonaktif,
    Value<DateTime?>? terakhirSinkron,
    Value<DateTime>? diaktifkanPada,
  }) {
    return SesiCompanion(
      id: id ?? this.id,
      penggunaId: penggunaId ?? this.penggunaId,
      nama: nama ?? this.nama,
      peran: peran ?? this.peran,
      izin: izin ?? this.izin,
      wilayah: wilayah ?? this.wilayah,
      email: email ?? this.email,
      perangkatId: perangkatId ?? this.perangkatId,
      pinHash: pinHash ?? this.pinHash,
      pinGaram: pinGaram ?? this.pinGaram,
      pinIterasi: pinIterasi ?? this.pinIterasi,
      gagalPin: gagalPin ?? this.gagalPin,
      nonaktif: nonaktif ?? this.nonaktif,
      terakhirSinkron: terakhirSinkron ?? this.terakhirSinkron,
      diaktifkanPada: diaktifkanPada ?? this.diaktifkanPada,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (penggunaId.present) {
      map['pengguna_id'] = Variable<String>(penggunaId.value);
    }
    if (nama.present) {
      map['nama'] = Variable<String>(nama.value);
    }
    if (peran.present) {
      map['peran'] = Variable<String>(peran.value);
    }
    if (izin.present) {
      map['izin'] = Variable<String>(izin.value);
    }
    if (wilayah.present) {
      map['wilayah'] = Variable<String>(wilayah.value);
    }
    if (email.present) {
      map['email'] = Variable<String>(email.value);
    }
    if (perangkatId.present) {
      map['perangkat_id'] = Variable<String>(perangkatId.value);
    }
    if (pinHash.present) {
      map['pin_hash'] = Variable<Uint8List>(pinHash.value);
    }
    if (pinGaram.present) {
      map['pin_garam'] = Variable<Uint8List>(pinGaram.value);
    }
    if (pinIterasi.present) {
      map['pin_iterasi'] = Variable<int>(pinIterasi.value);
    }
    if (gagalPin.present) {
      map['gagal_pin'] = Variable<int>(gagalPin.value);
    }
    if (nonaktif.present) {
      map['nonaktif'] = Variable<bool>(nonaktif.value);
    }
    if (terakhirSinkron.present) {
      map['terakhir_sinkron'] = Variable<DateTime>(terakhirSinkron.value);
    }
    if (diaktifkanPada.present) {
      map['diaktifkan_pada'] = Variable<DateTime>(diaktifkanPada.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SesiCompanion(')
          ..write('id: $id, ')
          ..write('penggunaId: $penggunaId, ')
          ..write('nama: $nama, ')
          ..write('peran: $peran, ')
          ..write('izin: $izin, ')
          ..write('wilayah: $wilayah, ')
          ..write('email: $email, ')
          ..write('perangkatId: $perangkatId, ')
          ..write('pinHash: $pinHash, ')
          ..write('pinGaram: $pinGaram, ')
          ..write('pinIterasi: $pinIterasi, ')
          ..write('gagalPin: $gagalPin, ')
          ..write('nonaktif: $nonaktif, ')
          ..write('terakhirSinkron: $terakhirSinkron, ')
          ..write('diaktifkanPada: $diaktifkanPada')
          ..write(')'))
        .toString();
  }
}

class $ParameterLokalTable extends ParameterLokal with TableInfo<$ParameterLokalTable, ParameterLokalData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ParameterLokalTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _kunciMeta = const VerificationMeta('kunci');
  @override
  late final GeneratedColumn<String> kunci = GeneratedColumn<String>('kunci', aliasedName, false, type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _nilaiMeta = const VerificationMeta('nilai');
  @override
  late final GeneratedColumn<String> nilai = GeneratedColumn<String>('nilai', aliasedName, false, type: DriftSqlType.string, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [kunci, nilai];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'parameter_lokal';
  @override
  VerificationContext validateIntegrity(Insertable<ParameterLokalData> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('kunci')) {
      context.handle(_kunciMeta, kunci.isAcceptableOrUnknown(data['kunci']!, _kunciMeta));
    } else if (isInserting) {
      context.missing(_kunciMeta);
    }
    if (data.containsKey('nilai')) {
      context.handle(_nilaiMeta, nilai.isAcceptableOrUnknown(data['nilai']!, _nilaiMeta));
    } else if (isInserting) {
      context.missing(_nilaiMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {kunci};
  @override
  ParameterLokalData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ParameterLokalData(
      kunci: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}kunci'])!,
      nilai: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}nilai'])!,
    );
  }

  @override
  $ParameterLokalTable createAlias(String alias) {
    return $ParameterLokalTable(attachedDatabase, alias);
  }
}

class ParameterLokalData extends DataClass implements Insertable<ParameterLokalData> {
  final String kunci;
  final String nilai;
  const ParameterLokalData({required this.kunci, required this.nilai});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['kunci'] = Variable<String>(kunci);
    map['nilai'] = Variable<String>(nilai);
    return map;
  }

  ParameterLokalCompanion toCompanion(bool nullToAbsent) {
    return ParameterLokalCompanion(kunci: Value(kunci), nilai: Value(nilai));
  }

  factory ParameterLokalData.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ParameterLokalData(kunci: serializer.fromJson<String>(json['kunci']), nilai: serializer.fromJson<String>(json['nilai']));
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{'kunci': serializer.toJson<String>(kunci), 'nilai': serializer.toJson<String>(nilai)};
  }

  ParameterLokalData copyWith({String? kunci, String? nilai}) => ParameterLokalData(kunci: kunci ?? this.kunci, nilai: nilai ?? this.nilai);
  ParameterLokalData copyWithCompanion(ParameterLokalCompanion data) {
    return ParameterLokalData(kunci: data.kunci.present ? data.kunci.value : this.kunci, nilai: data.nilai.present ? data.nilai.value : this.nilai);
  }

  @override
  String toString() {
    return (StringBuffer('ParameterLokalData(')
          ..write('kunci: $kunci, ')
          ..write('nilai: $nilai')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(kunci, nilai);
  @override
  bool operator ==(Object other) => identical(this, other) || (other is ParameterLokalData && other.kunci == this.kunci && other.nilai == this.nilai);
}

class ParameterLokalCompanion extends UpdateCompanion<ParameterLokalData> {
  final Value<String> kunci;
  final Value<String> nilai;
  final Value<int> rowid;
  const ParameterLokalCompanion({this.kunci = const Value.absent(), this.nilai = const Value.absent(), this.rowid = const Value.absent()});
  ParameterLokalCompanion.insert({required String kunci, required String nilai, this.rowid = const Value.absent()})
    : kunci = Value(kunci),
      nilai = Value(nilai);
  static Insertable<ParameterLokalData> custom({Expression<String>? kunci, Expression<String>? nilai, Expression<int>? rowid}) {
    return RawValuesInsertable({if (kunci != null) 'kunci': kunci, if (nilai != null) 'nilai': nilai, if (rowid != null) 'rowid': rowid});
  }

  ParameterLokalCompanion copyWith({Value<String>? kunci, Value<String>? nilai, Value<int>? rowid}) {
    return ParameterLokalCompanion(kunci: kunci ?? this.kunci, nilai: nilai ?? this.nilai, rowid: rowid ?? this.rowid);
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (kunci.present) {
      map['kunci'] = Variable<String>(kunci.value);
    }
    if (nilai.present) {
      map['nilai'] = Variable<String>(nilai.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ParameterLokalCompanion(')
          ..write('kunci: $kunci, ')
          ..write('nilai: $nilai, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AntreanTable extends Antrean with TableInfo<$AntreanTable, AntreanData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AntreanTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('PRIMARY KEY AUTOINCREMENT'),
  );
  static const VerificationMeta _idKlienMeta = const VerificationMeta('idKlien');
  @override
  late final GeneratedColumn<String> idKlien = GeneratedColumn<String>(
    'id_klien',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _jenisMeta = const VerificationMeta('jenis');
  @override
  late final GeneratedColumn<String> jenis = GeneratedColumn<String>('jenis', aliasedName, false, type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _isiMeta = const VerificationMeta('isi');
  @override
  late final GeneratedColumn<String> isi = GeneratedColumn<String>('isi', aliasedName, false, type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _dibuatMeta = const VerificationMeta('dibuat');
  @override
  late final GeneratedColumn<DateTime> dibuat = GeneratedColumn<DateTime>(
    'dibuat',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _terkirimMeta = const VerificationMeta('terkirim');
  @override
  late final GeneratedColumn<DateTime> terkirim = GeneratedColumn<DateTime>(
    'terkirim',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('tertunda'),
  );
  static const VerificationMeta _galatMeta = const VerificationMeta('galat');
  @override
  late final GeneratedColumn<String> galat = GeneratedColumn<String>('galat', aliasedName, true, type: DriftSqlType.string, requiredDuringInsert: false);
  @override
  List<GeneratedColumn> get $columns => [id, idKlien, jenis, isi, dibuat, terkirim, status, galat];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'antrean';
  @override
  VerificationContext validateIntegrity(Insertable<AntreanData> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('id_klien')) {
      context.handle(_idKlienMeta, idKlien.isAcceptableOrUnknown(data['id_klien']!, _idKlienMeta));
    } else if (isInserting) {
      context.missing(_idKlienMeta);
    }
    if (data.containsKey('jenis')) {
      context.handle(_jenisMeta, jenis.isAcceptableOrUnknown(data['jenis']!, _jenisMeta));
    } else if (isInserting) {
      context.missing(_jenisMeta);
    }
    if (data.containsKey('isi')) {
      context.handle(_isiMeta, isi.isAcceptableOrUnknown(data['isi']!, _isiMeta));
    } else if (isInserting) {
      context.missing(_isiMeta);
    }
    if (data.containsKey('dibuat')) {
      context.handle(_dibuatMeta, dibuat.isAcceptableOrUnknown(data['dibuat']!, _dibuatMeta));
    } else if (isInserting) {
      context.missing(_dibuatMeta);
    }
    if (data.containsKey('terkirim')) {
      context.handle(_terkirimMeta, terkirim.isAcceptableOrUnknown(data['terkirim']!, _terkirimMeta));
    }
    if (data.containsKey('status')) {
      context.handle(_statusMeta, status.isAcceptableOrUnknown(data['status']!, _statusMeta));
    }
    if (data.containsKey('galat')) {
      context.handle(_galatMeta, galat.isAcceptableOrUnknown(data['galat']!, _galatMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AntreanData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AntreanData(
      id: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}id'])!,
      idKlien: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id_klien'])!,
      jenis: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}jenis'])!,
      isi: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}isi'])!,
      dibuat: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}dibuat'])!,
      terkirim: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}terkirim']),
      status: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}status'])!,
      galat: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}galat']),
    );
  }

  @override
  $AntreanTable createAlias(String alias) {
    return $AntreanTable(attachedDatabase, alias);
  }
}

class AntreanData extends DataClass implements Insertable<AntreanData> {
  final int id;
  final String idKlien;
  final String jenis;
  final String isi;
  final DateTime dibuat;
  final DateTime? terkirim;
  final String status;
  final String? galat;
  const AntreanData({
    required this.id,
    required this.idKlien,
    required this.jenis,
    required this.isi,
    required this.dibuat,
    this.terkirim,
    required this.status,
    this.galat,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['id_klien'] = Variable<String>(idKlien);
    map['jenis'] = Variable<String>(jenis);
    map['isi'] = Variable<String>(isi);
    map['dibuat'] = Variable<DateTime>(dibuat);
    if (!nullToAbsent || terkirim != null) {
      map['terkirim'] = Variable<DateTime>(terkirim);
    }
    map['status'] = Variable<String>(status);
    if (!nullToAbsent || galat != null) {
      map['galat'] = Variable<String>(galat);
    }
    return map;
  }

  AntreanCompanion toCompanion(bool nullToAbsent) {
    return AntreanCompanion(
      id: Value(id),
      idKlien: Value(idKlien),
      jenis: Value(jenis),
      isi: Value(isi),
      dibuat: Value(dibuat),
      terkirim: terkirim == null && nullToAbsent ? const Value.absent() : Value(terkirim),
      status: Value(status),
      galat: galat == null && nullToAbsent ? const Value.absent() : Value(galat),
    );
  }

  factory AntreanData.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AntreanData(
      id: serializer.fromJson<int>(json['id']),
      idKlien: serializer.fromJson<String>(json['idKlien']),
      jenis: serializer.fromJson<String>(json['jenis']),
      isi: serializer.fromJson<String>(json['isi']),
      dibuat: serializer.fromJson<DateTime>(json['dibuat']),
      terkirim: serializer.fromJson<DateTime?>(json['terkirim']),
      status: serializer.fromJson<String>(json['status']),
      galat: serializer.fromJson<String?>(json['galat']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'idKlien': serializer.toJson<String>(idKlien),
      'jenis': serializer.toJson<String>(jenis),
      'isi': serializer.toJson<String>(isi),
      'dibuat': serializer.toJson<DateTime>(dibuat),
      'terkirim': serializer.toJson<DateTime?>(terkirim),
      'status': serializer.toJson<String>(status),
      'galat': serializer.toJson<String?>(galat),
    };
  }

  AntreanData copyWith({
    int? id,
    String? idKlien,
    String? jenis,
    String? isi,
    DateTime? dibuat,
    Value<DateTime?> terkirim = const Value.absent(),
    String? status,
    Value<String?> galat = const Value.absent(),
  }) => AntreanData(
    id: id ?? this.id,
    idKlien: idKlien ?? this.idKlien,
    jenis: jenis ?? this.jenis,
    isi: isi ?? this.isi,
    dibuat: dibuat ?? this.dibuat,
    terkirim: terkirim.present ? terkirim.value : this.terkirim,
    status: status ?? this.status,
    galat: galat.present ? galat.value : this.galat,
  );
  AntreanData copyWithCompanion(AntreanCompanion data) {
    return AntreanData(
      id: data.id.present ? data.id.value : this.id,
      idKlien: data.idKlien.present ? data.idKlien.value : this.idKlien,
      jenis: data.jenis.present ? data.jenis.value : this.jenis,
      isi: data.isi.present ? data.isi.value : this.isi,
      dibuat: data.dibuat.present ? data.dibuat.value : this.dibuat,
      terkirim: data.terkirim.present ? data.terkirim.value : this.terkirim,
      status: data.status.present ? data.status.value : this.status,
      galat: data.galat.present ? data.galat.value : this.galat,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AntreanData(')
          ..write('id: $id, ')
          ..write('idKlien: $idKlien, ')
          ..write('jenis: $jenis, ')
          ..write('isi: $isi, ')
          ..write('dibuat: $dibuat, ')
          ..write('terkirim: $terkirim, ')
          ..write('status: $status, ')
          ..write('galat: $galat')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, idKlien, jenis, isi, dibuat, terkirim, status, galat);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AntreanData &&
          other.id == this.id &&
          other.idKlien == this.idKlien &&
          other.jenis == this.jenis &&
          other.isi == this.isi &&
          other.dibuat == this.dibuat &&
          other.terkirim == this.terkirim &&
          other.status == this.status &&
          other.galat == this.galat);
}

class AntreanCompanion extends UpdateCompanion<AntreanData> {
  final Value<int> id;
  final Value<String> idKlien;
  final Value<String> jenis;
  final Value<String> isi;
  final Value<DateTime> dibuat;
  final Value<DateTime?> terkirim;
  final Value<String> status;
  final Value<String?> galat;
  const AntreanCompanion({
    this.id = const Value.absent(),
    this.idKlien = const Value.absent(),
    this.jenis = const Value.absent(),
    this.isi = const Value.absent(),
    this.dibuat = const Value.absent(),
    this.terkirim = const Value.absent(),
    this.status = const Value.absent(),
    this.galat = const Value.absent(),
  });
  AntreanCompanion.insert({
    this.id = const Value.absent(),
    required String idKlien,
    required String jenis,
    required String isi,
    required DateTime dibuat,
    this.terkirim = const Value.absent(),
    this.status = const Value.absent(),
    this.galat = const Value.absent(),
  }) : idKlien = Value(idKlien),
       jenis = Value(jenis),
       isi = Value(isi),
       dibuat = Value(dibuat);
  static Insertable<AntreanData> custom({
    Expression<int>? id,
    Expression<String>? idKlien,
    Expression<String>? jenis,
    Expression<String>? isi,
    Expression<DateTime>? dibuat,
    Expression<DateTime>? terkirim,
    Expression<String>? status,
    Expression<String>? galat,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (idKlien != null) 'id_klien': idKlien,
      if (jenis != null) 'jenis': jenis,
      if (isi != null) 'isi': isi,
      if (dibuat != null) 'dibuat': dibuat,
      if (terkirim != null) 'terkirim': terkirim,
      if (status != null) 'status': status,
      if (galat != null) 'galat': galat,
    });
  }

  AntreanCompanion copyWith({
    Value<int>? id,
    Value<String>? idKlien,
    Value<String>? jenis,
    Value<String>? isi,
    Value<DateTime>? dibuat,
    Value<DateTime?>? terkirim,
    Value<String>? status,
    Value<String?>? galat,
  }) {
    return AntreanCompanion(
      id: id ?? this.id,
      idKlien: idKlien ?? this.idKlien,
      jenis: jenis ?? this.jenis,
      isi: isi ?? this.isi,
      dibuat: dibuat ?? this.dibuat,
      terkirim: terkirim ?? this.terkirim,
      status: status ?? this.status,
      galat: galat ?? this.galat,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (idKlien.present) {
      map['id_klien'] = Variable<String>(idKlien.value);
    }
    if (jenis.present) {
      map['jenis'] = Variable<String>(jenis.value);
    }
    if (isi.present) {
      map['isi'] = Variable<String>(isi.value);
    }
    if (dibuat.present) {
      map['dibuat'] = Variable<DateTime>(dibuat.value);
    }
    if (terkirim.present) {
      map['terkirim'] = Variable<DateTime>(terkirim.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (galat.present) {
      map['galat'] = Variable<String>(galat.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AntreanCompanion(')
          ..write('id: $id, ')
          ..write('idKlien: $idKlien, ')
          ..write('jenis: $jenis, ')
          ..write('isi: $isi, ')
          ..write('dibuat: $dibuat, ')
          ..write('terkirim: $terkirim, ')
          ..write('status: $status, ')
          ..write('galat: $galat')
          ..write(')'))
        .toString();
  }
}

class $CerminTable extends Cermin with TableInfo<$CerminTable, CerminData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CerminTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _kunciMeta = const VerificationMeta('kunci');
  @override
  late final GeneratedColumn<String> kunci = GeneratedColumn<String>('kunci', aliasedName, false, type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _isiMeta = const VerificationMeta('isi');
  @override
  late final GeneratedColumn<String> isi = GeneratedColumn<String>('isi', aliasedName, false, type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _diperbaruiMeta = const VerificationMeta('diperbarui');
  @override
  late final GeneratedColumn<DateTime> diperbarui = GeneratedColumn<DateTime>(
    'diperbarui',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [kunci, isi, diperbarui];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'cermin';
  @override
  VerificationContext validateIntegrity(Insertable<CerminData> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('kunci')) {
      context.handle(_kunciMeta, kunci.isAcceptableOrUnknown(data['kunci']!, _kunciMeta));
    } else if (isInserting) {
      context.missing(_kunciMeta);
    }
    if (data.containsKey('isi')) {
      context.handle(_isiMeta, isi.isAcceptableOrUnknown(data['isi']!, _isiMeta));
    } else if (isInserting) {
      context.missing(_isiMeta);
    }
    if (data.containsKey('diperbarui')) {
      context.handle(_diperbaruiMeta, diperbarui.isAcceptableOrUnknown(data['diperbarui']!, _diperbaruiMeta));
    } else if (isInserting) {
      context.missing(_diperbaruiMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {kunci};
  @override
  CerminData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CerminData(
      kunci: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}kunci'])!,
      isi: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}isi'])!,
      diperbarui: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}diperbarui'])!,
    );
  }

  @override
  $CerminTable createAlias(String alias) {
    return $CerminTable(attachedDatabase, alias);
  }
}

class CerminData extends DataClass implements Insertable<CerminData> {
  final String kunci;
  final String isi;
  final DateTime diperbarui;
  const CerminData({required this.kunci, required this.isi, required this.diperbarui});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['kunci'] = Variable<String>(kunci);
    map['isi'] = Variable<String>(isi);
    map['diperbarui'] = Variable<DateTime>(diperbarui);
    return map;
  }

  CerminCompanion toCompanion(bool nullToAbsent) {
    return CerminCompanion(kunci: Value(kunci), isi: Value(isi), diperbarui: Value(diperbarui));
  }

  factory CerminData.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CerminData(
      kunci: serializer.fromJson<String>(json['kunci']),
      isi: serializer.fromJson<String>(json['isi']),
      diperbarui: serializer.fromJson<DateTime>(json['diperbarui']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'kunci': serializer.toJson<String>(kunci),
      'isi': serializer.toJson<String>(isi),
      'diperbarui': serializer.toJson<DateTime>(diperbarui),
    };
  }

  CerminData copyWith({String? kunci, String? isi, DateTime? diperbarui}) =>
      CerminData(kunci: kunci ?? this.kunci, isi: isi ?? this.isi, diperbarui: diperbarui ?? this.diperbarui);
  CerminData copyWithCompanion(CerminCompanion data) {
    return CerminData(
      kunci: data.kunci.present ? data.kunci.value : this.kunci,
      isi: data.isi.present ? data.isi.value : this.isi,
      diperbarui: data.diperbarui.present ? data.diperbarui.value : this.diperbarui,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CerminData(')
          ..write('kunci: $kunci, ')
          ..write('isi: $isi, ')
          ..write('diperbarui: $diperbarui')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(kunci, isi, diperbarui);
  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is CerminData && other.kunci == this.kunci && other.isi == this.isi && other.diperbarui == this.diperbarui);
}

class CerminCompanion extends UpdateCompanion<CerminData> {
  final Value<String> kunci;
  final Value<String> isi;
  final Value<DateTime> diperbarui;
  final Value<int> rowid;
  const CerminCompanion({
    this.kunci = const Value.absent(),
    this.isi = const Value.absent(),
    this.diperbarui = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CerminCompanion.insert({required String kunci, required String isi, required DateTime diperbarui, this.rowid = const Value.absent()})
    : kunci = Value(kunci),
      isi = Value(isi),
      diperbarui = Value(diperbarui);
  static Insertable<CerminData> custom({Expression<String>? kunci, Expression<String>? isi, Expression<DateTime>? diperbarui, Expression<int>? rowid}) {
    return RawValuesInsertable({
      if (kunci != null) 'kunci': kunci,
      if (isi != null) 'isi': isi,
      if (diperbarui != null) 'diperbarui': diperbarui,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CerminCompanion copyWith({Value<String>? kunci, Value<String>? isi, Value<DateTime>? diperbarui, Value<int>? rowid}) {
    return CerminCompanion(kunci: kunci ?? this.kunci, isi: isi ?? this.isi, diperbarui: diperbarui ?? this.diperbarui, rowid: rowid ?? this.rowid);
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (kunci.present) {
      map['kunci'] = Variable<String>(kunci.value);
    }
    if (isi.present) {
      map['isi'] = Variable<String>(isi.value);
    }
    if (diperbarui.present) {
      map['diperbarui'] = Variable<DateTime>(diperbarui.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CerminCompanion(')
          ..write('kunci: $kunci, ')
          ..write('isi: $isi, ')
          ..write('diperbarui: $diperbarui, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$DbLokal extends GeneratedDatabase {
  _$DbLokal(QueryExecutor e) : super(e);
  $DbLokalManager get managers => $DbLokalManager(this);
  late final $SesiTable sesi = $SesiTable(this);
  late final $ParameterLokalTable parameterLokal = $ParameterLokalTable(this);
  late final $AntreanTable antrean = $AntreanTable(this);
  late final $CerminTable cermin = $CerminTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [sesi, parameterLokal, antrean, cermin];
}

typedef $$SesiTableCreateCompanionBuilder =
    SesiCompanion Function({
      Value<int> id,
      required String penggunaId,
      required String nama,
      required String peran,
      Value<String> izin,
      Value<String?> wilayah,
      required String email,
      required String perangkatId,
      Value<Uint8List?> pinHash,
      Value<Uint8List?> pinGaram,
      Value<int?> pinIterasi,
      Value<int> gagalPin,
      Value<bool> nonaktif,
      Value<DateTime?> terakhirSinkron,
      required DateTime diaktifkanPada,
    });
typedef $$SesiTableUpdateCompanionBuilder =
    SesiCompanion Function({
      Value<int> id,
      Value<String> penggunaId,
      Value<String> nama,
      Value<String> peran,
      Value<String> izin,
      Value<String?> wilayah,
      Value<String> email,
      Value<String> perangkatId,
      Value<Uint8List?> pinHash,
      Value<Uint8List?> pinGaram,
      Value<int?> pinIterasi,
      Value<int> gagalPin,
      Value<bool> nonaktif,
      Value<DateTime?> terakhirSinkron,
      Value<DateTime> diaktifkanPada,
    });

class $$SesiTableFilterComposer extends Composer<_$DbLokal, $SesiTable> {
  $$SesiTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get penggunaId => $composableBuilder(column: $table.penggunaId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get nama => $composableBuilder(column: $table.nama, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get peran => $composableBuilder(column: $table.peran, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get izin => $composableBuilder(column: $table.izin, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get wilayah => $composableBuilder(column: $table.wilayah, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get email => $composableBuilder(column: $table.email, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get perangkatId => $composableBuilder(column: $table.perangkatId, builder: (column) => ColumnFilters(column));

  ColumnFilters<Uint8List> get pinHash => $composableBuilder(column: $table.pinHash, builder: (column) => ColumnFilters(column));

  ColumnFilters<Uint8List> get pinGaram => $composableBuilder(column: $table.pinGaram, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get pinIterasi => $composableBuilder(column: $table.pinIterasi, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get gagalPin => $composableBuilder(column: $table.gagalPin, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get nonaktif => $composableBuilder(column: $table.nonaktif, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get terakhirSinkron => $composableBuilder(column: $table.terakhirSinkron, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get diaktifkanPada => $composableBuilder(column: $table.diaktifkanPada, builder: (column) => ColumnFilters(column));
}

class $$SesiTableOrderingComposer extends Composer<_$DbLokal, $SesiTable> {
  $$SesiTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get penggunaId => $composableBuilder(column: $table.penggunaId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get nama => $composableBuilder(column: $table.nama, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get peran => $composableBuilder(column: $table.peran, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get izin => $composableBuilder(column: $table.izin, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get wilayah => $composableBuilder(column: $table.wilayah, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get email => $composableBuilder(column: $table.email, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get perangkatId => $composableBuilder(column: $table.perangkatId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<Uint8List> get pinHash => $composableBuilder(column: $table.pinHash, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<Uint8List> get pinGaram => $composableBuilder(column: $table.pinGaram, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get pinIterasi => $composableBuilder(column: $table.pinIterasi, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get gagalPin => $composableBuilder(column: $table.gagalPin, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get nonaktif => $composableBuilder(column: $table.nonaktif, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get terakhirSinkron => $composableBuilder(column: $table.terakhirSinkron, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get diaktifkanPada => $composableBuilder(column: $table.diaktifkanPada, builder: (column) => ColumnOrderings(column));
}

class $$SesiTableAnnotationComposer extends Composer<_$DbLokal, $SesiTable> {
  $$SesiTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get penggunaId => $composableBuilder(column: $table.penggunaId, builder: (column) => column);

  GeneratedColumn<String> get nama => $composableBuilder(column: $table.nama, builder: (column) => column);

  GeneratedColumn<String> get peran => $composableBuilder(column: $table.peran, builder: (column) => column);

  GeneratedColumn<String> get izin => $composableBuilder(column: $table.izin, builder: (column) => column);

  GeneratedColumn<String> get wilayah => $composableBuilder(column: $table.wilayah, builder: (column) => column);

  GeneratedColumn<String> get email => $composableBuilder(column: $table.email, builder: (column) => column);

  GeneratedColumn<String> get perangkatId => $composableBuilder(column: $table.perangkatId, builder: (column) => column);

  GeneratedColumn<Uint8List> get pinHash => $composableBuilder(column: $table.pinHash, builder: (column) => column);

  GeneratedColumn<Uint8List> get pinGaram => $composableBuilder(column: $table.pinGaram, builder: (column) => column);

  GeneratedColumn<int> get pinIterasi => $composableBuilder(column: $table.pinIterasi, builder: (column) => column);

  GeneratedColumn<int> get gagalPin => $composableBuilder(column: $table.gagalPin, builder: (column) => column);

  GeneratedColumn<bool> get nonaktif => $composableBuilder(column: $table.nonaktif, builder: (column) => column);

  GeneratedColumn<DateTime> get terakhirSinkron => $composableBuilder(column: $table.terakhirSinkron, builder: (column) => column);

  GeneratedColumn<DateTime> get diaktifkanPada => $composableBuilder(column: $table.diaktifkanPada, builder: (column) => column);
}

class $$SesiTableTableManager
    extends
        RootTableManager<
          _$DbLokal,
          $SesiTable,
          SesiData,
          $$SesiTableFilterComposer,
          $$SesiTableOrderingComposer,
          $$SesiTableAnnotationComposer,
          $$SesiTableCreateCompanionBuilder,
          $$SesiTableUpdateCompanionBuilder,
          (SesiData, BaseReferences<_$DbLokal, $SesiTable, SesiData>),
          SesiData,
          PrefetchHooks Function()
        > {
  $$SesiTableTableManager(_$DbLokal db, $SesiTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$SesiTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$SesiTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$SesiTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> penggunaId = const Value.absent(),
                Value<String> nama = const Value.absent(),
                Value<String> peran = const Value.absent(),
                Value<String> izin = const Value.absent(),
                Value<String?> wilayah = const Value.absent(),
                Value<String> email = const Value.absent(),
                Value<String> perangkatId = const Value.absent(),
                Value<Uint8List?> pinHash = const Value.absent(),
                Value<Uint8List?> pinGaram = const Value.absent(),
                Value<int?> pinIterasi = const Value.absent(),
                Value<int> gagalPin = const Value.absent(),
                Value<bool> nonaktif = const Value.absent(),
                Value<DateTime?> terakhirSinkron = const Value.absent(),
                Value<DateTime> diaktifkanPada = const Value.absent(),
              }) => SesiCompanion(
                id: id,
                penggunaId: penggunaId,
                nama: nama,
                peran: peran,
                izin: izin,
                wilayah: wilayah,
                email: email,
                perangkatId: perangkatId,
                pinHash: pinHash,
                pinGaram: pinGaram,
                pinIterasi: pinIterasi,
                gagalPin: gagalPin,
                nonaktif: nonaktif,
                terakhirSinkron: terakhirSinkron,
                diaktifkanPada: diaktifkanPada,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String penggunaId,
                required String nama,
                required String peran,
                Value<String> izin = const Value.absent(),
                Value<String?> wilayah = const Value.absent(),
                required String email,
                required String perangkatId,
                Value<Uint8List?> pinHash = const Value.absent(),
                Value<Uint8List?> pinGaram = const Value.absent(),
                Value<int?> pinIterasi = const Value.absent(),
                Value<int> gagalPin = const Value.absent(),
                Value<bool> nonaktif = const Value.absent(),
                Value<DateTime?> terakhirSinkron = const Value.absent(),
                required DateTime diaktifkanPada,
              }) => SesiCompanion.insert(
                id: id,
                penggunaId: penggunaId,
                nama: nama,
                peran: peran,
                izin: izin,
                wilayah: wilayah,
                email: email,
                perangkatId: perangkatId,
                pinHash: pinHash,
                pinGaram: pinGaram,
                pinIterasi: pinIterasi,
                gagalPin: gagalPin,
                nonaktif: nonaktif,
                terakhirSinkron: terakhirSinkron,
                diaktifkanPada: diaktifkanPada,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), BaseReferences(db, table, e))).toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SesiTableProcessedTableManager =
    ProcessedTableManager<
      _$DbLokal,
      $SesiTable,
      SesiData,
      $$SesiTableFilterComposer,
      $$SesiTableOrderingComposer,
      $$SesiTableAnnotationComposer,
      $$SesiTableCreateCompanionBuilder,
      $$SesiTableUpdateCompanionBuilder,
      (SesiData, BaseReferences<_$DbLokal, $SesiTable, SesiData>),
      SesiData,
      PrefetchHooks Function()
    >;
typedef $$ParameterLokalTableCreateCompanionBuilder = ParameterLokalCompanion Function({required String kunci, required String nilai, Value<int> rowid});
typedef $$ParameterLokalTableUpdateCompanionBuilder = ParameterLokalCompanion Function({Value<String> kunci, Value<String> nilai, Value<int> rowid});

class $$ParameterLokalTableFilterComposer extends Composer<_$DbLokal, $ParameterLokalTable> {
  $$ParameterLokalTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get kunci => $composableBuilder(column: $table.kunci, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get nilai => $composableBuilder(column: $table.nilai, builder: (column) => ColumnFilters(column));
}

class $$ParameterLokalTableOrderingComposer extends Composer<_$DbLokal, $ParameterLokalTable> {
  $$ParameterLokalTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get kunci => $composableBuilder(column: $table.kunci, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get nilai => $composableBuilder(column: $table.nilai, builder: (column) => ColumnOrderings(column));
}

class $$ParameterLokalTableAnnotationComposer extends Composer<_$DbLokal, $ParameterLokalTable> {
  $$ParameterLokalTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get kunci => $composableBuilder(column: $table.kunci, builder: (column) => column);

  GeneratedColumn<String> get nilai => $composableBuilder(column: $table.nilai, builder: (column) => column);
}

class $$ParameterLokalTableTableManager
    extends
        RootTableManager<
          _$DbLokal,
          $ParameterLokalTable,
          ParameterLokalData,
          $$ParameterLokalTableFilterComposer,
          $$ParameterLokalTableOrderingComposer,
          $$ParameterLokalTableAnnotationComposer,
          $$ParameterLokalTableCreateCompanionBuilder,
          $$ParameterLokalTableUpdateCompanionBuilder,
          (ParameterLokalData, BaseReferences<_$DbLokal, $ParameterLokalTable, ParameterLokalData>),
          ParameterLokalData,
          PrefetchHooks Function()
        > {
  $$ParameterLokalTableTableManager(_$DbLokal db, $ParameterLokalTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$ParameterLokalTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$ParameterLokalTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$ParameterLokalTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({Value<String> kunci = const Value.absent(), Value<String> nilai = const Value.absent(), Value<int> rowid = const Value.absent()}) =>
                  ParameterLokalCompanion(kunci: kunci, nilai: nilai, rowid: rowid),
          createCompanionCallback: ({required String kunci, required String nilai, Value<int> rowid = const Value.absent()}) =>
              ParameterLokalCompanion.insert(kunci: kunci, nilai: nilai, rowid: rowid),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), BaseReferences(db, table, e))).toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ParameterLokalTableProcessedTableManager =
    ProcessedTableManager<
      _$DbLokal,
      $ParameterLokalTable,
      ParameterLokalData,
      $$ParameterLokalTableFilterComposer,
      $$ParameterLokalTableOrderingComposer,
      $$ParameterLokalTableAnnotationComposer,
      $$ParameterLokalTableCreateCompanionBuilder,
      $$ParameterLokalTableUpdateCompanionBuilder,
      (ParameterLokalData, BaseReferences<_$DbLokal, $ParameterLokalTable, ParameterLokalData>),
      ParameterLokalData,
      PrefetchHooks Function()
    >;
typedef $$AntreanTableCreateCompanionBuilder =
    AntreanCompanion Function({
      Value<int> id,
      required String idKlien,
      required String jenis,
      required String isi,
      required DateTime dibuat,
      Value<DateTime?> terkirim,
      Value<String> status,
      Value<String?> galat,
    });
typedef $$AntreanTableUpdateCompanionBuilder =
    AntreanCompanion Function({
      Value<int> id,
      Value<String> idKlien,
      Value<String> jenis,
      Value<String> isi,
      Value<DateTime> dibuat,
      Value<DateTime?> terkirim,
      Value<String> status,
      Value<String?> galat,
    });

class $$AntreanTableFilterComposer extends Composer<_$DbLokal, $AntreanTable> {
  $$AntreanTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get idKlien => $composableBuilder(column: $table.idKlien, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get jenis => $composableBuilder(column: $table.jenis, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get isi => $composableBuilder(column: $table.isi, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get dibuat => $composableBuilder(column: $table.dibuat, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get terkirim => $composableBuilder(column: $table.terkirim, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get status => $composableBuilder(column: $table.status, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get galat => $composableBuilder(column: $table.galat, builder: (column) => ColumnFilters(column));
}

class $$AntreanTableOrderingComposer extends Composer<_$DbLokal, $AntreanTable> {
  $$AntreanTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get idKlien => $composableBuilder(column: $table.idKlien, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get jenis => $composableBuilder(column: $table.jenis, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get isi => $composableBuilder(column: $table.isi, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get dibuat => $composableBuilder(column: $table.dibuat, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get terkirim => $composableBuilder(column: $table.terkirim, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get status => $composableBuilder(column: $table.status, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get galat => $composableBuilder(column: $table.galat, builder: (column) => ColumnOrderings(column));
}

class $$AntreanTableAnnotationComposer extends Composer<_$DbLokal, $AntreanTable> {
  $$AntreanTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get idKlien => $composableBuilder(column: $table.idKlien, builder: (column) => column);

  GeneratedColumn<String> get jenis => $composableBuilder(column: $table.jenis, builder: (column) => column);

  GeneratedColumn<String> get isi => $composableBuilder(column: $table.isi, builder: (column) => column);

  GeneratedColumn<DateTime> get dibuat => $composableBuilder(column: $table.dibuat, builder: (column) => column);

  GeneratedColumn<DateTime> get terkirim => $composableBuilder(column: $table.terkirim, builder: (column) => column);

  GeneratedColumn<String> get status => $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<String> get galat => $composableBuilder(column: $table.galat, builder: (column) => column);
}

class $$AntreanTableTableManager
    extends
        RootTableManager<
          _$DbLokal,
          $AntreanTable,
          AntreanData,
          $$AntreanTableFilterComposer,
          $$AntreanTableOrderingComposer,
          $$AntreanTableAnnotationComposer,
          $$AntreanTableCreateCompanionBuilder,
          $$AntreanTableUpdateCompanionBuilder,
          (AntreanData, BaseReferences<_$DbLokal, $AntreanTable, AntreanData>),
          AntreanData,
          PrefetchHooks Function()
        > {
  $$AntreanTableTableManager(_$DbLokal db, $AntreanTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$AntreanTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$AntreanTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$AntreanTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> idKlien = const Value.absent(),
                Value<String> jenis = const Value.absent(),
                Value<String> isi = const Value.absent(),
                Value<DateTime> dibuat = const Value.absent(),
                Value<DateTime?> terkirim = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<String?> galat = const Value.absent(),
              }) => AntreanCompanion(id: id, idKlien: idKlien, jenis: jenis, isi: isi, dibuat: dibuat, terkirim: terkirim, status: status, galat: galat),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String idKlien,
                required String jenis,
                required String isi,
                required DateTime dibuat,
                Value<DateTime?> terkirim = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<String?> galat = const Value.absent(),
              }) => AntreanCompanion.insert(id: id, idKlien: idKlien, jenis: jenis, isi: isi, dibuat: dibuat, terkirim: terkirim, status: status, galat: galat),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), BaseReferences(db, table, e))).toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AntreanTableProcessedTableManager =
    ProcessedTableManager<
      _$DbLokal,
      $AntreanTable,
      AntreanData,
      $$AntreanTableFilterComposer,
      $$AntreanTableOrderingComposer,
      $$AntreanTableAnnotationComposer,
      $$AntreanTableCreateCompanionBuilder,
      $$AntreanTableUpdateCompanionBuilder,
      (AntreanData, BaseReferences<_$DbLokal, $AntreanTable, AntreanData>),
      AntreanData,
      PrefetchHooks Function()
    >;
typedef $$CerminTableCreateCompanionBuilder =
    CerminCompanion Function({required String kunci, required String isi, required DateTime diperbarui, Value<int> rowid});
typedef $$CerminTableUpdateCompanionBuilder = CerminCompanion Function({Value<String> kunci, Value<String> isi, Value<DateTime> diperbarui, Value<int> rowid});

class $$CerminTableFilterComposer extends Composer<_$DbLokal, $CerminTable> {
  $$CerminTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get kunci => $composableBuilder(column: $table.kunci, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get isi => $composableBuilder(column: $table.isi, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get diperbarui => $composableBuilder(column: $table.diperbarui, builder: (column) => ColumnFilters(column));
}

class $$CerminTableOrderingComposer extends Composer<_$DbLokal, $CerminTable> {
  $$CerminTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get kunci => $composableBuilder(column: $table.kunci, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get isi => $composableBuilder(column: $table.isi, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get diperbarui => $composableBuilder(column: $table.diperbarui, builder: (column) => ColumnOrderings(column));
}

class $$CerminTableAnnotationComposer extends Composer<_$DbLokal, $CerminTable> {
  $$CerminTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get kunci => $composableBuilder(column: $table.kunci, builder: (column) => column);

  GeneratedColumn<String> get isi => $composableBuilder(column: $table.isi, builder: (column) => column);

  GeneratedColumn<DateTime> get diperbarui => $composableBuilder(column: $table.diperbarui, builder: (column) => column);
}

class $$CerminTableTableManager
    extends
        RootTableManager<
          _$DbLokal,
          $CerminTable,
          CerminData,
          $$CerminTableFilterComposer,
          $$CerminTableOrderingComposer,
          $$CerminTableAnnotationComposer,
          $$CerminTableCreateCompanionBuilder,
          $$CerminTableUpdateCompanionBuilder,
          (CerminData, BaseReferences<_$DbLokal, $CerminTable, CerminData>),
          CerminData,
          PrefetchHooks Function()
        > {
  $$CerminTableTableManager(_$DbLokal db, $CerminTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$CerminTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$CerminTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$CerminTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> kunci = const Value.absent(),
                Value<String> isi = const Value.absent(),
                Value<DateTime> diperbarui = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CerminCompanion(kunci: kunci, isi: isi, diperbarui: diperbarui, rowid: rowid),
          createCompanionCallback: ({required String kunci, required String isi, required DateTime diperbarui, Value<int> rowid = const Value.absent()}) =>
              CerminCompanion.insert(kunci: kunci, isi: isi, diperbarui: diperbarui, rowid: rowid),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), BaseReferences(db, table, e))).toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$CerminTableProcessedTableManager =
    ProcessedTableManager<
      _$DbLokal,
      $CerminTable,
      CerminData,
      $$CerminTableFilterComposer,
      $$CerminTableOrderingComposer,
      $$CerminTableAnnotationComposer,
      $$CerminTableCreateCompanionBuilder,
      $$CerminTableUpdateCompanionBuilder,
      (CerminData, BaseReferences<_$DbLokal, $CerminTable, CerminData>),
      CerminData,
      PrefetchHooks Function()
    >;

class $DbLokalManager {
  final _$DbLokal _db;
  $DbLokalManager(this._db);
  $$SesiTableTableManager get sesi => $$SesiTableTableManager(_db, _db.sesi);
  $$ParameterLokalTableTableManager get parameterLokal => $$ParameterLokalTableTableManager(_db, _db.parameterLokal);
  $$AntreanTableTableManager get antrean => $$AntreanTableTableManager(_db, _db.antrean);
  $$CerminTableTableManager get cermin => $$CerminTableTableManager(_db, _db.cermin);
}
