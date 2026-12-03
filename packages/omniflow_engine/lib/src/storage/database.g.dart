// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class $DriverManifestsTable extends DriverManifests
    with TableInfo<$DriverManifestsTable, ManifestRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DriverManifestsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _manifestJsonMeta = const VerificationMeta(
    'manifestJson',
  );
  @override
  late final GeneratedColumn<String> manifestJson = GeneratedColumn<String>(
    'manifest_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _byAgentMeta = const VerificationMeta(
    'byAgent',
  );
  @override
  late final GeneratedColumn<bool> byAgent = GeneratedColumn<bool>(
    'by_agent',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("by_agent" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [id, manifestJson, updatedAt, byAgent];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'driver_manifests';
  @override
  VerificationContext validateIntegrity(
    Insertable<ManifestRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('manifest_json')) {
      context.handle(
        _manifestJsonMeta,
        manifestJson.isAcceptableOrUnknown(
          data['manifest_json']!,
          _manifestJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_manifestJsonMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('by_agent')) {
      context.handle(
        _byAgentMeta,
        byAgent.isAcceptableOrUnknown(data['by_agent']!, _byAgentMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ManifestRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ManifestRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      manifestJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}manifest_json'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      byAgent: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}by_agent'],
      )!,
    );
  }

  @override
  $DriverManifestsTable createAlias(String alias) {
    return $DriverManifestsTable(attachedDatabase, alias);
  }
}

class ManifestRow extends DataClass implements Insertable<ManifestRow> {
  final String id;
  final String manifestJson;
  final DateTime updatedAt;

  /// Registered by an agent, so what it drives waits for the user until
  /// the user registers or approves it.
  final bool byAgent;
  const ManifestRow({
    required this.id,
    required this.manifestJson,
    required this.updatedAt,
    required this.byAgent,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['manifest_json'] = Variable<String>(manifestJson);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    map['by_agent'] = Variable<bool>(byAgent);
    return map;
  }

  DriverManifestsCompanion toCompanion(bool nullToAbsent) {
    return DriverManifestsCompanion(
      id: Value(id),
      manifestJson: Value(manifestJson),
      updatedAt: Value(updatedAt),
      byAgent: Value(byAgent),
    );
  }

  factory ManifestRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ManifestRow(
      id: serializer.fromJson<String>(json['id']),
      manifestJson: serializer.fromJson<String>(json['manifestJson']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      byAgent: serializer.fromJson<bool>(json['byAgent']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'manifestJson': serializer.toJson<String>(manifestJson),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'byAgent': serializer.toJson<bool>(byAgent),
    };
  }

  ManifestRow copyWith({
    String? id,
    String? manifestJson,
    DateTime? updatedAt,
    bool? byAgent,
  }) => ManifestRow(
    id: id ?? this.id,
    manifestJson: manifestJson ?? this.manifestJson,
    updatedAt: updatedAt ?? this.updatedAt,
    byAgent: byAgent ?? this.byAgent,
  );
  ManifestRow copyWithCompanion(DriverManifestsCompanion data) {
    return ManifestRow(
      id: data.id.present ? data.id.value : this.id,
      manifestJson: data.manifestJson.present
          ? data.manifestJson.value
          : this.manifestJson,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      byAgent: data.byAgent.present ? data.byAgent.value : this.byAgent,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ManifestRow(')
          ..write('id: $id, ')
          ..write('manifestJson: $manifestJson, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('byAgent: $byAgent')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, manifestJson, updatedAt, byAgent);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ManifestRow &&
          other.id == this.id &&
          other.manifestJson == this.manifestJson &&
          other.updatedAt == this.updatedAt &&
          other.byAgent == this.byAgent);
}

class DriverManifestsCompanion extends UpdateCompanion<ManifestRow> {
  final Value<String> id;
  final Value<String> manifestJson;
  final Value<DateTime> updatedAt;
  final Value<bool> byAgent;
  final Value<int> rowid;
  const DriverManifestsCompanion({
    this.id = const Value.absent(),
    this.manifestJson = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.byAgent = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DriverManifestsCompanion.insert({
    required String id,
    required String manifestJson,
    required DateTime updatedAt,
    this.byAgent = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       manifestJson = Value(manifestJson),
       updatedAt = Value(updatedAt);
  static Insertable<ManifestRow> custom({
    Expression<String>? id,
    Expression<String>? manifestJson,
    Expression<DateTime>? updatedAt,
    Expression<bool>? byAgent,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (manifestJson != null) 'manifest_json': manifestJson,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (byAgent != null) 'by_agent': byAgent,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DriverManifestsCompanion copyWith({
    Value<String>? id,
    Value<String>? manifestJson,
    Value<DateTime>? updatedAt,
    Value<bool>? byAgent,
    Value<int>? rowid,
  }) {
    return DriverManifestsCompanion(
      id: id ?? this.id,
      manifestJson: manifestJson ?? this.manifestJson,
      updatedAt: updatedAt ?? this.updatedAt,
      byAgent: byAgent ?? this.byAgent,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (manifestJson.present) {
      map['manifest_json'] = Variable<String>(manifestJson.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (byAgent.present) {
      map['by_agent'] = Variable<bool>(byAgent.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DriverManifestsCompanion(')
          ..write('id: $id, ')
          ..write('manifestJson: $manifestJson, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('byAgent: $byAgent, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DevicesTable extends Devices with TableInfo<$DevicesTable, DeviceRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DevicesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _driverIdMeta = const VerificationMeta(
    'driverId',
  );
  @override
  late final GeneratedColumn<String> driverId = GeneratedColumn<String>(
    'driver_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _hostMeta = const VerificationMeta('host');
  @override
  late final GeneratedColumn<String> host = GeneratedColumn<String>(
    'host',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _portMeta = const VerificationMeta('port');
  @override
  late final GeneratedColumn<int> port = GeneratedColumn<int>(
    'port',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _roomMeta = const VerificationMeta('room');
  @override
  late final GeneratedColumn<String> room = GeneratedColumn<String>(
    'room',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _stableIdMeta = const VerificationMeta(
    'stableId',
  );
  @override
  late final GeneratedColumn<String> stableId = GeneratedColumn<String>(
    'stable_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _settingsJsonMeta = const VerificationMeta(
    'settingsJson',
  );
  @override
  late final GeneratedColumn<String> settingsJson = GeneratedColumn<String>(
    'settings_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _stateJsonMeta = const VerificationMeta(
    'stateJson',
  );
  @override
  late final GeneratedColumn<String> stateJson = GeneratedColumn<String>(
    'state_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _lastSeenMeta = const VerificationMeta(
    'lastSeen',
  );
  @override
  late final GeneratedColumn<DateTime> lastSeen = GeneratedColumn<DateTime>(
    'last_seen',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _favouriteMeta = const VerificationMeta(
    'favourite',
  );
  @override
  late final GeneratedColumn<bool> favourite = GeneratedColumn<bool>(
    'favourite',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("favourite" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _houseMeta = const VerificationMeta('house');
  @override
  late final GeneratedColumn<String> house = GeneratedColumn<String>(
    'house',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    name,
    driverId,
    host,
    port,
    room,
    stableId,
    settingsJson,
    stateJson,
    lastSeen,
    favourite,
    position,
    house,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'devices';
  @override
  VerificationContext validateIntegrity(
    Insertable<DeviceRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('driver_id')) {
      context.handle(
        _driverIdMeta,
        driverId.isAcceptableOrUnknown(data['driver_id']!, _driverIdMeta),
      );
    } else if (isInserting) {
      context.missing(_driverIdMeta);
    }
    if (data.containsKey('host')) {
      context.handle(
        _hostMeta,
        host.isAcceptableOrUnknown(data['host']!, _hostMeta),
      );
    } else if (isInserting) {
      context.missing(_hostMeta);
    }
    if (data.containsKey('port')) {
      context.handle(
        _portMeta,
        port.isAcceptableOrUnknown(data['port']!, _portMeta),
      );
    }
    if (data.containsKey('room')) {
      context.handle(
        _roomMeta,
        room.isAcceptableOrUnknown(data['room']!, _roomMeta),
      );
    }
    if (data.containsKey('stable_id')) {
      context.handle(
        _stableIdMeta,
        stableId.isAcceptableOrUnknown(data['stable_id']!, _stableIdMeta),
      );
    }
    if (data.containsKey('settings_json')) {
      context.handle(
        _settingsJsonMeta,
        settingsJson.isAcceptableOrUnknown(
          data['settings_json']!,
          _settingsJsonMeta,
        ),
      );
    }
    if (data.containsKey('state_json')) {
      context.handle(
        _stateJsonMeta,
        stateJson.isAcceptableOrUnknown(data['state_json']!, _stateJsonMeta),
      );
    }
    if (data.containsKey('last_seen')) {
      context.handle(
        _lastSeenMeta,
        lastSeen.isAcceptableOrUnknown(data['last_seen']!, _lastSeenMeta),
      );
    }
    if (data.containsKey('favourite')) {
      context.handle(
        _favouriteMeta,
        favourite.isAcceptableOrUnknown(data['favourite']!, _favouriteMeta),
      );
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    }
    if (data.containsKey('house')) {
      context.handle(
        _houseMeta,
        house.isAcceptableOrUnknown(data['house']!, _houseMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DeviceRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DeviceRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      driverId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}driver_id'],
      )!,
      host: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}host'],
      )!,
      port: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}port'],
      ),
      room: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}room'],
      ),
      stableId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}stable_id'],
      ),
      settingsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}settings_json'],
      )!,
      stateJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}state_json'],
      )!,
      lastSeen: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}last_seen'],
      ),
      favourite: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}favourite'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      ),
      house: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}house'],
      ),
    );
  }

  @override
  $DevicesTable createAlias(String alias) {
    return $DevicesTable(attachedDatabase, alias);
  }
}

class DeviceRow extends DataClass implements Insertable<DeviceRow> {
  final String id;
  final String name;
  final String driverId;
  final String host;
  final int? port;
  final String? room;
  final String? stableId;

  /// Non-secret settings as JSON.
  final String settingsJson;
  final String stateJson;
  final DateTime? lastSeen;
  final bool favourite;

  /// The device's place among its room's devices, lowest first.
  final int? position;

  /// The house it is in. Null for a person or a phone, which every house
  /// shares, and for a thing added since the last command stamped one.
  final String? house;
  const DeviceRow({
    required this.id,
    required this.name,
    required this.driverId,
    required this.host,
    this.port,
    this.room,
    this.stableId,
    required this.settingsJson,
    required this.stateJson,
    this.lastSeen,
    required this.favourite,
    this.position,
    this.house,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['driver_id'] = Variable<String>(driverId);
    map['host'] = Variable<String>(host);
    if (!nullToAbsent || port != null) {
      map['port'] = Variable<int>(port);
    }
    if (!nullToAbsent || room != null) {
      map['room'] = Variable<String>(room);
    }
    if (!nullToAbsent || stableId != null) {
      map['stable_id'] = Variable<String>(stableId);
    }
    map['settings_json'] = Variable<String>(settingsJson);
    map['state_json'] = Variable<String>(stateJson);
    if (!nullToAbsent || lastSeen != null) {
      map['last_seen'] = Variable<DateTime>(lastSeen);
    }
    map['favourite'] = Variable<bool>(favourite);
    if (!nullToAbsent || position != null) {
      map['position'] = Variable<int>(position);
    }
    if (!nullToAbsent || house != null) {
      map['house'] = Variable<String>(house);
    }
    return map;
  }

  DevicesCompanion toCompanion(bool nullToAbsent) {
    return DevicesCompanion(
      id: Value(id),
      name: Value(name),
      driverId: Value(driverId),
      host: Value(host),
      port: port == null && nullToAbsent ? const Value.absent() : Value(port),
      room: room == null && nullToAbsent ? const Value.absent() : Value(room),
      stableId: stableId == null && nullToAbsent
          ? const Value.absent()
          : Value(stableId),
      settingsJson: Value(settingsJson),
      stateJson: Value(stateJson),
      lastSeen: lastSeen == null && nullToAbsent
          ? const Value.absent()
          : Value(lastSeen),
      favourite: Value(favourite),
      position: position == null && nullToAbsent
          ? const Value.absent()
          : Value(position),
      house: house == null && nullToAbsent
          ? const Value.absent()
          : Value(house),
    );
  }

  factory DeviceRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DeviceRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      driverId: serializer.fromJson<String>(json['driverId']),
      host: serializer.fromJson<String>(json['host']),
      port: serializer.fromJson<int?>(json['port']),
      room: serializer.fromJson<String?>(json['room']),
      stableId: serializer.fromJson<String?>(json['stableId']),
      settingsJson: serializer.fromJson<String>(json['settingsJson']),
      stateJson: serializer.fromJson<String>(json['stateJson']),
      lastSeen: serializer.fromJson<DateTime?>(json['lastSeen']),
      favourite: serializer.fromJson<bool>(json['favourite']),
      position: serializer.fromJson<int?>(json['position']),
      house: serializer.fromJson<String?>(json['house']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'driverId': serializer.toJson<String>(driverId),
      'host': serializer.toJson<String>(host),
      'port': serializer.toJson<int?>(port),
      'room': serializer.toJson<String?>(room),
      'stableId': serializer.toJson<String?>(stableId),
      'settingsJson': serializer.toJson<String>(settingsJson),
      'stateJson': serializer.toJson<String>(stateJson),
      'lastSeen': serializer.toJson<DateTime?>(lastSeen),
      'favourite': serializer.toJson<bool>(favourite),
      'position': serializer.toJson<int?>(position),
      'house': serializer.toJson<String?>(house),
    };
  }

  DeviceRow copyWith({
    String? id,
    String? name,
    String? driverId,
    String? host,
    Value<int?> port = const Value.absent(),
    Value<String?> room = const Value.absent(),
    Value<String?> stableId = const Value.absent(),
    String? settingsJson,
    String? stateJson,
    Value<DateTime?> lastSeen = const Value.absent(),
    bool? favourite,
    Value<int?> position = const Value.absent(),
    Value<String?> house = const Value.absent(),
  }) => DeviceRow(
    id: id ?? this.id,
    name: name ?? this.name,
    driverId: driverId ?? this.driverId,
    host: host ?? this.host,
    port: port.present ? port.value : this.port,
    room: room.present ? room.value : this.room,
    stableId: stableId.present ? stableId.value : this.stableId,
    settingsJson: settingsJson ?? this.settingsJson,
    stateJson: stateJson ?? this.stateJson,
    lastSeen: lastSeen.present ? lastSeen.value : this.lastSeen,
    favourite: favourite ?? this.favourite,
    position: position.present ? position.value : this.position,
    house: house.present ? house.value : this.house,
  );
  DeviceRow copyWithCompanion(DevicesCompanion data) {
    return DeviceRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      driverId: data.driverId.present ? data.driverId.value : this.driverId,
      host: data.host.present ? data.host.value : this.host,
      port: data.port.present ? data.port.value : this.port,
      room: data.room.present ? data.room.value : this.room,
      stableId: data.stableId.present ? data.stableId.value : this.stableId,
      settingsJson: data.settingsJson.present
          ? data.settingsJson.value
          : this.settingsJson,
      stateJson: data.stateJson.present ? data.stateJson.value : this.stateJson,
      lastSeen: data.lastSeen.present ? data.lastSeen.value : this.lastSeen,
      favourite: data.favourite.present ? data.favourite.value : this.favourite,
      position: data.position.present ? data.position.value : this.position,
      house: data.house.present ? data.house.value : this.house,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DeviceRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('driverId: $driverId, ')
          ..write('host: $host, ')
          ..write('port: $port, ')
          ..write('room: $room, ')
          ..write('stableId: $stableId, ')
          ..write('settingsJson: $settingsJson, ')
          ..write('stateJson: $stateJson, ')
          ..write('lastSeen: $lastSeen, ')
          ..write('favourite: $favourite, ')
          ..write('position: $position, ')
          ..write('house: $house')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    driverId,
    host,
    port,
    room,
    stableId,
    settingsJson,
    stateJson,
    lastSeen,
    favourite,
    position,
    house,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DeviceRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.driverId == this.driverId &&
          other.host == this.host &&
          other.port == this.port &&
          other.room == this.room &&
          other.stableId == this.stableId &&
          other.settingsJson == this.settingsJson &&
          other.stateJson == this.stateJson &&
          other.lastSeen == this.lastSeen &&
          other.favourite == this.favourite &&
          other.position == this.position &&
          other.house == this.house);
}

class DevicesCompanion extends UpdateCompanion<DeviceRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> driverId;
  final Value<String> host;
  final Value<int?> port;
  final Value<String?> room;
  final Value<String?> stableId;
  final Value<String> settingsJson;
  final Value<String> stateJson;
  final Value<DateTime?> lastSeen;
  final Value<bool> favourite;
  final Value<int?> position;
  final Value<String?> house;
  final Value<int> rowid;
  const DevicesCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.driverId = const Value.absent(),
    this.host = const Value.absent(),
    this.port = const Value.absent(),
    this.room = const Value.absent(),
    this.stableId = const Value.absent(),
    this.settingsJson = const Value.absent(),
    this.stateJson = const Value.absent(),
    this.lastSeen = const Value.absent(),
    this.favourite = const Value.absent(),
    this.position = const Value.absent(),
    this.house = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DevicesCompanion.insert({
    required String id,
    required String name,
    required String driverId,
    required String host,
    this.port = const Value.absent(),
    this.room = const Value.absent(),
    this.stableId = const Value.absent(),
    this.settingsJson = const Value.absent(),
    this.stateJson = const Value.absent(),
    this.lastSeen = const Value.absent(),
    this.favourite = const Value.absent(),
    this.position = const Value.absent(),
    this.house = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       driverId = Value(driverId),
       host = Value(host);
  static Insertable<DeviceRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? driverId,
    Expression<String>? host,
    Expression<int>? port,
    Expression<String>? room,
    Expression<String>? stableId,
    Expression<String>? settingsJson,
    Expression<String>? stateJson,
    Expression<DateTime>? lastSeen,
    Expression<bool>? favourite,
    Expression<int>? position,
    Expression<String>? house,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (driverId != null) 'driver_id': driverId,
      if (host != null) 'host': host,
      if (port != null) 'port': port,
      if (room != null) 'room': room,
      if (stableId != null) 'stable_id': stableId,
      if (settingsJson != null) 'settings_json': settingsJson,
      if (stateJson != null) 'state_json': stateJson,
      if (lastSeen != null) 'last_seen': lastSeen,
      if (favourite != null) 'favourite': favourite,
      if (position != null) 'position': position,
      if (house != null) 'house': house,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DevicesCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String>? driverId,
    Value<String>? host,
    Value<int?>? port,
    Value<String?>? room,
    Value<String?>? stableId,
    Value<String>? settingsJson,
    Value<String>? stateJson,
    Value<DateTime?>? lastSeen,
    Value<bool>? favourite,
    Value<int?>? position,
    Value<String?>? house,
    Value<int>? rowid,
  }) {
    return DevicesCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      driverId: driverId ?? this.driverId,
      host: host ?? this.host,
      port: port ?? this.port,
      room: room ?? this.room,
      stableId: stableId ?? this.stableId,
      settingsJson: settingsJson ?? this.settingsJson,
      stateJson: stateJson ?? this.stateJson,
      lastSeen: lastSeen ?? this.lastSeen,
      favourite: favourite ?? this.favourite,
      position: position ?? this.position,
      house: house ?? this.house,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (driverId.present) {
      map['driver_id'] = Variable<String>(driverId.value);
    }
    if (host.present) {
      map['host'] = Variable<String>(host.value);
    }
    if (port.present) {
      map['port'] = Variable<int>(port.value);
    }
    if (room.present) {
      map['room'] = Variable<String>(room.value);
    }
    if (stableId.present) {
      map['stable_id'] = Variable<String>(stableId.value);
    }
    if (settingsJson.present) {
      map['settings_json'] = Variable<String>(settingsJson.value);
    }
    if (stateJson.present) {
      map['state_json'] = Variable<String>(stateJson.value);
    }
    if (lastSeen.present) {
      map['last_seen'] = Variable<DateTime>(lastSeen.value);
    }
    if (favourite.present) {
      map['favourite'] = Variable<bool>(favourite.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (house.present) {
      map['house'] = Variable<String>(house.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DevicesCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('driverId: $driverId, ')
          ..write('host: $host, ')
          ..write('port: $port, ')
          ..write('room: $room, ')
          ..write('stableId: $stableId, ')
          ..write('settingsJson: $settingsJson, ')
          ..write('stateJson: $stateJson, ')
          ..write('lastSeen: $lastSeen, ')
          ..write('favourite: $favourite, ')
          ..write('position: $position, ')
          ..write('house: $house, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $FlowsTable extends Flows with TableInfo<$FlowsTable, FlowRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $FlowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _flowJsonMeta = const VerificationMeta(
    'flowJson',
  );
  @override
  late final GeneratedColumn<String> flowJson = GeneratedColumn<String>(
    'flow_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _enabledMeta = const VerificationMeta(
    'enabled',
  );
  @override
  late final GeneratedColumn<bool> enabled = GeneratedColumn<bool>(
    'enabled',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("enabled" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _approvedMeta = const VerificationMeta(
    'approved',
  );
  @override
  late final GeneratedColumn<bool> approved = GeneratedColumn<bool>(
    'approved',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("approved" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _trustedMeta = const VerificationMeta(
    'trusted',
  );
  @override
  late final GeneratedColumn<bool> trusted = GeneratedColumn<bool>(
    'trusted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("trusted" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _sourceMeta = const VerificationMeta('source');
  @override
  late final GeneratedColumn<String> source = GeneratedColumn<String>(
    'source',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(FlowRecord.graph),
  );
  static const VerificationMeta _specJsonMeta = const VerificationMeta(
    'specJson',
  );
  @override
  late final GeneratedColumn<String> specJson = GeneratedColumn<String>(
    'spec_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _houseMeta = const VerificationMeta('house');
  @override
  late final GeneratedColumn<String> house = GeneratedColumn<String>(
    'house',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    flowJson,
    enabled,
    approved,
    trusted,
    source,
    specJson,
    updatedAt,
    house,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'flows';
  @override
  VerificationContext validateIntegrity(
    Insertable<FlowRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('flow_json')) {
      context.handle(
        _flowJsonMeta,
        flowJson.isAcceptableOrUnknown(data['flow_json']!, _flowJsonMeta),
      );
    } else if (isInserting) {
      context.missing(_flowJsonMeta);
    }
    if (data.containsKey('enabled')) {
      context.handle(
        _enabledMeta,
        enabled.isAcceptableOrUnknown(data['enabled']!, _enabledMeta),
      );
    }
    if (data.containsKey('approved')) {
      context.handle(
        _approvedMeta,
        approved.isAcceptableOrUnknown(data['approved']!, _approvedMeta),
      );
    }
    if (data.containsKey('trusted')) {
      context.handle(
        _trustedMeta,
        trusted.isAcceptableOrUnknown(data['trusted']!, _trustedMeta),
      );
    }
    if (data.containsKey('source')) {
      context.handle(
        _sourceMeta,
        source.isAcceptableOrUnknown(data['source']!, _sourceMeta),
      );
    }
    if (data.containsKey('spec_json')) {
      context.handle(
        _specJsonMeta,
        specJson.isAcceptableOrUnknown(data['spec_json']!, _specJsonMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('house')) {
      context.handle(
        _houseMeta,
        house.isAcceptableOrUnknown(data['house']!, _houseMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  FlowRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return FlowRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      flowJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}flow_json'],
      )!,
      enabled: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}enabled'],
      )!,
      approved: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}approved'],
      )!,
      trusted: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}trusted'],
      )!,
      source: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source'],
      )!,
      specJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}spec_json'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      house: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}house'],
      ),
    );
  }

  @override
  $FlowsTable createAlias(String alias) {
    return $FlowsTable(attachedDatabase, alias);
  }
}

class FlowRow extends DataClass implements Insertable<FlowRow> {
  final String id;
  final String flowJson;
  final bool enabled;

  /// False while a flow from MCP, the AI architect or an import waits for
  /// the user to approve its high-risk parts.
  final bool approved;

  /// True when the user saved or approved this version of the flow, so a
  /// later rise in its risk does not revoke the approval.
  final bool trusted;

  /// The form the automation was written in: `link`, `rule`, `graph` or `scene`,
  /// so each surface reopens it as it was written.
  final String source;

  /// The link or rule the flow was compiled from. Null for a graph, which
  /// is its own spec.
  final String? specJson;
  final DateTime updatedAt;

  /// The house the automation, scene or link belongs to.
  final String? house;
  const FlowRow({
    required this.id,
    required this.flowJson,
    required this.enabled,
    required this.approved,
    required this.trusted,
    required this.source,
    this.specJson,
    required this.updatedAt,
    this.house,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['flow_json'] = Variable<String>(flowJson);
    map['enabled'] = Variable<bool>(enabled);
    map['approved'] = Variable<bool>(approved);
    map['trusted'] = Variable<bool>(trusted);
    map['source'] = Variable<String>(source);
    if (!nullToAbsent || specJson != null) {
      map['spec_json'] = Variable<String>(specJson);
    }
    map['updated_at'] = Variable<DateTime>(updatedAt);
    if (!nullToAbsent || house != null) {
      map['house'] = Variable<String>(house);
    }
    return map;
  }

  FlowsCompanion toCompanion(bool nullToAbsent) {
    return FlowsCompanion(
      id: Value(id),
      flowJson: Value(flowJson),
      enabled: Value(enabled),
      approved: Value(approved),
      trusted: Value(trusted),
      source: Value(source),
      specJson: specJson == null && nullToAbsent
          ? const Value.absent()
          : Value(specJson),
      updatedAt: Value(updatedAt),
      house: house == null && nullToAbsent
          ? const Value.absent()
          : Value(house),
    );
  }

  factory FlowRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return FlowRow(
      id: serializer.fromJson<String>(json['id']),
      flowJson: serializer.fromJson<String>(json['flowJson']),
      enabled: serializer.fromJson<bool>(json['enabled']),
      approved: serializer.fromJson<bool>(json['approved']),
      trusted: serializer.fromJson<bool>(json['trusted']),
      source: serializer.fromJson<String>(json['source']),
      specJson: serializer.fromJson<String?>(json['specJson']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      house: serializer.fromJson<String?>(json['house']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'flowJson': serializer.toJson<String>(flowJson),
      'enabled': serializer.toJson<bool>(enabled),
      'approved': serializer.toJson<bool>(approved),
      'trusted': serializer.toJson<bool>(trusted),
      'source': serializer.toJson<String>(source),
      'specJson': serializer.toJson<String?>(specJson),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'house': serializer.toJson<String?>(house),
    };
  }

  FlowRow copyWith({
    String? id,
    String? flowJson,
    bool? enabled,
    bool? approved,
    bool? trusted,
    String? source,
    Value<String?> specJson = const Value.absent(),
    DateTime? updatedAt,
    Value<String?> house = const Value.absent(),
  }) => FlowRow(
    id: id ?? this.id,
    flowJson: flowJson ?? this.flowJson,
    enabled: enabled ?? this.enabled,
    approved: approved ?? this.approved,
    trusted: trusted ?? this.trusted,
    source: source ?? this.source,
    specJson: specJson.present ? specJson.value : this.specJson,
    updatedAt: updatedAt ?? this.updatedAt,
    house: house.present ? house.value : this.house,
  );
  FlowRow copyWithCompanion(FlowsCompanion data) {
    return FlowRow(
      id: data.id.present ? data.id.value : this.id,
      flowJson: data.flowJson.present ? data.flowJson.value : this.flowJson,
      enabled: data.enabled.present ? data.enabled.value : this.enabled,
      approved: data.approved.present ? data.approved.value : this.approved,
      trusted: data.trusted.present ? data.trusted.value : this.trusted,
      source: data.source.present ? data.source.value : this.source,
      specJson: data.specJson.present ? data.specJson.value : this.specJson,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      house: data.house.present ? data.house.value : this.house,
    );
  }

  @override
  String toString() {
    return (StringBuffer('FlowRow(')
          ..write('id: $id, ')
          ..write('flowJson: $flowJson, ')
          ..write('enabled: $enabled, ')
          ..write('approved: $approved, ')
          ..write('trusted: $trusted, ')
          ..write('source: $source, ')
          ..write('specJson: $specJson, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('house: $house')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    flowJson,
    enabled,
    approved,
    trusted,
    source,
    specJson,
    updatedAt,
    house,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FlowRow &&
          other.id == this.id &&
          other.flowJson == this.flowJson &&
          other.enabled == this.enabled &&
          other.approved == this.approved &&
          other.trusted == this.trusted &&
          other.source == this.source &&
          other.specJson == this.specJson &&
          other.updatedAt == this.updatedAt &&
          other.house == this.house);
}

class FlowsCompanion extends UpdateCompanion<FlowRow> {
  final Value<String> id;
  final Value<String> flowJson;
  final Value<bool> enabled;
  final Value<bool> approved;
  final Value<bool> trusted;
  final Value<String> source;
  final Value<String?> specJson;
  final Value<DateTime> updatedAt;
  final Value<String?> house;
  final Value<int> rowid;
  const FlowsCompanion({
    this.id = const Value.absent(),
    this.flowJson = const Value.absent(),
    this.enabled = const Value.absent(),
    this.approved = const Value.absent(),
    this.trusted = const Value.absent(),
    this.source = const Value.absent(),
    this.specJson = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.house = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  FlowsCompanion.insert({
    required String id,
    required String flowJson,
    this.enabled = const Value.absent(),
    this.approved = const Value.absent(),
    this.trusted = const Value.absent(),
    this.source = const Value.absent(),
    this.specJson = const Value.absent(),
    required DateTime updatedAt,
    this.house = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       flowJson = Value(flowJson),
       updatedAt = Value(updatedAt);
  static Insertable<FlowRow> custom({
    Expression<String>? id,
    Expression<String>? flowJson,
    Expression<bool>? enabled,
    Expression<bool>? approved,
    Expression<bool>? trusted,
    Expression<String>? source,
    Expression<String>? specJson,
    Expression<DateTime>? updatedAt,
    Expression<String>? house,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (flowJson != null) 'flow_json': flowJson,
      if (enabled != null) 'enabled': enabled,
      if (approved != null) 'approved': approved,
      if (trusted != null) 'trusted': trusted,
      if (source != null) 'source': source,
      if (specJson != null) 'spec_json': specJson,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (house != null) 'house': house,
      if (rowid != null) 'rowid': rowid,
    });
  }

  FlowsCompanion copyWith({
    Value<String>? id,
    Value<String>? flowJson,
    Value<bool>? enabled,
    Value<bool>? approved,
    Value<bool>? trusted,
    Value<String>? source,
    Value<String?>? specJson,
    Value<DateTime>? updatedAt,
    Value<String?>? house,
    Value<int>? rowid,
  }) {
    return FlowsCompanion(
      id: id ?? this.id,
      flowJson: flowJson ?? this.flowJson,
      enabled: enabled ?? this.enabled,
      approved: approved ?? this.approved,
      trusted: trusted ?? this.trusted,
      source: source ?? this.source,
      specJson: specJson ?? this.specJson,
      updatedAt: updatedAt ?? this.updatedAt,
      house: house ?? this.house,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (flowJson.present) {
      map['flow_json'] = Variable<String>(flowJson.value);
    }
    if (enabled.present) {
      map['enabled'] = Variable<bool>(enabled.value);
    }
    if (approved.present) {
      map['approved'] = Variable<bool>(approved.value);
    }
    if (trusted.present) {
      map['trusted'] = Variable<bool>(trusted.value);
    }
    if (source.present) {
      map['source'] = Variable<String>(source.value);
    }
    if (specJson.present) {
      map['spec_json'] = Variable<String>(specJson.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (house.present) {
      map['house'] = Variable<String>(house.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('FlowsCompanion(')
          ..write('id: $id, ')
          ..write('flowJson: $flowJson, ')
          ..write('enabled: $enabled, ')
          ..write('approved: $approved, ')
          ..write('trusted: $trusted, ')
          ..write('source: $source, ')
          ..write('specJson: $specJson, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('house: $house, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ZonesTable extends Zones with TableInfo<$ZonesTable, ZoneRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ZonesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _zoneJsonMeta = const VerificationMeta(
    'zoneJson',
  );
  @override
  late final GeneratedColumn<String> zoneJson = GeneratedColumn<String>(
    'zone_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, zoneJson];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'zones';
  @override
  VerificationContext validateIntegrity(
    Insertable<ZoneRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('zone_json')) {
      context.handle(
        _zoneJsonMeta,
        zoneJson.isAcceptableOrUnknown(data['zone_json']!, _zoneJsonMeta),
      );
    } else if (isInserting) {
      context.missing(_zoneJsonMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ZoneRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ZoneRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      zoneJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}zone_json'],
      )!,
    );
  }

  @override
  $ZonesTable createAlias(String alias) {
    return $ZonesTable(attachedDatabase, alias);
  }
}

class ZoneRow extends DataClass implements Insertable<ZoneRow> {
  final String id;
  final String zoneJson;
  const ZoneRow({required this.id, required this.zoneJson});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['zone_json'] = Variable<String>(zoneJson);
    return map;
  }

  ZonesCompanion toCompanion(bool nullToAbsent) {
    return ZonesCompanion(id: Value(id), zoneJson: Value(zoneJson));
  }

  factory ZoneRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ZoneRow(
      id: serializer.fromJson<String>(json['id']),
      zoneJson: serializer.fromJson<String>(json['zoneJson']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'zoneJson': serializer.toJson<String>(zoneJson),
    };
  }

  ZoneRow copyWith({String? id, String? zoneJson}) =>
      ZoneRow(id: id ?? this.id, zoneJson: zoneJson ?? this.zoneJson);
  ZoneRow copyWithCompanion(ZonesCompanion data) {
    return ZoneRow(
      id: data.id.present ? data.id.value : this.id,
      zoneJson: data.zoneJson.present ? data.zoneJson.value : this.zoneJson,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ZoneRow(')
          ..write('id: $id, ')
          ..write('zoneJson: $zoneJson')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, zoneJson);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ZoneRow &&
          other.id == this.id &&
          other.zoneJson == this.zoneJson);
}

class ZonesCompanion extends UpdateCompanion<ZoneRow> {
  final Value<String> id;
  final Value<String> zoneJson;
  final Value<int> rowid;
  const ZonesCompanion({
    this.id = const Value.absent(),
    this.zoneJson = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ZonesCompanion.insert({
    required String id,
    required String zoneJson,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       zoneJson = Value(zoneJson);
  static Insertable<ZoneRow> custom({
    Expression<String>? id,
    Expression<String>? zoneJson,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (zoneJson != null) 'zone_json': zoneJson,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ZonesCompanion copyWith({
    Value<String>? id,
    Value<String>? zoneJson,
    Value<int>? rowid,
  }) {
    return ZonesCompanion(
      id: id ?? this.id,
      zoneJson: zoneJson ?? this.zoneJson,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (zoneJson.present) {
      map['zone_json'] = Variable<String>(zoneJson.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ZonesCompanion(')
          ..write('id: $id, ')
          ..write('zoneJson: $zoneJson, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $GlobalVariablesTable extends GlobalVariables
    with TableInfo<$GlobalVariablesTable, GlobalRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $GlobalVariablesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueJsonMeta = const VerificationMeta(
    'valueJson',
  );
  @override
  late final GeneratedColumn<String> valueJson = GeneratedColumn<String>(
    'value_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _houseMeta = const VerificationMeta('house');
  @override
  late final GeneratedColumn<String> house = GeneratedColumn<String>(
    'house',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [name, valueJson, updatedAt, house];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'global_variables';
  @override
  VerificationContext validateIntegrity(
    Insertable<GlobalRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('value_json')) {
      context.handle(
        _valueJsonMeta,
        valueJson.isAcceptableOrUnknown(data['value_json']!, _valueJsonMeta),
      );
    } else if (isInserting) {
      context.missing(_valueJsonMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('house')) {
      context.handle(
        _houseMeta,
        house.isAcceptableOrUnknown(data['house']!, _houseMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {name};
  @override
  GlobalRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return GlobalRow(
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      valueJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}value_json'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      house: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}house'],
      ),
    );
  }

  @override
  $GlobalVariablesTable createAlias(String alias) {
    return $GlobalVariablesTable(attachedDatabase, alias);
  }
}

class GlobalRow extends DataClass implements Insertable<GlobalRow> {
  final String name;
  final String valueJson;
  final DateTime updatedAt;

  /// The house a variable set by hand belongs to. Null for one a rule or
  /// the engine set, which every house sees.
  final String? house;
  const GlobalRow({
    required this.name,
    required this.valueJson,
    required this.updatedAt,
    this.house,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['name'] = Variable<String>(name);
    map['value_json'] = Variable<String>(valueJson);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    if (!nullToAbsent || house != null) {
      map['house'] = Variable<String>(house);
    }
    return map;
  }

  GlobalVariablesCompanion toCompanion(bool nullToAbsent) {
    return GlobalVariablesCompanion(
      name: Value(name),
      valueJson: Value(valueJson),
      updatedAt: Value(updatedAt),
      house: house == null && nullToAbsent
          ? const Value.absent()
          : Value(house),
    );
  }

  factory GlobalRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return GlobalRow(
      name: serializer.fromJson<String>(json['name']),
      valueJson: serializer.fromJson<String>(json['valueJson']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      house: serializer.fromJson<String?>(json['house']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'name': serializer.toJson<String>(name),
      'valueJson': serializer.toJson<String>(valueJson),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'house': serializer.toJson<String?>(house),
    };
  }

  GlobalRow copyWith({
    String? name,
    String? valueJson,
    DateTime? updatedAt,
    Value<String?> house = const Value.absent(),
  }) => GlobalRow(
    name: name ?? this.name,
    valueJson: valueJson ?? this.valueJson,
    updatedAt: updatedAt ?? this.updatedAt,
    house: house.present ? house.value : this.house,
  );
  GlobalRow copyWithCompanion(GlobalVariablesCompanion data) {
    return GlobalRow(
      name: data.name.present ? data.name.value : this.name,
      valueJson: data.valueJson.present ? data.valueJson.value : this.valueJson,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      house: data.house.present ? data.house.value : this.house,
    );
  }

  @override
  String toString() {
    return (StringBuffer('GlobalRow(')
          ..write('name: $name, ')
          ..write('valueJson: $valueJson, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('house: $house')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(name, valueJson, updatedAt, house);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GlobalRow &&
          other.name == this.name &&
          other.valueJson == this.valueJson &&
          other.updatedAt == this.updatedAt &&
          other.house == this.house);
}

class GlobalVariablesCompanion extends UpdateCompanion<GlobalRow> {
  final Value<String> name;
  final Value<String> valueJson;
  final Value<DateTime> updatedAt;
  final Value<String?> house;
  final Value<int> rowid;
  const GlobalVariablesCompanion({
    this.name = const Value.absent(),
    this.valueJson = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.house = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  GlobalVariablesCompanion.insert({
    required String name,
    required String valueJson,
    required DateTime updatedAt,
    this.house = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : name = Value(name),
       valueJson = Value(valueJson),
       updatedAt = Value(updatedAt);
  static Insertable<GlobalRow> custom({
    Expression<String>? name,
    Expression<String>? valueJson,
    Expression<DateTime>? updatedAt,
    Expression<String>? house,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (name != null) 'name': name,
      if (valueJson != null) 'value_json': valueJson,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (house != null) 'house': house,
      if (rowid != null) 'rowid': rowid,
    });
  }

  GlobalVariablesCompanion copyWith({
    Value<String>? name,
    Value<String>? valueJson,
    Value<DateTime>? updatedAt,
    Value<String?>? house,
    Value<int>? rowid,
  }) {
    return GlobalVariablesCompanion(
      name: name ?? this.name,
      valueJson: valueJson ?? this.valueJson,
      updatedAt: updatedAt ?? this.updatedAt,
      house: house ?? this.house,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (valueJson.present) {
      map['value_json'] = Variable<String>(valueJson.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (house.present) {
      map['house'] = Variable<String>(house.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('GlobalVariablesCompanion(')
          ..write('name: $name, ')
          ..write('valueJson: $valueJson, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('house: $house, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ExecutionLogTable extends ExecutionLog
    with TableInfo<$ExecutionLogTable, LogRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ExecutionLogTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _runIdMeta = const VerificationMeta('runId');
  @override
  late final GeneratedColumn<String> runId = GeneratedColumn<String>(
    'run_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _flowIdMeta = const VerificationMeta('flowId');
  @override
  late final GeneratedColumn<String> flowId = GeneratedColumn<String>(
    'flow_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _outcomeMeta = const VerificationMeta(
    'outcome',
  );
  @override
  late final GeneratedColumn<String> outcome = GeneratedColumn<String>(
    'outcome',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startedAtMeta = const VerificationMeta(
    'startedAt',
  );
  @override
  late final GeneratedColumn<DateTime> startedAt = GeneratedColumn<DateTime>(
    'started_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _traceJsonMeta = const VerificationMeta(
    'traceJson',
  );
  @override
  late final GeneratedColumn<String> traceJson = GeneratedColumn<String>(
    'trace_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    runId,
    flowId,
    outcome,
    startedAt,
    traceJson,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'execution_log';
  @override
  VerificationContext validateIntegrity(
    Insertable<LogRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('run_id')) {
      context.handle(
        _runIdMeta,
        runId.isAcceptableOrUnknown(data['run_id']!, _runIdMeta),
      );
    } else if (isInserting) {
      context.missing(_runIdMeta);
    }
    if (data.containsKey('flow_id')) {
      context.handle(
        _flowIdMeta,
        flowId.isAcceptableOrUnknown(data['flow_id']!, _flowIdMeta),
      );
    } else if (isInserting) {
      context.missing(_flowIdMeta);
    }
    if (data.containsKey('outcome')) {
      context.handle(
        _outcomeMeta,
        outcome.isAcceptableOrUnknown(data['outcome']!, _outcomeMeta),
      );
    } else if (isInserting) {
      context.missing(_outcomeMeta);
    }
    if (data.containsKey('started_at')) {
      context.handle(
        _startedAtMeta,
        startedAt.isAcceptableOrUnknown(data['started_at']!, _startedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_startedAtMeta);
    }
    if (data.containsKey('trace_json')) {
      context.handle(
        _traceJsonMeta,
        traceJson.isAcceptableOrUnknown(data['trace_json']!, _traceJsonMeta),
      );
    } else if (isInserting) {
      context.missing(_traceJsonMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  LogRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LogRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      runId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}run_id'],
      )!,
      flowId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}flow_id'],
      )!,
      outcome: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}outcome'],
      )!,
      startedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}started_at'],
      )!,
      traceJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}trace_json'],
      )!,
    );
  }

  @override
  $ExecutionLogTable createAlias(String alias) {
    return $ExecutionLogTable(attachedDatabase, alias);
  }
}

class LogRow extends DataClass implements Insertable<LogRow> {
  final int id;
  final String runId;
  final String flowId;
  final String outcome;
  final DateTime startedAt;
  final String traceJson;
  const LogRow({
    required this.id,
    required this.runId,
    required this.flowId,
    required this.outcome,
    required this.startedAt,
    required this.traceJson,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['run_id'] = Variable<String>(runId);
    map['flow_id'] = Variable<String>(flowId);
    map['outcome'] = Variable<String>(outcome);
    map['started_at'] = Variable<DateTime>(startedAt);
    map['trace_json'] = Variable<String>(traceJson);
    return map;
  }

  ExecutionLogCompanion toCompanion(bool nullToAbsent) {
    return ExecutionLogCompanion(
      id: Value(id),
      runId: Value(runId),
      flowId: Value(flowId),
      outcome: Value(outcome),
      startedAt: Value(startedAt),
      traceJson: Value(traceJson),
    );
  }

  factory LogRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LogRow(
      id: serializer.fromJson<int>(json['id']),
      runId: serializer.fromJson<String>(json['runId']),
      flowId: serializer.fromJson<String>(json['flowId']),
      outcome: serializer.fromJson<String>(json['outcome']),
      startedAt: serializer.fromJson<DateTime>(json['startedAt']),
      traceJson: serializer.fromJson<String>(json['traceJson']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'runId': serializer.toJson<String>(runId),
      'flowId': serializer.toJson<String>(flowId),
      'outcome': serializer.toJson<String>(outcome),
      'startedAt': serializer.toJson<DateTime>(startedAt),
      'traceJson': serializer.toJson<String>(traceJson),
    };
  }

  LogRow copyWith({
    int? id,
    String? runId,
    String? flowId,
    String? outcome,
    DateTime? startedAt,
    String? traceJson,
  }) => LogRow(
    id: id ?? this.id,
    runId: runId ?? this.runId,
    flowId: flowId ?? this.flowId,
    outcome: outcome ?? this.outcome,
    startedAt: startedAt ?? this.startedAt,
    traceJson: traceJson ?? this.traceJson,
  );
  LogRow copyWithCompanion(ExecutionLogCompanion data) {
    return LogRow(
      id: data.id.present ? data.id.value : this.id,
      runId: data.runId.present ? data.runId.value : this.runId,
      flowId: data.flowId.present ? data.flowId.value : this.flowId,
      outcome: data.outcome.present ? data.outcome.value : this.outcome,
      startedAt: data.startedAt.present ? data.startedAt.value : this.startedAt,
      traceJson: data.traceJson.present ? data.traceJson.value : this.traceJson,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LogRow(')
          ..write('id: $id, ')
          ..write('runId: $runId, ')
          ..write('flowId: $flowId, ')
          ..write('outcome: $outcome, ')
          ..write('startedAt: $startedAt, ')
          ..write('traceJson: $traceJson')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, runId, flowId, outcome, startedAt, traceJson);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LogRow &&
          other.id == this.id &&
          other.runId == this.runId &&
          other.flowId == this.flowId &&
          other.outcome == this.outcome &&
          other.startedAt == this.startedAt &&
          other.traceJson == this.traceJson);
}

class ExecutionLogCompanion extends UpdateCompanion<LogRow> {
  final Value<int> id;
  final Value<String> runId;
  final Value<String> flowId;
  final Value<String> outcome;
  final Value<DateTime> startedAt;
  final Value<String> traceJson;
  const ExecutionLogCompanion({
    this.id = const Value.absent(),
    this.runId = const Value.absent(),
    this.flowId = const Value.absent(),
    this.outcome = const Value.absent(),
    this.startedAt = const Value.absent(),
    this.traceJson = const Value.absent(),
  });
  ExecutionLogCompanion.insert({
    this.id = const Value.absent(),
    required String runId,
    required String flowId,
    required String outcome,
    required DateTime startedAt,
    required String traceJson,
  }) : runId = Value(runId),
       flowId = Value(flowId),
       outcome = Value(outcome),
       startedAt = Value(startedAt),
       traceJson = Value(traceJson);
  static Insertable<LogRow> custom({
    Expression<int>? id,
    Expression<String>? runId,
    Expression<String>? flowId,
    Expression<String>? outcome,
    Expression<DateTime>? startedAt,
    Expression<String>? traceJson,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (runId != null) 'run_id': runId,
      if (flowId != null) 'flow_id': flowId,
      if (outcome != null) 'outcome': outcome,
      if (startedAt != null) 'started_at': startedAt,
      if (traceJson != null) 'trace_json': traceJson,
    });
  }

  ExecutionLogCompanion copyWith({
    Value<int>? id,
    Value<String>? runId,
    Value<String>? flowId,
    Value<String>? outcome,
    Value<DateTime>? startedAt,
    Value<String>? traceJson,
  }) {
    return ExecutionLogCompanion(
      id: id ?? this.id,
      runId: runId ?? this.runId,
      flowId: flowId ?? this.flowId,
      outcome: outcome ?? this.outcome,
      startedAt: startedAt ?? this.startedAt,
      traceJson: traceJson ?? this.traceJson,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (runId.present) {
      map['run_id'] = Variable<String>(runId.value);
    }
    if (flowId.present) {
      map['flow_id'] = Variable<String>(flowId.value);
    }
    if (outcome.present) {
      map['outcome'] = Variable<String>(outcome.value);
    }
    if (startedAt.present) {
      map['started_at'] = Variable<DateTime>(startedAt.value);
    }
    if (traceJson.present) {
      map['trace_json'] = Variable<String>(traceJson.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ExecutionLogCompanion(')
          ..write('id: $id, ')
          ..write('runId: $runId, ')
          ..write('flowId: $flowId, ')
          ..write('outcome: $outcome, ')
          ..write('startedAt: $startedAt, ')
          ..write('traceJson: $traceJson')
          ..write(')'))
        .toString();
  }
}

class $BoardDescribesTable extends BoardDescribes
    with TableInfo<$BoardDescribesTable, BoardDescribeRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $BoardDescribesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _describeJsonMeta = const VerificationMeta(
    'describeJson',
  );
  @override
  late final GeneratedColumn<String> describeJson = GeneratedColumn<String>(
    'describe_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _seenAtMeta = const VerificationMeta('seenAt');
  @override
  late final GeneratedColumn<DateTime> seenAt = GeneratedColumn<DateTime>(
    'seen_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [deviceId, describeJson, seenAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'board_describes';
  @override
  VerificationContext validateIntegrity(
    Insertable<BoardDescribeRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    if (data.containsKey('describe_json')) {
      context.handle(
        _describeJsonMeta,
        describeJson.isAcceptableOrUnknown(
          data['describe_json']!,
          _describeJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_describeJsonMeta);
    }
    if (data.containsKey('seen_at')) {
      context.handle(
        _seenAtMeta,
        seenAt.isAcceptableOrUnknown(data['seen_at']!, _seenAtMeta),
      );
    } else if (isInserting) {
      context.missing(_seenAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {deviceId};
  @override
  BoardDescribeRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return BoardDescribeRow(
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
      describeJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}describe_json'],
      )!,
      seenAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}seen_at'],
      )!,
    );
  }

  @override
  $BoardDescribesTable createAlias(String alias) {
    return $BoardDescribesTable(attachedDatabase, alias);
  }
}

class BoardDescribeRow extends DataClass
    implements Insertable<BoardDescribeRow> {
  final String deviceId;
  final String describeJson;
  final DateTime seenAt;
  const BoardDescribeRow({
    required this.deviceId,
    required this.describeJson,
    required this.seenAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['device_id'] = Variable<String>(deviceId);
    map['describe_json'] = Variable<String>(describeJson);
    map['seen_at'] = Variable<DateTime>(seenAt);
    return map;
  }

  BoardDescribesCompanion toCompanion(bool nullToAbsent) {
    return BoardDescribesCompanion(
      deviceId: Value(deviceId),
      describeJson: Value(describeJson),
      seenAt: Value(seenAt),
    );
  }

  factory BoardDescribeRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return BoardDescribeRow(
      deviceId: serializer.fromJson<String>(json['deviceId']),
      describeJson: serializer.fromJson<String>(json['describeJson']),
      seenAt: serializer.fromJson<DateTime>(json['seenAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'deviceId': serializer.toJson<String>(deviceId),
      'describeJson': serializer.toJson<String>(describeJson),
      'seenAt': serializer.toJson<DateTime>(seenAt),
    };
  }

  BoardDescribeRow copyWith({
    String? deviceId,
    String? describeJson,
    DateTime? seenAt,
  }) => BoardDescribeRow(
    deviceId: deviceId ?? this.deviceId,
    describeJson: describeJson ?? this.describeJson,
    seenAt: seenAt ?? this.seenAt,
  );
  BoardDescribeRow copyWithCompanion(BoardDescribesCompanion data) {
    return BoardDescribeRow(
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
      describeJson: data.describeJson.present
          ? data.describeJson.value
          : this.describeJson,
      seenAt: data.seenAt.present ? data.seenAt.value : this.seenAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('BoardDescribeRow(')
          ..write('deviceId: $deviceId, ')
          ..write('describeJson: $describeJson, ')
          ..write('seenAt: $seenAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(deviceId, describeJson, seenAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is BoardDescribeRow &&
          other.deviceId == this.deviceId &&
          other.describeJson == this.describeJson &&
          other.seenAt == this.seenAt);
}

class BoardDescribesCompanion extends UpdateCompanion<BoardDescribeRow> {
  final Value<String> deviceId;
  final Value<String> describeJson;
  final Value<DateTime> seenAt;
  final Value<int> rowid;
  const BoardDescribesCompanion({
    this.deviceId = const Value.absent(),
    this.describeJson = const Value.absent(),
    this.seenAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  BoardDescribesCompanion.insert({
    required String deviceId,
    required String describeJson,
    required DateTime seenAt,
    this.rowid = const Value.absent(),
  }) : deviceId = Value(deviceId),
       describeJson = Value(describeJson),
       seenAt = Value(seenAt);
  static Insertable<BoardDescribeRow> custom({
    Expression<String>? deviceId,
    Expression<String>? describeJson,
    Expression<DateTime>? seenAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (deviceId != null) 'device_id': deviceId,
      if (describeJson != null) 'describe_json': describeJson,
      if (seenAt != null) 'seen_at': seenAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  BoardDescribesCompanion copyWith({
    Value<String>? deviceId,
    Value<String>? describeJson,
    Value<DateTime>? seenAt,
    Value<int>? rowid,
  }) {
    return BoardDescribesCompanion(
      deviceId: deviceId ?? this.deviceId,
      describeJson: describeJson ?? this.describeJson,
      seenAt: seenAt ?? this.seenAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (describeJson.present) {
      map['describe_json'] = Variable<String>(describeJson.value);
    }
    if (seenAt.present) {
      map['seen_at'] = Variable<DateTime>(seenAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('BoardDescribesCompanion(')
          ..write('deviceId: $deviceId, ')
          ..write('describeJson: $describeJson, ')
          ..write('seenAt: $seenAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $RoomsTable extends Rooms with TableInfo<$RoomsTable, RoomRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RoomsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _houseMeta = const VerificationMeta('house');
  @override
  late final GeneratedColumn<String> house = GeneratedColumn<String>(
    'house',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [id, name, position, house];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'rooms';
  @override
  VerificationContext validateIntegrity(
    Insertable<RoomRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    }
    if (data.containsKey('house')) {
      context.handle(
        _houseMeta,
        house.isAcceptableOrUnknown(data['house']!, _houseMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  RoomRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RoomRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      house: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}house'],
      ),
    );
  }

  @override
  $RoomsTable createAlias(String alias) {
    return $RoomsTable(attachedDatabase, alias);
  }
}

class RoomRow extends DataClass implements Insertable<RoomRow> {
  final String id;
  final String name;
  final int position;

  /// The house the room is in.
  final String? house;
  const RoomRow({
    required this.id,
    required this.name,
    required this.position,
    this.house,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['position'] = Variable<int>(position);
    if (!nullToAbsent || house != null) {
      map['house'] = Variable<String>(house);
    }
    return map;
  }

  RoomsCompanion toCompanion(bool nullToAbsent) {
    return RoomsCompanion(
      id: Value(id),
      name: Value(name),
      position: Value(position),
      house: house == null && nullToAbsent
          ? const Value.absent()
          : Value(house),
    );
  }

  factory RoomRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RoomRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      position: serializer.fromJson<int>(json['position']),
      house: serializer.fromJson<String?>(json['house']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'position': serializer.toJson<int>(position),
      'house': serializer.toJson<String?>(house),
    };
  }

  RoomRow copyWith({
    String? id,
    String? name,
    int? position,
    Value<String?> house = const Value.absent(),
  }) => RoomRow(
    id: id ?? this.id,
    name: name ?? this.name,
    position: position ?? this.position,
    house: house.present ? house.value : this.house,
  );
  RoomRow copyWithCompanion(RoomsCompanion data) {
    return RoomRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      position: data.position.present ? data.position.value : this.position,
      house: data.house.present ? data.house.value : this.house,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RoomRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('position: $position, ')
          ..write('house: $house')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, position, house);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RoomRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.position == this.position &&
          other.house == this.house);
}

class RoomsCompanion extends UpdateCompanion<RoomRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<int> position;
  final Value<String?> house;
  final Value<int> rowid;
  const RoomsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.position = const Value.absent(),
    this.house = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RoomsCompanion.insert({
    required String id,
    required String name,
    this.position = const Value.absent(),
    this.house = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name);
  static Insertable<RoomRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<int>? position,
    Expression<String>? house,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (position != null) 'position': position,
      if (house != null) 'house': house,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RoomsCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<int>? position,
    Value<String?>? house,
    Value<int>? rowid,
  }) {
    return RoomsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      position: position ?? this.position,
      house: house ?? this.house,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (house.present) {
      map['house'] = Variable<String>(house.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RoomsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('position: $position, ')
          ..write('house: $house, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DeviceHistoryTable extends DeviceHistory
    with TableInfo<$DeviceHistoryTable, HistoryRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DeviceHistoryTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueJsonMeta = const VerificationMeta(
    'valueJson',
  );
  @override
  late final GeneratedColumn<String> valueJson = GeneratedColumn<String>(
    'value_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _atMeta = const VerificationMeta('at');
  @override
  late final GeneratedColumn<DateTime> at = GeneratedColumn<DateTime>(
    'at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _changedByMeta = const VerificationMeta(
    'changedBy',
  );
  @override
  late final GeneratedColumn<String> changedBy = GeneratedColumn<String>(
    'changed_by',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    deviceId,
    key,
    valueJson,
    at,
    changedBy,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'device_history';
  @override
  VerificationContext validateIntegrity(
    Insertable<HistoryRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value_json')) {
      context.handle(
        _valueJsonMeta,
        valueJson.isAcceptableOrUnknown(data['value_json']!, _valueJsonMeta),
      );
    } else if (isInserting) {
      context.missing(_valueJsonMeta);
    }
    if (data.containsKey('at')) {
      context.handle(_atMeta, at.isAcceptableOrUnknown(data['at']!, _atMeta));
    } else if (isInserting) {
      context.missing(_atMeta);
    }
    if (data.containsKey('changed_by')) {
      context.handle(
        _changedByMeta,
        changedBy.isAcceptableOrUnknown(data['changed_by']!, _changedByMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  HistoryRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HistoryRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      valueJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}value_json'],
      )!,
      at: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}at'],
      )!,
      changedBy: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}changed_by'],
      ),
    );
  }

  @override
  $DeviceHistoryTable createAlias(String alias) {
    return $DeviceHistoryTable(attachedDatabase, alias);
  }
}

class HistoryRow extends DataClass implements Insertable<HistoryRow> {
  final int id;
  final String deviceId;
  final String key;
  final String valueJson;
  final DateTime at;

  /// The automation that made the change, or `user`. Null when the device
  /// reported it.
  final String? changedBy;
  const HistoryRow({
    required this.id,
    required this.deviceId,
    required this.key,
    required this.valueJson,
    required this.at,
    this.changedBy,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['device_id'] = Variable<String>(deviceId);
    map['key'] = Variable<String>(key);
    map['value_json'] = Variable<String>(valueJson);
    map['at'] = Variable<DateTime>(at);
    if (!nullToAbsent || changedBy != null) {
      map['changed_by'] = Variable<String>(changedBy);
    }
    return map;
  }

  DeviceHistoryCompanion toCompanion(bool nullToAbsent) {
    return DeviceHistoryCompanion(
      id: Value(id),
      deviceId: Value(deviceId),
      key: Value(key),
      valueJson: Value(valueJson),
      at: Value(at),
      changedBy: changedBy == null && nullToAbsent
          ? const Value.absent()
          : Value(changedBy),
    );
  }

  factory HistoryRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HistoryRow(
      id: serializer.fromJson<int>(json['id']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
      key: serializer.fromJson<String>(json['key']),
      valueJson: serializer.fromJson<String>(json['valueJson']),
      at: serializer.fromJson<DateTime>(json['at']),
      changedBy: serializer.fromJson<String?>(json['changedBy']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'deviceId': serializer.toJson<String>(deviceId),
      'key': serializer.toJson<String>(key),
      'valueJson': serializer.toJson<String>(valueJson),
      'at': serializer.toJson<DateTime>(at),
      'changedBy': serializer.toJson<String?>(changedBy),
    };
  }

  HistoryRow copyWith({
    int? id,
    String? deviceId,
    String? key,
    String? valueJson,
    DateTime? at,
    Value<String?> changedBy = const Value.absent(),
  }) => HistoryRow(
    id: id ?? this.id,
    deviceId: deviceId ?? this.deviceId,
    key: key ?? this.key,
    valueJson: valueJson ?? this.valueJson,
    at: at ?? this.at,
    changedBy: changedBy.present ? changedBy.value : this.changedBy,
  );
  HistoryRow copyWithCompanion(DeviceHistoryCompanion data) {
    return HistoryRow(
      id: data.id.present ? data.id.value : this.id,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
      key: data.key.present ? data.key.value : this.key,
      valueJson: data.valueJson.present ? data.valueJson.value : this.valueJson,
      at: data.at.present ? data.at.value : this.at,
      changedBy: data.changedBy.present ? data.changedBy.value : this.changedBy,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HistoryRow(')
          ..write('id: $id, ')
          ..write('deviceId: $deviceId, ')
          ..write('key: $key, ')
          ..write('valueJson: $valueJson, ')
          ..write('at: $at, ')
          ..write('changedBy: $changedBy')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, deviceId, key, valueJson, at, changedBy);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HistoryRow &&
          other.id == this.id &&
          other.deviceId == this.deviceId &&
          other.key == this.key &&
          other.valueJson == this.valueJson &&
          other.at == this.at &&
          other.changedBy == this.changedBy);
}

class DeviceHistoryCompanion extends UpdateCompanion<HistoryRow> {
  final Value<int> id;
  final Value<String> deviceId;
  final Value<String> key;
  final Value<String> valueJson;
  final Value<DateTime> at;
  final Value<String?> changedBy;
  const DeviceHistoryCompanion({
    this.id = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.key = const Value.absent(),
    this.valueJson = const Value.absent(),
    this.at = const Value.absent(),
    this.changedBy = const Value.absent(),
  });
  DeviceHistoryCompanion.insert({
    this.id = const Value.absent(),
    required String deviceId,
    required String key,
    required String valueJson,
    required DateTime at,
    this.changedBy = const Value.absent(),
  }) : deviceId = Value(deviceId),
       key = Value(key),
       valueJson = Value(valueJson),
       at = Value(at);
  static Insertable<HistoryRow> custom({
    Expression<int>? id,
    Expression<String>? deviceId,
    Expression<String>? key,
    Expression<String>? valueJson,
    Expression<DateTime>? at,
    Expression<String>? changedBy,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (deviceId != null) 'device_id': deviceId,
      if (key != null) 'key': key,
      if (valueJson != null) 'value_json': valueJson,
      if (at != null) 'at': at,
      if (changedBy != null) 'changed_by': changedBy,
    });
  }

  DeviceHistoryCompanion copyWith({
    Value<int>? id,
    Value<String>? deviceId,
    Value<String>? key,
    Value<String>? valueJson,
    Value<DateTime>? at,
    Value<String?>? changedBy,
  }) {
    return DeviceHistoryCompanion(
      id: id ?? this.id,
      deviceId: deviceId ?? this.deviceId,
      key: key ?? this.key,
      valueJson: valueJson ?? this.valueJson,
      at: at ?? this.at,
      changedBy: changedBy ?? this.changedBy,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (valueJson.present) {
      map['value_json'] = Variable<String>(valueJson.value);
    }
    if (at.present) {
      map['at'] = Variable<DateTime>(at.value);
    }
    if (changedBy.present) {
      map['changed_by'] = Variable<String>(changedBy.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DeviceHistoryCompanion(')
          ..write('id: $id, ')
          ..write('deviceId: $deviceId, ')
          ..write('key: $key, ')
          ..write('valueJson: $valueJson, ')
          ..write('at: $at, ')
          ..write('changedBy: $changedBy')
          ..write(')'))
        .toString();
  }
}

class $HouseRecordsTable extends HouseRecords
    with TableInfo<$HouseRecordsTable, HouseRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HouseRecordsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  @override
  List<GeneratedColumn> get $columns => [id, name, position];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'houses';
  @override
  VerificationContext validateIntegrity(
    Insertable<HouseRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  HouseRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HouseRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
    );
  }

  @override
  $HouseRecordsTable createAlias(String alias) {
    return $HouseRecordsTable(attachedDatabase, alias);
  }
}

class HouseRow extends DataClass implements Insertable<HouseRow> {
  final String id;
  final String name;
  final int position;
  const HouseRow({
    required this.id,
    required this.name,
    required this.position,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['position'] = Variable<int>(position);
    return map;
  }

  HouseRecordsCompanion toCompanion(bool nullToAbsent) {
    return HouseRecordsCompanion(
      id: Value(id),
      name: Value(name),
      position: Value(position),
    );
  }

  factory HouseRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HouseRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      position: serializer.fromJson<int>(json['position']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'position': serializer.toJson<int>(position),
    };
  }

  HouseRow copyWith({String? id, String? name, int? position}) => HouseRow(
    id: id ?? this.id,
    name: name ?? this.name,
    position: position ?? this.position,
  );
  HouseRow copyWithCompanion(HouseRecordsCompanion data) {
    return HouseRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      position: data.position.present ? data.position.value : this.position,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HouseRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('position: $position')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, position);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HouseRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.position == this.position);
}

class HouseRecordsCompanion extends UpdateCompanion<HouseRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<int> position;
  final Value<int> rowid;
  const HouseRecordsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.position = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HouseRecordsCompanion.insert({
    required String id,
    required String name,
    this.position = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name);
  static Insertable<HouseRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<int>? position,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (position != null) 'position': position,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HouseRecordsCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<int>? position,
    Value<int>? rowid,
  }) {
    return HouseRecordsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      position: position ?? this.position,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HouseRecordsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('position: $position, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $HistoryRollupsTable extends HistoryRollups
    with TableInfo<$HistoryRollupsTable, RollupRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HistoryRollupsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _spanMeta = const VerificationMeta('span');
  @override
  late final GeneratedColumn<String> span = GeneratedColumn<String>(
    'span',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startMeta = const VerificationMeta('start');
  @override
  late final GeneratedColumn<DateTime> start = GeneratedColumn<DateTime>(
    'start',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _samplesMeta = const VerificationMeta(
    'samples',
  );
  @override
  late final GeneratedColumn<int> samples = GeneratedColumn<int>(
    'samples',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _numbersMeta = const VerificationMeta(
    'numbers',
  );
  @override
  late final GeneratedColumn<int> numbers = GeneratedColumn<int>(
    'numbers',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _minValueMeta = const VerificationMeta(
    'minValue',
  );
  @override
  late final GeneratedColumn<double> minValue = GeneratedColumn<double>(
    'min_value',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _maxValueMeta = const VerificationMeta(
    'maxValue',
  );
  @override
  late final GeneratedColumn<double> maxValue = GeneratedColumn<double>(
    'max_value',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sumValueMeta = const VerificationMeta(
    'sumValue',
  );
  @override
  late final GeneratedColumn<double> sumValue = GeneratedColumn<double>(
    'sum_value',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lastJsonMeta = const VerificationMeta(
    'lastJson',
  );
  @override
  late final GeneratedColumn<String> lastJson = GeneratedColumn<String>(
    'last_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastAtMeta = const VerificationMeta('lastAt');
  @override
  late final GeneratedColumn<DateTime> lastAt = GeneratedColumn<DateTime>(
    'last_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    deviceId,
    key,
    span,
    start,
    samples,
    numbers,
    minValue,
    maxValue,
    sumValue,
    lastJson,
    lastAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'history_rollups';
  @override
  VerificationContext validateIntegrity(
    Insertable<RollupRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('span')) {
      context.handle(
        _spanMeta,
        span.isAcceptableOrUnknown(data['span']!, _spanMeta),
      );
    } else if (isInserting) {
      context.missing(_spanMeta);
    }
    if (data.containsKey('start')) {
      context.handle(
        _startMeta,
        start.isAcceptableOrUnknown(data['start']!, _startMeta),
      );
    } else if (isInserting) {
      context.missing(_startMeta);
    }
    if (data.containsKey('samples')) {
      context.handle(
        _samplesMeta,
        samples.isAcceptableOrUnknown(data['samples']!, _samplesMeta),
      );
    } else if (isInserting) {
      context.missing(_samplesMeta);
    }
    if (data.containsKey('numbers')) {
      context.handle(
        _numbersMeta,
        numbers.isAcceptableOrUnknown(data['numbers']!, _numbersMeta),
      );
    }
    if (data.containsKey('min_value')) {
      context.handle(
        _minValueMeta,
        minValue.isAcceptableOrUnknown(data['min_value']!, _minValueMeta),
      );
    }
    if (data.containsKey('max_value')) {
      context.handle(
        _maxValueMeta,
        maxValue.isAcceptableOrUnknown(data['max_value']!, _maxValueMeta),
      );
    }
    if (data.containsKey('sum_value')) {
      context.handle(
        _sumValueMeta,
        sumValue.isAcceptableOrUnknown(data['sum_value']!, _sumValueMeta),
      );
    }
    if (data.containsKey('last_json')) {
      context.handle(
        _lastJsonMeta,
        lastJson.isAcceptableOrUnknown(data['last_json']!, _lastJsonMeta),
      );
    } else if (isInserting) {
      context.missing(_lastJsonMeta);
    }
    if (data.containsKey('last_at')) {
      context.handle(
        _lastAtMeta,
        lastAt.isAcceptableOrUnknown(data['last_at']!, _lastAtMeta),
      );
    } else if (isInserting) {
      context.missing(_lastAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {deviceId, key, span, start};
  @override
  RollupRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RollupRow(
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      span: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}span'],
      )!,
      start: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}start'],
      )!,
      samples: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}samples'],
      )!,
      numbers: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}numbers'],
      )!,
      minValue: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}min_value'],
      ),
      maxValue: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}max_value'],
      ),
      sumValue: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}sum_value'],
      ),
      lastJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}last_json'],
      )!,
      lastAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}last_at'],
      )!,
    );
  }

  @override
  $HistoryRollupsTable createAlias(String alias) {
    return $HistoryRollupsTable(attachedDatabase, alias);
  }
}

class RollupRow extends DataClass implements Insertable<RollupRow> {
  final String deviceId;
  final String key;

  /// `hour` or `day`.
  final String span;

  /// When the bucket starts: the hour in UTC, or the local midnight.
  final DateTime start;

  /// How many changes fell in the bucket, and how many of them were
  /// numbers.
  final int samples;
  final int numbers;
  final double? minValue;
  final double? maxValue;
  final double? sumValue;

  /// The newest value in the bucket, and when it came.
  final String lastJson;
  final DateTime lastAt;
  const RollupRow({
    required this.deviceId,
    required this.key,
    required this.span,
    required this.start,
    required this.samples,
    required this.numbers,
    this.minValue,
    this.maxValue,
    this.sumValue,
    required this.lastJson,
    required this.lastAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['device_id'] = Variable<String>(deviceId);
    map['key'] = Variable<String>(key);
    map['span'] = Variable<String>(span);
    map['start'] = Variable<DateTime>(start);
    map['samples'] = Variable<int>(samples);
    map['numbers'] = Variable<int>(numbers);
    if (!nullToAbsent || minValue != null) {
      map['min_value'] = Variable<double>(minValue);
    }
    if (!nullToAbsent || maxValue != null) {
      map['max_value'] = Variable<double>(maxValue);
    }
    if (!nullToAbsent || sumValue != null) {
      map['sum_value'] = Variable<double>(sumValue);
    }
    map['last_json'] = Variable<String>(lastJson);
    map['last_at'] = Variable<DateTime>(lastAt);
    return map;
  }

  HistoryRollupsCompanion toCompanion(bool nullToAbsent) {
    return HistoryRollupsCompanion(
      deviceId: Value(deviceId),
      key: Value(key),
      span: Value(span),
      start: Value(start),
      samples: Value(samples),
      numbers: Value(numbers),
      minValue: minValue == null && nullToAbsent
          ? const Value.absent()
          : Value(minValue),
      maxValue: maxValue == null && nullToAbsent
          ? const Value.absent()
          : Value(maxValue),
      sumValue: sumValue == null && nullToAbsent
          ? const Value.absent()
          : Value(sumValue),
      lastJson: Value(lastJson),
      lastAt: Value(lastAt),
    );
  }

  factory RollupRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RollupRow(
      deviceId: serializer.fromJson<String>(json['deviceId']),
      key: serializer.fromJson<String>(json['key']),
      span: serializer.fromJson<String>(json['span']),
      start: serializer.fromJson<DateTime>(json['start']),
      samples: serializer.fromJson<int>(json['samples']),
      numbers: serializer.fromJson<int>(json['numbers']),
      minValue: serializer.fromJson<double?>(json['minValue']),
      maxValue: serializer.fromJson<double?>(json['maxValue']),
      sumValue: serializer.fromJson<double?>(json['sumValue']),
      lastJson: serializer.fromJson<String>(json['lastJson']),
      lastAt: serializer.fromJson<DateTime>(json['lastAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'deviceId': serializer.toJson<String>(deviceId),
      'key': serializer.toJson<String>(key),
      'span': serializer.toJson<String>(span),
      'start': serializer.toJson<DateTime>(start),
      'samples': serializer.toJson<int>(samples),
      'numbers': serializer.toJson<int>(numbers),
      'minValue': serializer.toJson<double?>(minValue),
      'maxValue': serializer.toJson<double?>(maxValue),
      'sumValue': serializer.toJson<double?>(sumValue),
      'lastJson': serializer.toJson<String>(lastJson),
      'lastAt': serializer.toJson<DateTime>(lastAt),
    };
  }

  RollupRow copyWith({
    String? deviceId,
    String? key,
    String? span,
    DateTime? start,
    int? samples,
    int? numbers,
    Value<double?> minValue = const Value.absent(),
    Value<double?> maxValue = const Value.absent(),
    Value<double?> sumValue = const Value.absent(),
    String? lastJson,
    DateTime? lastAt,
  }) => RollupRow(
    deviceId: deviceId ?? this.deviceId,
    key: key ?? this.key,
    span: span ?? this.span,
    start: start ?? this.start,
    samples: samples ?? this.samples,
    numbers: numbers ?? this.numbers,
    minValue: minValue.present ? minValue.value : this.minValue,
    maxValue: maxValue.present ? maxValue.value : this.maxValue,
    sumValue: sumValue.present ? sumValue.value : this.sumValue,
    lastJson: lastJson ?? this.lastJson,
    lastAt: lastAt ?? this.lastAt,
  );
  RollupRow copyWithCompanion(HistoryRollupsCompanion data) {
    return RollupRow(
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
      key: data.key.present ? data.key.value : this.key,
      span: data.span.present ? data.span.value : this.span,
      start: data.start.present ? data.start.value : this.start,
      samples: data.samples.present ? data.samples.value : this.samples,
      numbers: data.numbers.present ? data.numbers.value : this.numbers,
      minValue: data.minValue.present ? data.minValue.value : this.minValue,
      maxValue: data.maxValue.present ? data.maxValue.value : this.maxValue,
      sumValue: data.sumValue.present ? data.sumValue.value : this.sumValue,
      lastJson: data.lastJson.present ? data.lastJson.value : this.lastJson,
      lastAt: data.lastAt.present ? data.lastAt.value : this.lastAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RollupRow(')
          ..write('deviceId: $deviceId, ')
          ..write('key: $key, ')
          ..write('span: $span, ')
          ..write('start: $start, ')
          ..write('samples: $samples, ')
          ..write('numbers: $numbers, ')
          ..write('minValue: $minValue, ')
          ..write('maxValue: $maxValue, ')
          ..write('sumValue: $sumValue, ')
          ..write('lastJson: $lastJson, ')
          ..write('lastAt: $lastAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    deviceId,
    key,
    span,
    start,
    samples,
    numbers,
    minValue,
    maxValue,
    sumValue,
    lastJson,
    lastAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RollupRow &&
          other.deviceId == this.deviceId &&
          other.key == this.key &&
          other.span == this.span &&
          other.start == this.start &&
          other.samples == this.samples &&
          other.numbers == this.numbers &&
          other.minValue == this.minValue &&
          other.maxValue == this.maxValue &&
          other.sumValue == this.sumValue &&
          other.lastJson == this.lastJson &&
          other.lastAt == this.lastAt);
}

class HistoryRollupsCompanion extends UpdateCompanion<RollupRow> {
  final Value<String> deviceId;
  final Value<String> key;
  final Value<String> span;
  final Value<DateTime> start;
  final Value<int> samples;
  final Value<int> numbers;
  final Value<double?> minValue;
  final Value<double?> maxValue;
  final Value<double?> sumValue;
  final Value<String> lastJson;
  final Value<DateTime> lastAt;
  final Value<int> rowid;
  const HistoryRollupsCompanion({
    this.deviceId = const Value.absent(),
    this.key = const Value.absent(),
    this.span = const Value.absent(),
    this.start = const Value.absent(),
    this.samples = const Value.absent(),
    this.numbers = const Value.absent(),
    this.minValue = const Value.absent(),
    this.maxValue = const Value.absent(),
    this.sumValue = const Value.absent(),
    this.lastJson = const Value.absent(),
    this.lastAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HistoryRollupsCompanion.insert({
    required String deviceId,
    required String key,
    required String span,
    required DateTime start,
    required int samples,
    this.numbers = const Value.absent(),
    this.minValue = const Value.absent(),
    this.maxValue = const Value.absent(),
    this.sumValue = const Value.absent(),
    required String lastJson,
    required DateTime lastAt,
    this.rowid = const Value.absent(),
  }) : deviceId = Value(deviceId),
       key = Value(key),
       span = Value(span),
       start = Value(start),
       samples = Value(samples),
       lastJson = Value(lastJson),
       lastAt = Value(lastAt);
  static Insertable<RollupRow> custom({
    Expression<String>? deviceId,
    Expression<String>? key,
    Expression<String>? span,
    Expression<DateTime>? start,
    Expression<int>? samples,
    Expression<int>? numbers,
    Expression<double>? minValue,
    Expression<double>? maxValue,
    Expression<double>? sumValue,
    Expression<String>? lastJson,
    Expression<DateTime>? lastAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (deviceId != null) 'device_id': deviceId,
      if (key != null) 'key': key,
      if (span != null) 'span': span,
      if (start != null) 'start': start,
      if (samples != null) 'samples': samples,
      if (numbers != null) 'numbers': numbers,
      if (minValue != null) 'min_value': minValue,
      if (maxValue != null) 'max_value': maxValue,
      if (sumValue != null) 'sum_value': sumValue,
      if (lastJson != null) 'last_json': lastJson,
      if (lastAt != null) 'last_at': lastAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HistoryRollupsCompanion copyWith({
    Value<String>? deviceId,
    Value<String>? key,
    Value<String>? span,
    Value<DateTime>? start,
    Value<int>? samples,
    Value<int>? numbers,
    Value<double?>? minValue,
    Value<double?>? maxValue,
    Value<double?>? sumValue,
    Value<String>? lastJson,
    Value<DateTime>? lastAt,
    Value<int>? rowid,
  }) {
    return HistoryRollupsCompanion(
      deviceId: deviceId ?? this.deviceId,
      key: key ?? this.key,
      span: span ?? this.span,
      start: start ?? this.start,
      samples: samples ?? this.samples,
      numbers: numbers ?? this.numbers,
      minValue: minValue ?? this.minValue,
      maxValue: maxValue ?? this.maxValue,
      sumValue: sumValue ?? this.sumValue,
      lastJson: lastJson ?? this.lastJson,
      lastAt: lastAt ?? this.lastAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (span.present) {
      map['span'] = Variable<String>(span.value);
    }
    if (start.present) {
      map['start'] = Variable<DateTime>(start.value);
    }
    if (samples.present) {
      map['samples'] = Variable<int>(samples.value);
    }
    if (numbers.present) {
      map['numbers'] = Variable<int>(numbers.value);
    }
    if (minValue.present) {
      map['min_value'] = Variable<double>(minValue.value);
    }
    if (maxValue.present) {
      map['max_value'] = Variable<double>(maxValue.value);
    }
    if (sumValue.present) {
      map['sum_value'] = Variable<double>(sumValue.value);
    }
    if (lastJson.present) {
      map['last_json'] = Variable<String>(lastJson.value);
    }
    if (lastAt.present) {
      map['last_at'] = Variable<DateTime>(lastAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HistoryRollupsCompanion(')
          ..write('deviceId: $deviceId, ')
          ..write('key: $key, ')
          ..write('span: $span, ')
          ..write('start: $start, ')
          ..write('samples: $samples, ')
          ..write('numbers: $numbers, ')
          ..write('minValue: $minValue, ')
          ..write('maxValue: $maxValue, ')
          ..write('sumValue: $sumValue, ')
          ..write('lastJson: $lastJson, ')
          ..write('lastAt: $lastAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$OmniDatabase extends GeneratedDatabase {
  _$OmniDatabase(QueryExecutor e) : super(e);
  $OmniDatabaseManager get managers => $OmniDatabaseManager(this);
  late final $DriverManifestsTable driverManifests = $DriverManifestsTable(
    this,
  );
  late final $DevicesTable devices = $DevicesTable(this);
  late final $FlowsTable flows = $FlowsTable(this);
  late final $ZonesTable zones = $ZonesTable(this);
  late final $GlobalVariablesTable globalVariables = $GlobalVariablesTable(
    this,
  );
  late final $ExecutionLogTable executionLog = $ExecutionLogTable(this);
  late final $BoardDescribesTable boardDescribes = $BoardDescribesTable(this);
  late final $RoomsTable rooms = $RoomsTable(this);
  late final $DeviceHistoryTable deviceHistory = $DeviceHistoryTable(this);
  late final $HouseRecordsTable houseRecords = $HouseRecordsTable(this);
  late final $HistoryRollupsTable historyRollups = $HistoryRollupsTable(this);
  late final Index deviceHistoryDevice = Index(
    'device_history_device',
    'CREATE INDEX device_history_device ON device_history (device_id, id)',
  );
  late final Index historyRollupsSpanStart = Index(
    'history_rollups_span_start',
    'CREATE INDEX history_rollups_span_start ON history_rollups (span, start)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    driverManifests,
    devices,
    flows,
    zones,
    globalVariables,
    executionLog,
    boardDescribes,
    rooms,
    deviceHistory,
    houseRecords,
    historyRollups,
    deviceHistoryDevice,
    historyRollupsSpanStart,
  ];
}

typedef $$DriverManifestsTableCreateCompanionBuilder =
    DriverManifestsCompanion Function({
      required String id,
      required String manifestJson,
      required DateTime updatedAt,
      Value<bool> byAgent,
      Value<int> rowid,
    });
typedef $$DriverManifestsTableUpdateCompanionBuilder =
    DriverManifestsCompanion Function({
      Value<String> id,
      Value<String> manifestJson,
      Value<DateTime> updatedAt,
      Value<bool> byAgent,
      Value<int> rowid,
    });

class $$DriverManifestsTableFilterComposer
    extends Composer<_$OmniDatabase, $DriverManifestsTable> {
  $$DriverManifestsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get manifestJson => $composableBuilder(
    column: $table.manifestJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get byAgent => $composableBuilder(
    column: $table.byAgent,
    builder: (column) => ColumnFilters(column),
  );
}

class $$DriverManifestsTableOrderingComposer
    extends Composer<_$OmniDatabase, $DriverManifestsTable> {
  $$DriverManifestsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get manifestJson => $composableBuilder(
    column: $table.manifestJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get byAgent => $composableBuilder(
    column: $table.byAgent,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$DriverManifestsTableAnnotationComposer
    extends Composer<_$OmniDatabase, $DriverManifestsTable> {
  $$DriverManifestsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get manifestJson => $composableBuilder(
    column: $table.manifestJson,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<bool> get byAgent =>
      $composableBuilder(column: $table.byAgent, builder: (column) => column);
}

class $$DriverManifestsTableTableManager
    extends
        RootTableManager<
          _$OmniDatabase,
          $DriverManifestsTable,
          ManifestRow,
          $$DriverManifestsTableFilterComposer,
          $$DriverManifestsTableOrderingComposer,
          $$DriverManifestsTableAnnotationComposer,
          $$DriverManifestsTableCreateCompanionBuilder,
          $$DriverManifestsTableUpdateCompanionBuilder,
          (
            ManifestRow,
            BaseReferences<_$OmniDatabase, $DriverManifestsTable, ManifestRow>,
          ),
          ManifestRow,
          PrefetchHooks Function()
        > {
  $$DriverManifestsTableTableManager(
    _$OmniDatabase db,
    $DriverManifestsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$DriverManifestsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$DriverManifestsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DriverManifestsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> manifestJson = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<bool> byAgent = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DriverManifestsCompanion(
                id: id,
                manifestJson: manifestJson,
                updatedAt: updatedAt,
                byAgent: byAgent,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String manifestJson,
                required DateTime updatedAt,
                Value<bool> byAgent = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DriverManifestsCompanion.insert(
                id: id,
                manifestJson: manifestJson,
                updatedAt: updatedAt,
                byAgent: byAgent,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$DriverManifestsTable, ManifestRow>(table),
                  BaseReferences<
                    _$OmniDatabase,
                    $DriverManifestsTable,
                    ManifestRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$DriverManifestsTableProcessedTableManager =
    ProcessedTableManager<
      _$OmniDatabase,
      $DriverManifestsTable,
      ManifestRow,
      $$DriverManifestsTableFilterComposer,
      $$DriverManifestsTableOrderingComposer,
      $$DriverManifestsTableAnnotationComposer,
      $$DriverManifestsTableCreateCompanionBuilder,
      $$DriverManifestsTableUpdateCompanionBuilder,
      (
        ManifestRow,
        BaseReferences<_$OmniDatabase, $DriverManifestsTable, ManifestRow>,
      ),
      ManifestRow,
      PrefetchHooks Function()
    >;
typedef $$DevicesTableCreateCompanionBuilder = DevicesCompanion Function({
  required String id,
  required String name,
  required String driverId,
  required String host,
  Value<int?> port,
  Value<String?> room,
  Value<String?> stableId,
  Value<String> settingsJson,
  Value<String> stateJson,
  Value<DateTime?> lastSeen,
  Value<bool> favourite,
  Value<int?> position,
  Value<String?> house,
  Value<int> rowid,
});
typedef $$DevicesTableUpdateCompanionBuilder = DevicesCompanion Function({
  Value<String> id,
  Value<String> name,
  Value<String> driverId,
  Value<String> host,
  Value<int?> port,
  Value<String?> room,
  Value<String?> stableId,
  Value<String> settingsJson,
  Value<String> stateJson,
  Value<DateTime?> lastSeen,
  Value<bool> favourite,
  Value<int?> position,
  Value<String?> house,
  Value<int> rowid,
});

class $$DevicesTableFilterComposer
    extends Composer<_$OmniDatabase, $DevicesTable> {
  $$DevicesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get driverId => $composableBuilder(
    column: $table.driverId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get host => $composableBuilder(
    column: $table.host,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get port => $composableBuilder(
    column: $table.port,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get room => $composableBuilder(
    column: $table.room,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get stableId => $composableBuilder(
    column: $table.stableId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get settingsJson => $composableBuilder(
    column: $table.settingsJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get stateJson => $composableBuilder(
    column: $table.stateJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get lastSeen => $composableBuilder(
    column: $table.lastSeen,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get favourite => $composableBuilder(
    column: $table.favourite,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get house => $composableBuilder(
    column: $table.house,
    builder: (column) => ColumnFilters(column),
  );
}

class $$DevicesTableOrderingComposer
    extends Composer<_$OmniDatabase, $DevicesTable> {
  $$DevicesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get driverId => $composableBuilder(
    column: $table.driverId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get host => $composableBuilder(
    column: $table.host,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get port => $composableBuilder(
    column: $table.port,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get room => $composableBuilder(
    column: $table.room,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get stableId => $composableBuilder(
    column: $table.stableId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get settingsJson => $composableBuilder(
    column: $table.settingsJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get stateJson => $composableBuilder(
    column: $table.stateJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get lastSeen => $composableBuilder(
    column: $table.lastSeen,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get favourite => $composableBuilder(
    column: $table.favourite,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get house => $composableBuilder(
    column: $table.house,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$DevicesTableAnnotationComposer
    extends Composer<_$OmniDatabase, $DevicesTable> {
  $$DevicesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get driverId =>
      $composableBuilder(column: $table.driverId, builder: (column) => column);

  GeneratedColumn<String> get host =>
      $composableBuilder(column: $table.host, builder: (column) => column);

  GeneratedColumn<int> get port =>
      $composableBuilder(column: $table.port, builder: (column) => column);

  GeneratedColumn<String> get room =>
      $composableBuilder(column: $table.room, builder: (column) => column);

  GeneratedColumn<String> get stableId =>
      $composableBuilder(column: $table.stableId, builder: (column) => column);

  GeneratedColumn<String> get settingsJson => $composableBuilder(
    column: $table.settingsJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get stateJson =>
      $composableBuilder(column: $table.stateJson, builder: (column) => column);

  GeneratedColumn<DateTime> get lastSeen =>
      $composableBuilder(column: $table.lastSeen, builder: (column) => column);

  GeneratedColumn<bool> get favourite =>
      $composableBuilder(column: $table.favourite, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<String> get house =>
      $composableBuilder(column: $table.house, builder: (column) => column);
}

class $$DevicesTableTableManager
    extends
        RootTableManager<
          _$OmniDatabase,
          $DevicesTable,
          DeviceRow,
          $$DevicesTableFilterComposer,
          $$DevicesTableOrderingComposer,
          $$DevicesTableAnnotationComposer,
          $$DevicesTableCreateCompanionBuilder,
          $$DevicesTableUpdateCompanionBuilder,
          (DeviceRow, BaseReferences<_$OmniDatabase, $DevicesTable, DeviceRow>),
          DeviceRow,
          PrefetchHooks Function()
        > {
  $$DevicesTableTableManager(_$OmniDatabase db, $DevicesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$DevicesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$DevicesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DevicesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> driverId = const Value.absent(),
                Value<String> host = const Value.absent(),
                Value<int?> port = const Value.absent(),
                Value<String?> room = const Value.absent(),
                Value<String?> stableId = const Value.absent(),
                Value<String> settingsJson = const Value.absent(),
                Value<String> stateJson = const Value.absent(),
                Value<DateTime?> lastSeen = const Value.absent(),
                Value<bool> favourite = const Value.absent(),
                Value<int?> position = const Value.absent(),
                Value<String?> house = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DevicesCompanion(
                id: id,
                name: name,
                driverId: driverId,
                host: host,
                port: port,
                room: room,
                stableId: stableId,
                settingsJson: settingsJson,
                stateJson: stateJson,
                lastSeen: lastSeen,
                favourite: favourite,
                position: position,
                house: house,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                required String driverId,
                required String host,
                Value<int?> port = const Value.absent(),
                Value<String?> room = const Value.absent(),
                Value<String?> stableId = const Value.absent(),
                Value<String> settingsJson = const Value.absent(),
                Value<String> stateJson = const Value.absent(),
                Value<DateTime?> lastSeen = const Value.absent(),
                Value<bool> favourite = const Value.absent(),
                Value<int?> position = const Value.absent(),
                Value<String?> house = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DevicesCompanion.insert(
                id: id,
                name: name,
                driverId: driverId,
                host: host,
                port: port,
                room: room,
                stableId: stableId,
                settingsJson: settingsJson,
                stateJson: stateJson,
                lastSeen: lastSeen,
                favourite: favourite,
                position: position,
                house: house,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$DevicesTable, DeviceRow>(table),
                  BaseReferences<_$OmniDatabase, $DevicesTable, DeviceRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$DevicesTableProcessedTableManager =
    ProcessedTableManager<
      _$OmniDatabase,
      $DevicesTable,
      DeviceRow,
      $$DevicesTableFilterComposer,
      $$DevicesTableOrderingComposer,
      $$DevicesTableAnnotationComposer,
      $$DevicesTableCreateCompanionBuilder,
      $$DevicesTableUpdateCompanionBuilder,
      (DeviceRow, BaseReferences<_$OmniDatabase, $DevicesTable, DeviceRow>),
      DeviceRow,
      PrefetchHooks Function()
    >;
typedef $$FlowsTableCreateCompanionBuilder = FlowsCompanion Function({
  required String id,
  required String flowJson,
  Value<bool> enabled,
  Value<bool> approved,
  Value<bool> trusted,
  Value<String> source,
  Value<String?> specJson,
  required DateTime updatedAt,
  Value<String?> house,
  Value<int> rowid,
});
typedef $$FlowsTableUpdateCompanionBuilder = FlowsCompanion Function({
  Value<String> id,
  Value<String> flowJson,
  Value<bool> enabled,
  Value<bool> approved,
  Value<bool> trusted,
  Value<String> source,
  Value<String?> specJson,
  Value<DateTime> updatedAt,
  Value<String?> house,
  Value<int> rowid,
});

class $$FlowsTableFilterComposer extends Composer<_$OmniDatabase, $FlowsTable> {
  $$FlowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get flowJson => $composableBuilder(
    column: $table.flowJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get enabled => $composableBuilder(
    column: $table.enabled,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get approved => $composableBuilder(
    column: $table.approved,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get trusted => $composableBuilder(
    column: $table.trusted,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get specJson => $composableBuilder(
    column: $table.specJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get house => $composableBuilder(
    column: $table.house,
    builder: (column) => ColumnFilters(column),
  );
}

class $$FlowsTableOrderingComposer
    extends Composer<_$OmniDatabase, $FlowsTable> {
  $$FlowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get flowJson => $composableBuilder(
    column: $table.flowJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get enabled => $composableBuilder(
    column: $table.enabled,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get approved => $composableBuilder(
    column: $table.approved,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get trusted => $composableBuilder(
    column: $table.trusted,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get specJson => $composableBuilder(
    column: $table.specJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get house => $composableBuilder(
    column: $table.house,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$FlowsTableAnnotationComposer
    extends Composer<_$OmniDatabase, $FlowsTable> {
  $$FlowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get flowJson =>
      $composableBuilder(column: $table.flowJson, builder: (column) => column);

  GeneratedColumn<bool> get enabled =>
      $composableBuilder(column: $table.enabled, builder: (column) => column);

  GeneratedColumn<bool> get approved =>
      $composableBuilder(column: $table.approved, builder: (column) => column);

  GeneratedColumn<bool> get trusted =>
      $composableBuilder(column: $table.trusted, builder: (column) => column);

  GeneratedColumn<String> get source =>
      $composableBuilder(column: $table.source, builder: (column) => column);

  GeneratedColumn<String> get specJson =>
      $composableBuilder(column: $table.specJson, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get house =>
      $composableBuilder(column: $table.house, builder: (column) => column);
}

class $$FlowsTableTableManager
    extends
        RootTableManager<
          _$OmniDatabase,
          $FlowsTable,
          FlowRow,
          $$FlowsTableFilterComposer,
          $$FlowsTableOrderingComposer,
          $$FlowsTableAnnotationComposer,
          $$FlowsTableCreateCompanionBuilder,
          $$FlowsTableUpdateCompanionBuilder,
          (FlowRow, BaseReferences<_$OmniDatabase, $FlowsTable, FlowRow>),
          FlowRow,
          PrefetchHooks Function()
        > {
  $$FlowsTableTableManager(_$OmniDatabase db, $FlowsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$FlowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$FlowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$FlowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> flowJson = const Value.absent(),
                Value<bool> enabled = const Value.absent(),
                Value<bool> approved = const Value.absent(),
                Value<bool> trusted = const Value.absent(),
                Value<String> source = const Value.absent(),
                Value<String?> specJson = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String?> house = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => FlowsCompanion(
                id: id,
                flowJson: flowJson,
                enabled: enabled,
                approved: approved,
                trusted: trusted,
                source: source,
                specJson: specJson,
                updatedAt: updatedAt,
                house: house,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String flowJson,
                Value<bool> enabled = const Value.absent(),
                Value<bool> approved = const Value.absent(),
                Value<bool> trusted = const Value.absent(),
                Value<String> source = const Value.absent(),
                Value<String?> specJson = const Value.absent(),
                required DateTime updatedAt,
                Value<String?> house = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => FlowsCompanion.insert(
                id: id,
                flowJson: flowJson,
                enabled: enabled,
                approved: approved,
                trusted: trusted,
                source: source,
                specJson: specJson,
                updatedAt: updatedAt,
                house: house,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$FlowsTable, FlowRow>(table),
                  BaseReferences<_$OmniDatabase, $FlowsTable, FlowRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$FlowsTableProcessedTableManager =
    ProcessedTableManager<
      _$OmniDatabase,
      $FlowsTable,
      FlowRow,
      $$FlowsTableFilterComposer,
      $$FlowsTableOrderingComposer,
      $$FlowsTableAnnotationComposer,
      $$FlowsTableCreateCompanionBuilder,
      $$FlowsTableUpdateCompanionBuilder,
      (FlowRow, BaseReferences<_$OmniDatabase, $FlowsTable, FlowRow>),
      FlowRow,
      PrefetchHooks Function()
    >;
typedef $$ZonesTableCreateCompanionBuilder = ZonesCompanion Function({
  required String id,
  required String zoneJson,
  Value<int> rowid,
});
typedef $$ZonesTableUpdateCompanionBuilder = ZonesCompanion Function({
  Value<String> id,
  Value<String> zoneJson,
  Value<int> rowid,
});

class $$ZonesTableFilterComposer extends Composer<_$OmniDatabase, $ZonesTable> {
  $$ZonesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get zoneJson => $composableBuilder(
    column: $table.zoneJson,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ZonesTableOrderingComposer
    extends Composer<_$OmniDatabase, $ZonesTable> {
  $$ZonesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get zoneJson => $composableBuilder(
    column: $table.zoneJson,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ZonesTableAnnotationComposer
    extends Composer<_$OmniDatabase, $ZonesTable> {
  $$ZonesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get zoneJson =>
      $composableBuilder(column: $table.zoneJson, builder: (column) => column);
}

class $$ZonesTableTableManager
    extends
        RootTableManager<
          _$OmniDatabase,
          $ZonesTable,
          ZoneRow,
          $$ZonesTableFilterComposer,
          $$ZonesTableOrderingComposer,
          $$ZonesTableAnnotationComposer,
          $$ZonesTableCreateCompanionBuilder,
          $$ZonesTableUpdateCompanionBuilder,
          (ZoneRow, BaseReferences<_$OmniDatabase, $ZonesTable, ZoneRow>),
          ZoneRow,
          PrefetchHooks Function()
        > {
  $$ZonesTableTableManager(_$OmniDatabase db, $ZonesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ZonesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ZonesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ZonesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> zoneJson = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) => ZonesCompanion(id: id, zoneJson: zoneJson, rowid: rowid),
          createCompanionCallback: ({
            required String id,
            required String zoneJson,
            Value<int> rowid = const Value.absent(),
          }) => ZonesCompanion.insert(id: id, zoneJson: zoneJson, rowid: rowid),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ZonesTable, ZoneRow>(table),
                  BaseReferences<_$OmniDatabase, $ZonesTable, ZoneRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ZonesTableProcessedTableManager =
    ProcessedTableManager<
      _$OmniDatabase,
      $ZonesTable,
      ZoneRow,
      $$ZonesTableFilterComposer,
      $$ZonesTableOrderingComposer,
      $$ZonesTableAnnotationComposer,
      $$ZonesTableCreateCompanionBuilder,
      $$ZonesTableUpdateCompanionBuilder,
      (ZoneRow, BaseReferences<_$OmniDatabase, $ZonesTable, ZoneRow>),
      ZoneRow,
      PrefetchHooks Function()
    >;
typedef $$GlobalVariablesTableCreateCompanionBuilder =
    GlobalVariablesCompanion Function({
      required String name,
      required String valueJson,
      required DateTime updatedAt,
      Value<String?> house,
      Value<int> rowid,
    });
typedef $$GlobalVariablesTableUpdateCompanionBuilder =
    GlobalVariablesCompanion Function({
      Value<String> name,
      Value<String> valueJson,
      Value<DateTime> updatedAt,
      Value<String?> house,
      Value<int> rowid,
    });

class $$GlobalVariablesTableFilterComposer
    extends Composer<_$OmniDatabase, $GlobalVariablesTable> {
  $$GlobalVariablesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get valueJson => $composableBuilder(
    column: $table.valueJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get house => $composableBuilder(
    column: $table.house,
    builder: (column) => ColumnFilters(column),
  );
}

class $$GlobalVariablesTableOrderingComposer
    extends Composer<_$OmniDatabase, $GlobalVariablesTable> {
  $$GlobalVariablesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get valueJson => $composableBuilder(
    column: $table.valueJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get house => $composableBuilder(
    column: $table.house,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$GlobalVariablesTableAnnotationComposer
    extends Composer<_$OmniDatabase, $GlobalVariablesTable> {
  $$GlobalVariablesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get valueJson =>
      $composableBuilder(column: $table.valueJson, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get house =>
      $composableBuilder(column: $table.house, builder: (column) => column);
}

class $$GlobalVariablesTableTableManager
    extends
        RootTableManager<
          _$OmniDatabase,
          $GlobalVariablesTable,
          GlobalRow,
          $$GlobalVariablesTableFilterComposer,
          $$GlobalVariablesTableOrderingComposer,
          $$GlobalVariablesTableAnnotationComposer,
          $$GlobalVariablesTableCreateCompanionBuilder,
          $$GlobalVariablesTableUpdateCompanionBuilder,
          (
            GlobalRow,
            BaseReferences<_$OmniDatabase, $GlobalVariablesTable, GlobalRow>,
          ),
          GlobalRow,
          PrefetchHooks Function()
        > {
  $$GlobalVariablesTableTableManager(
    _$OmniDatabase db,
    $GlobalVariablesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$GlobalVariablesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$GlobalVariablesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$GlobalVariablesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> name = const Value.absent(),
                Value<String> valueJson = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String?> house = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => GlobalVariablesCompanion(
                name: name,
                valueJson: valueJson,
                updatedAt: updatedAt,
                house: house,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String name,
                required String valueJson,
                required DateTime updatedAt,
                Value<String?> house = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => GlobalVariablesCompanion.insert(
                name: name,
                valueJson: valueJson,
                updatedAt: updatedAt,
                house: house,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$GlobalVariablesTable, GlobalRow>(table),
                  BaseReferences<
                    _$OmniDatabase,
                    $GlobalVariablesTable,
                    GlobalRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$GlobalVariablesTableProcessedTableManager =
    ProcessedTableManager<
      _$OmniDatabase,
      $GlobalVariablesTable,
      GlobalRow,
      $$GlobalVariablesTableFilterComposer,
      $$GlobalVariablesTableOrderingComposer,
      $$GlobalVariablesTableAnnotationComposer,
      $$GlobalVariablesTableCreateCompanionBuilder,
      $$GlobalVariablesTableUpdateCompanionBuilder,
      (
        GlobalRow,
        BaseReferences<_$OmniDatabase, $GlobalVariablesTable, GlobalRow>,
      ),
      GlobalRow,
      PrefetchHooks Function()
    >;
typedef $$ExecutionLogTableCreateCompanionBuilder =
    ExecutionLogCompanion Function({
      Value<int> id,
      required String runId,
      required String flowId,
      required String outcome,
      required DateTime startedAt,
      required String traceJson,
    });
typedef $$ExecutionLogTableUpdateCompanionBuilder =
    ExecutionLogCompanion Function({
      Value<int> id,
      Value<String> runId,
      Value<String> flowId,
      Value<String> outcome,
      Value<DateTime> startedAt,
      Value<String> traceJson,
    });

class $$ExecutionLogTableFilterComposer
    extends Composer<_$OmniDatabase, $ExecutionLogTable> {
  $$ExecutionLogTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get runId => $composableBuilder(
    column: $table.runId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get flowId => $composableBuilder(
    column: $table.flowId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get outcome => $composableBuilder(
    column: $table.outcome,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get traceJson => $composableBuilder(
    column: $table.traceJson,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ExecutionLogTableOrderingComposer
    extends Composer<_$OmniDatabase, $ExecutionLogTable> {
  $$ExecutionLogTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get runId => $composableBuilder(
    column: $table.runId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get flowId => $composableBuilder(
    column: $table.flowId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get outcome => $composableBuilder(
    column: $table.outcome,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get traceJson => $composableBuilder(
    column: $table.traceJson,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ExecutionLogTableAnnotationComposer
    extends Composer<_$OmniDatabase, $ExecutionLogTable> {
  $$ExecutionLogTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get runId =>
      $composableBuilder(column: $table.runId, builder: (column) => column);

  GeneratedColumn<String> get flowId =>
      $composableBuilder(column: $table.flowId, builder: (column) => column);

  GeneratedColumn<String> get outcome =>
      $composableBuilder(column: $table.outcome, builder: (column) => column);

  GeneratedColumn<DateTime> get startedAt =>
      $composableBuilder(column: $table.startedAt, builder: (column) => column);

  GeneratedColumn<String> get traceJson =>
      $composableBuilder(column: $table.traceJson, builder: (column) => column);
}

class $$ExecutionLogTableTableManager
    extends
        RootTableManager<
          _$OmniDatabase,
          $ExecutionLogTable,
          LogRow,
          $$ExecutionLogTableFilterComposer,
          $$ExecutionLogTableOrderingComposer,
          $$ExecutionLogTableAnnotationComposer,
          $$ExecutionLogTableCreateCompanionBuilder,
          $$ExecutionLogTableUpdateCompanionBuilder,
          (LogRow, BaseReferences<_$OmniDatabase, $ExecutionLogTable, LogRow>),
          LogRow,
          PrefetchHooks Function()
        > {
  $$ExecutionLogTableTableManager(_$OmniDatabase db, $ExecutionLogTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ExecutionLogTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ExecutionLogTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ExecutionLogTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> runId = const Value.absent(),
                Value<String> flowId = const Value.absent(),
                Value<String> outcome = const Value.absent(),
                Value<DateTime> startedAt = const Value.absent(),
                Value<String> traceJson = const Value.absent(),
              }) => ExecutionLogCompanion(
                id: id,
                runId: runId,
                flowId: flowId,
                outcome: outcome,
                startedAt: startedAt,
                traceJson: traceJson,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String runId,
                required String flowId,
                required String outcome,
                required DateTime startedAt,
                required String traceJson,
              }) => ExecutionLogCompanion.insert(
                id: id,
                runId: runId,
                flowId: flowId,
                outcome: outcome,
                startedAt: startedAt,
                traceJson: traceJson,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ExecutionLogTable, LogRow>(table),
                  BaseReferences<_$OmniDatabase, $ExecutionLogTable, LogRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ExecutionLogTableProcessedTableManager =
    ProcessedTableManager<
      _$OmniDatabase,
      $ExecutionLogTable,
      LogRow,
      $$ExecutionLogTableFilterComposer,
      $$ExecutionLogTableOrderingComposer,
      $$ExecutionLogTableAnnotationComposer,
      $$ExecutionLogTableCreateCompanionBuilder,
      $$ExecutionLogTableUpdateCompanionBuilder,
      (LogRow, BaseReferences<_$OmniDatabase, $ExecutionLogTable, LogRow>),
      LogRow,
      PrefetchHooks Function()
    >;
typedef $$BoardDescribesTableCreateCompanionBuilder =
    BoardDescribesCompanion Function({
      required String deviceId,
      required String describeJson,
      required DateTime seenAt,
      Value<int> rowid,
    });
typedef $$BoardDescribesTableUpdateCompanionBuilder =
    BoardDescribesCompanion Function({
      Value<String> deviceId,
      Value<String> describeJson,
      Value<DateTime> seenAt,
      Value<int> rowid,
    });

class $$BoardDescribesTableFilterComposer
    extends Composer<_$OmniDatabase, $BoardDescribesTable> {
  $$BoardDescribesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get describeJson => $composableBuilder(
    column: $table.describeJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get seenAt => $composableBuilder(
    column: $table.seenAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$BoardDescribesTableOrderingComposer
    extends Composer<_$OmniDatabase, $BoardDescribesTable> {
  $$BoardDescribesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get describeJson => $composableBuilder(
    column: $table.describeJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get seenAt => $composableBuilder(
    column: $table.seenAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$BoardDescribesTableAnnotationComposer
    extends Composer<_$OmniDatabase, $BoardDescribesTable> {
  $$BoardDescribesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);

  GeneratedColumn<String> get describeJson => $composableBuilder(
    column: $table.describeJson,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get seenAt =>
      $composableBuilder(column: $table.seenAt, builder: (column) => column);
}

class $$BoardDescribesTableTableManager
    extends
        RootTableManager<
          _$OmniDatabase,
          $BoardDescribesTable,
          BoardDescribeRow,
          $$BoardDescribesTableFilterComposer,
          $$BoardDescribesTableOrderingComposer,
          $$BoardDescribesTableAnnotationComposer,
          $$BoardDescribesTableCreateCompanionBuilder,
          $$BoardDescribesTableUpdateCompanionBuilder,
          (
            BoardDescribeRow,
            BaseReferences<
              _$OmniDatabase,
              $BoardDescribesTable,
              BoardDescribeRow
            >,
          ),
          BoardDescribeRow,
          PrefetchHooks Function()
        > {
  $$BoardDescribesTableTableManager(
    _$OmniDatabase db,
    $BoardDescribesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$BoardDescribesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$BoardDescribesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$BoardDescribesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> deviceId = const Value.absent(),
                Value<String> describeJson = const Value.absent(),
                Value<DateTime> seenAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => BoardDescribesCompanion(
                deviceId: deviceId,
                describeJson: describeJson,
                seenAt: seenAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String deviceId,
                required String describeJson,
                required DateTime seenAt,
                Value<int> rowid = const Value.absent(),
              }) => BoardDescribesCompanion.insert(
                deviceId: deviceId,
                describeJson: describeJson,
                seenAt: seenAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$BoardDescribesTable, BoardDescribeRow>(table),
                  BaseReferences<
                    _$OmniDatabase,
                    $BoardDescribesTable,
                    BoardDescribeRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$BoardDescribesTableProcessedTableManager =
    ProcessedTableManager<
      _$OmniDatabase,
      $BoardDescribesTable,
      BoardDescribeRow,
      $$BoardDescribesTableFilterComposer,
      $$BoardDescribesTableOrderingComposer,
      $$BoardDescribesTableAnnotationComposer,
      $$BoardDescribesTableCreateCompanionBuilder,
      $$BoardDescribesTableUpdateCompanionBuilder,
      (
        BoardDescribeRow,
        BaseReferences<_$OmniDatabase, $BoardDescribesTable, BoardDescribeRow>,
      ),
      BoardDescribeRow,
      PrefetchHooks Function()
    >;
typedef $$RoomsTableCreateCompanionBuilder = RoomsCompanion Function({
  required String id,
  required String name,
  Value<int> position,
  Value<String?> house,
  Value<int> rowid,
});
typedef $$RoomsTableUpdateCompanionBuilder = RoomsCompanion Function({
  Value<String> id,
  Value<String> name,
  Value<int> position,
  Value<String?> house,
  Value<int> rowid,
});

class $$RoomsTableFilterComposer extends Composer<_$OmniDatabase, $RoomsTable> {
  $$RoomsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get house => $composableBuilder(
    column: $table.house,
    builder: (column) => ColumnFilters(column),
  );
}

class $$RoomsTableOrderingComposer
    extends Composer<_$OmniDatabase, $RoomsTable> {
  $$RoomsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get house => $composableBuilder(
    column: $table.house,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$RoomsTableAnnotationComposer
    extends Composer<_$OmniDatabase, $RoomsTable> {
  $$RoomsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<String> get house =>
      $composableBuilder(column: $table.house, builder: (column) => column);
}

class $$RoomsTableTableManager
    extends
        RootTableManager<
          _$OmniDatabase,
          $RoomsTable,
          RoomRow,
          $$RoomsTableFilterComposer,
          $$RoomsTableOrderingComposer,
          $$RoomsTableAnnotationComposer,
          $$RoomsTableCreateCompanionBuilder,
          $$RoomsTableUpdateCompanionBuilder,
          (RoomRow, BaseReferences<_$OmniDatabase, $RoomsTable, RoomRow>),
          RoomRow,
          PrefetchHooks Function()
        > {
  $$RoomsTableTableManager(_$OmniDatabase db, $RoomsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RoomsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$RoomsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$RoomsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String?> house = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RoomsCompanion(
                id: id,
                name: name,
                position: position,
                house: house,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                Value<int> position = const Value.absent(),
                Value<String?> house = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RoomsCompanion.insert(
                id: id,
                name: name,
                position: position,
                house: house,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$RoomsTable, RoomRow>(table),
                  BaseReferences<_$OmniDatabase, $RoomsTable, RoomRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$RoomsTableProcessedTableManager =
    ProcessedTableManager<
      _$OmniDatabase,
      $RoomsTable,
      RoomRow,
      $$RoomsTableFilterComposer,
      $$RoomsTableOrderingComposer,
      $$RoomsTableAnnotationComposer,
      $$RoomsTableCreateCompanionBuilder,
      $$RoomsTableUpdateCompanionBuilder,
      (RoomRow, BaseReferences<_$OmniDatabase, $RoomsTable, RoomRow>),
      RoomRow,
      PrefetchHooks Function()
    >;
typedef $$DeviceHistoryTableCreateCompanionBuilder =
    DeviceHistoryCompanion Function({
      Value<int> id,
      required String deviceId,
      required String key,
      required String valueJson,
      required DateTime at,
      Value<String?> changedBy,
    });
typedef $$DeviceHistoryTableUpdateCompanionBuilder =
    DeviceHistoryCompanion Function({
      Value<int> id,
      Value<String> deviceId,
      Value<String> key,
      Value<String> valueJson,
      Value<DateTime> at,
      Value<String?> changedBy,
    });

class $$DeviceHistoryTableFilterComposer
    extends Composer<_$OmniDatabase, $DeviceHistoryTable> {
  $$DeviceHistoryTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get valueJson => $composableBuilder(
    column: $table.valueJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get changedBy => $composableBuilder(
    column: $table.changedBy,
    builder: (column) => ColumnFilters(column),
  );
}

class $$DeviceHistoryTableOrderingComposer
    extends Composer<_$OmniDatabase, $DeviceHistoryTable> {
  $$DeviceHistoryTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get valueJson => $composableBuilder(
    column: $table.valueJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get changedBy => $composableBuilder(
    column: $table.changedBy,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$DeviceHistoryTableAnnotationComposer
    extends Composer<_$OmniDatabase, $DeviceHistoryTable> {
  $$DeviceHistoryTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);

  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get valueJson =>
      $composableBuilder(column: $table.valueJson, builder: (column) => column);

  GeneratedColumn<DateTime> get at =>
      $composableBuilder(column: $table.at, builder: (column) => column);

  GeneratedColumn<String> get changedBy =>
      $composableBuilder(column: $table.changedBy, builder: (column) => column);
}

class $$DeviceHistoryTableTableManager
    extends
        RootTableManager<
          _$OmniDatabase,
          $DeviceHistoryTable,
          HistoryRow,
          $$DeviceHistoryTableFilterComposer,
          $$DeviceHistoryTableOrderingComposer,
          $$DeviceHistoryTableAnnotationComposer,
          $$DeviceHistoryTableCreateCompanionBuilder,
          $$DeviceHistoryTableUpdateCompanionBuilder,
          (
            HistoryRow,
            BaseReferences<_$OmniDatabase, $DeviceHistoryTable, HistoryRow>,
          ),
          HistoryRow,
          PrefetchHooks Function()
        > {
  $$DeviceHistoryTableTableManager(_$OmniDatabase db, $DeviceHistoryTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$DeviceHistoryTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$DeviceHistoryTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DeviceHistoryTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<String> key = const Value.absent(),
                Value<String> valueJson = const Value.absent(),
                Value<DateTime> at = const Value.absent(),
                Value<String?> changedBy = const Value.absent(),
              }) => DeviceHistoryCompanion(
                id: id,
                deviceId: deviceId,
                key: key,
                valueJson: valueJson,
                at: at,
                changedBy: changedBy,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String deviceId,
                required String key,
                required String valueJson,
                required DateTime at,
                Value<String?> changedBy = const Value.absent(),
              }) => DeviceHistoryCompanion.insert(
                id: id,
                deviceId: deviceId,
                key: key,
                valueJson: valueJson,
                at: at,
                changedBy: changedBy,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$DeviceHistoryTable, HistoryRow>(table),
                  BaseReferences<
                    _$OmniDatabase,
                    $DeviceHistoryTable,
                    HistoryRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$DeviceHistoryTableProcessedTableManager =
    ProcessedTableManager<
      _$OmniDatabase,
      $DeviceHistoryTable,
      HistoryRow,
      $$DeviceHistoryTableFilterComposer,
      $$DeviceHistoryTableOrderingComposer,
      $$DeviceHistoryTableAnnotationComposer,
      $$DeviceHistoryTableCreateCompanionBuilder,
      $$DeviceHistoryTableUpdateCompanionBuilder,
      (
        HistoryRow,
        BaseReferences<_$OmniDatabase, $DeviceHistoryTable, HistoryRow>,
      ),
      HistoryRow,
      PrefetchHooks Function()
    >;
typedef $$HouseRecordsTableCreateCompanionBuilder =
    HouseRecordsCompanion Function({
      required String id,
      required String name,
      Value<int> position,
      Value<int> rowid,
    });
typedef $$HouseRecordsTableUpdateCompanionBuilder =
    HouseRecordsCompanion Function({
      Value<String> id,
      Value<String> name,
      Value<int> position,
      Value<int> rowid,
    });

class $$HouseRecordsTableFilterComposer
    extends Composer<_$OmniDatabase, $HouseRecordsTable> {
  $$HouseRecordsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );
}

class $$HouseRecordsTableOrderingComposer
    extends Composer<_$OmniDatabase, $HouseRecordsTable> {
  $$HouseRecordsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$HouseRecordsTableAnnotationComposer
    extends Composer<_$OmniDatabase, $HouseRecordsTable> {
  $$HouseRecordsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);
}

class $$HouseRecordsTableTableManager
    extends
        RootTableManager<
          _$OmniDatabase,
          $HouseRecordsTable,
          HouseRow,
          $$HouseRecordsTableFilterComposer,
          $$HouseRecordsTableOrderingComposer,
          $$HouseRecordsTableAnnotationComposer,
          $$HouseRecordsTableCreateCompanionBuilder,
          $$HouseRecordsTableUpdateCompanionBuilder,
          (
            HouseRow,
            BaseReferences<_$OmniDatabase, $HouseRecordsTable, HouseRow>,
          ),
          HouseRow,
          PrefetchHooks Function()
        > {
  $$HouseRecordsTableTableManager(_$OmniDatabase db, $HouseRecordsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HouseRecordsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HouseRecordsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HouseRecordsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HouseRecordsCompanion(
                id: id,
                name: name,
                position: position,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                Value<int> position = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HouseRecordsCompanion.insert(
                id: id,
                name: name,
                position: position,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$HouseRecordsTable, HouseRow>(table),
                  BaseReferences<_$OmniDatabase, $HouseRecordsTable, HouseRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$HouseRecordsTableProcessedTableManager =
    ProcessedTableManager<
      _$OmniDatabase,
      $HouseRecordsTable,
      HouseRow,
      $$HouseRecordsTableFilterComposer,
      $$HouseRecordsTableOrderingComposer,
      $$HouseRecordsTableAnnotationComposer,
      $$HouseRecordsTableCreateCompanionBuilder,
      $$HouseRecordsTableUpdateCompanionBuilder,
      (HouseRow, BaseReferences<_$OmniDatabase, $HouseRecordsTable, HouseRow>),
      HouseRow,
      PrefetchHooks Function()
    >;
typedef $$HistoryRollupsTableCreateCompanionBuilder =
    HistoryRollupsCompanion Function({
      required String deviceId,
      required String key,
      required String span,
      required DateTime start,
      required int samples,
      Value<int> numbers,
      Value<double?> minValue,
      Value<double?> maxValue,
      Value<double?> sumValue,
      required String lastJson,
      required DateTime lastAt,
      Value<int> rowid,
    });
typedef $$HistoryRollupsTableUpdateCompanionBuilder =
    HistoryRollupsCompanion Function({
      Value<String> deviceId,
      Value<String> key,
      Value<String> span,
      Value<DateTime> start,
      Value<int> samples,
      Value<int> numbers,
      Value<double?> minValue,
      Value<double?> maxValue,
      Value<double?> sumValue,
      Value<String> lastJson,
      Value<DateTime> lastAt,
      Value<int> rowid,
    });

class $$HistoryRollupsTableFilterComposer
    extends Composer<_$OmniDatabase, $HistoryRollupsTable> {
  $$HistoryRollupsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get span => $composableBuilder(
    column: $table.span,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get start => $composableBuilder(
    column: $table.start,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get samples => $composableBuilder(
    column: $table.samples,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get numbers => $composableBuilder(
    column: $table.numbers,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get minValue => $composableBuilder(
    column: $table.minValue,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get maxValue => $composableBuilder(
    column: $table.maxValue,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get sumValue => $composableBuilder(
    column: $table.sumValue,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get lastJson => $composableBuilder(
    column: $table.lastJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get lastAt => $composableBuilder(
    column: $table.lastAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$HistoryRollupsTableOrderingComposer
    extends Composer<_$OmniDatabase, $HistoryRollupsTable> {
  $$HistoryRollupsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get span => $composableBuilder(
    column: $table.span,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get start => $composableBuilder(
    column: $table.start,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get samples => $composableBuilder(
    column: $table.samples,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get numbers => $composableBuilder(
    column: $table.numbers,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get minValue => $composableBuilder(
    column: $table.minValue,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get maxValue => $composableBuilder(
    column: $table.maxValue,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get sumValue => $composableBuilder(
    column: $table.sumValue,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get lastJson => $composableBuilder(
    column: $table.lastJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get lastAt => $composableBuilder(
    column: $table.lastAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$HistoryRollupsTableAnnotationComposer
    extends Composer<_$OmniDatabase, $HistoryRollupsTable> {
  $$HistoryRollupsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);

  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get span =>
      $composableBuilder(column: $table.span, builder: (column) => column);

  GeneratedColumn<DateTime> get start =>
      $composableBuilder(column: $table.start, builder: (column) => column);

  GeneratedColumn<int> get samples =>
      $composableBuilder(column: $table.samples, builder: (column) => column);

  GeneratedColumn<int> get numbers =>
      $composableBuilder(column: $table.numbers, builder: (column) => column);

  GeneratedColumn<double> get minValue =>
      $composableBuilder(column: $table.minValue, builder: (column) => column);

  GeneratedColumn<double> get maxValue =>
      $composableBuilder(column: $table.maxValue, builder: (column) => column);

  GeneratedColumn<double> get sumValue =>
      $composableBuilder(column: $table.sumValue, builder: (column) => column);

  GeneratedColumn<String> get lastJson =>
      $composableBuilder(column: $table.lastJson, builder: (column) => column);

  GeneratedColumn<DateTime> get lastAt =>
      $composableBuilder(column: $table.lastAt, builder: (column) => column);
}

class $$HistoryRollupsTableTableManager
    extends
        RootTableManager<
          _$OmniDatabase,
          $HistoryRollupsTable,
          RollupRow,
          $$HistoryRollupsTableFilterComposer,
          $$HistoryRollupsTableOrderingComposer,
          $$HistoryRollupsTableAnnotationComposer,
          $$HistoryRollupsTableCreateCompanionBuilder,
          $$HistoryRollupsTableUpdateCompanionBuilder,
          (
            RollupRow,
            BaseReferences<_$OmniDatabase, $HistoryRollupsTable, RollupRow>,
          ),
          RollupRow,
          PrefetchHooks Function()
        > {
  $$HistoryRollupsTableTableManager(
    _$OmniDatabase db,
    $HistoryRollupsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HistoryRollupsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HistoryRollupsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HistoryRollupsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> deviceId = const Value.absent(),
                Value<String> key = const Value.absent(),
                Value<String> span = const Value.absent(),
                Value<DateTime> start = const Value.absent(),
                Value<int> samples = const Value.absent(),
                Value<int> numbers = const Value.absent(),
                Value<double?> minValue = const Value.absent(),
                Value<double?> maxValue = const Value.absent(),
                Value<double?> sumValue = const Value.absent(),
                Value<String> lastJson = const Value.absent(),
                Value<DateTime> lastAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HistoryRollupsCompanion(
                deviceId: deviceId,
                key: key,
                span: span,
                start: start,
                samples: samples,
                numbers: numbers,
                minValue: minValue,
                maxValue: maxValue,
                sumValue: sumValue,
                lastJson: lastJson,
                lastAt: lastAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String deviceId,
                required String key,
                required String span,
                required DateTime start,
                required int samples,
                Value<int> numbers = const Value.absent(),
                Value<double?> minValue = const Value.absent(),
                Value<double?> maxValue = const Value.absent(),
                Value<double?> sumValue = const Value.absent(),
                required String lastJson,
                required DateTime lastAt,
                Value<int> rowid = const Value.absent(),
              }) => HistoryRollupsCompanion.insert(
                deviceId: deviceId,
                key: key,
                span: span,
                start: start,
                samples: samples,
                numbers: numbers,
                minValue: minValue,
                maxValue: maxValue,
                sumValue: sumValue,
                lastJson: lastJson,
                lastAt: lastAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$HistoryRollupsTable, RollupRow>(table),
                  BaseReferences<
                    _$OmniDatabase,
                    $HistoryRollupsTable,
                    RollupRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$HistoryRollupsTableProcessedTableManager =
    ProcessedTableManager<
      _$OmniDatabase,
      $HistoryRollupsTable,
      RollupRow,
      $$HistoryRollupsTableFilterComposer,
      $$HistoryRollupsTableOrderingComposer,
      $$HistoryRollupsTableAnnotationComposer,
      $$HistoryRollupsTableCreateCompanionBuilder,
      $$HistoryRollupsTableUpdateCompanionBuilder,
      (
        RollupRow,
        BaseReferences<_$OmniDatabase, $HistoryRollupsTable, RollupRow>,
      ),
      RollupRow,
      PrefetchHooks Function()
    >;

class $OmniDatabaseManager {
  final _$OmniDatabase _db;
  $OmniDatabaseManager(this._db);
  $$DriverManifestsTableTableManager get driverManifests =>
      $$DriverManifestsTableTableManager(_db, _db.driverManifests);
  $$DevicesTableTableManager get devices =>
      $$DevicesTableTableManager(_db, _db.devices);
  $$FlowsTableTableManager get flows =>
      $$FlowsTableTableManager(_db, _db.flows);
  $$ZonesTableTableManager get zones =>
      $$ZonesTableTableManager(_db, _db.zones);
  $$GlobalVariablesTableTableManager get globalVariables =>
      $$GlobalVariablesTableTableManager(_db, _db.globalVariables);
  $$ExecutionLogTableTableManager get executionLog =>
      $$ExecutionLogTableTableManager(_db, _db.executionLog);
  $$BoardDescribesTableTableManager get boardDescribes =>
      $$BoardDescribesTableTableManager(_db, _db.boardDescribes);
  $$RoomsTableTableManager get rooms =>
      $$RoomsTableTableManager(_db, _db.rooms);
  $$DeviceHistoryTableTableManager get deviceHistory =>
      $$DeviceHistoryTableTableManager(_db, _db.deviceHistory);
  $$HouseRecordsTableTableManager get houseRecords =>
      $$HouseRecordsTableTableManager(_db, _db.houseRecords);
  $$HistoryRollupsTableTableManager get historyRollups =>
      $$HistoryRollupsTableTableManager(_db, _db.historyRollups);
}
