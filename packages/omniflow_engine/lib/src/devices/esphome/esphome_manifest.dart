import '../../manifest/capability.dart';
import '../../manifest/driver_manifest.dart';
import '../../manifest/validation.dart';
import '../device.dart';
import 'esphome_api.dart';

/// The built-in ESPHome driver.
const esphomeDriverId = 'esphome_device';

/// The device setting the listed entities are kept in, as
/// [EsphomeEntity.toJson] rows.
const esphomeEntitiesSetting = 'entities';

/// The state key the channel sets while it holds a connection.
const esphomeOnlineKey = 'online';

bool isEsphomeDriver(DriverManifest? manifest) =>
    manifest?.transport.type == TransportType.esphome;

final _notId = RegExp(r'[^a-z0-9_]');

/// The capability id an entity gets: its object id, made lower snake case
/// and kept clear of the driver's own `online`.
String esphomeCapabilityId(EsphomeEntity entity) {
  var id = entity.objectId.toLowerCase().replaceAll(_notId, '_');
  if (id.isEmpty || !RegExp('^[a-z]').hasMatch(id)) id = 'e_$id';
  if (id == esphomeOnlineKey) id = '${entity.kind.wireName}_$id';
  return id;
}

/// The entities stored for [device], in the order the device listed them.
List<EsphomeEntity> esphomeEntitiesOf(Device device) => [
  for (final row in device.settings[esphomeEntitiesSetting] as List? ?? [])
    ?EsphomeEntity.fromJson(row),
];

/// [base] with one or more capabilities per listed entity, the way an
/// OmniFlow board gets one per pin.
DriverManifest esphomeManifestFor(DriverManifest base, Device device) {
  final taken = {for (final c in base.capabilities) c.id};
  final extra = <CapabilitySpec>[];
  for (final entity in esphomeEntitiesOf(device)) {
    for (final c in esphomeCapabilities(entity)) {
      if (taken.add(c.id)) extra.add(c);
    }
  }
  return base.withCapabilities(extra);
}

/// The capabilities one entity becomes: a switch or fan a toggle, a light
/// a toggle plus brightness and, when it has them, colour and white
/// temperature, a sensor a sensor, a button an action, a number a level, a
/// select an action choosing one option, a cover with a position a level.
List<CapabilitySpec> esphomeCapabilities(EsphomeEntity e) {
  final id = esphomeCapabilityId(e);
  final key = e.key;
  final specs = <Map<String, Object?>>[
    ...switch (e.kind) {
      EsphomeKind.switch_ || EsphomeKind.fan => [
        {
          'id': id,
          'type': 'toggle',
          'label': e.name,
          'command': {
            'esphome': e.kind.wireName,
            'key': key,
            'state': '{{value}}',
          },
          'stateJsonPath': '\$.$id',
        },
      ],
      EsphomeKind.light => [
        {
          'id': id,
          'type': 'toggle',
          'label': e.name,
          'command': {'esphome': 'light', 'key': key, 'state': '{{value}}'},
          'stateJsonPath': '\$.$id',
        },
        if (e.brightness || e.rgb)
          {
            'id': '${id}_brightness',
            'type': 'level',
            'label': '${e.name} brightness (%)',
            'params': {
              'value': {
                'type': 'number',
                'integer': true,
                'min': 0,
                'max': 100,
                'clamp': true,
                'unit': '%',
              },
            },
            'command': {
              'esphome': 'light',
              'key': key,
              'brightness': '{{value}}',
            },
            'stateJsonPath': '\$.${id}_brightness',
          },
        if (e.rgb)
          {
            'id': '${id}_rgb',
            'type': 'color_rgb',
            'label': '${e.name} colour',
            'command': {
              'esphome': 'light',
              'key': key,
              'state': true,
              'r': '{{r}}',
              'g': '{{g}}',
              'b': '{{b}}',
            },
            'stateJsonPath': '\$.${id}_rgb',
          },
        if (e.colorTemperature)
          {
            'id': '${id}_color_temp',
            'type': 'color_temp',
            'label': '${e.name} white temperature',
            'params': {
              'value': {
                'type': 'number',
                'integer': true,
                'min': _kelvin(e.maxMireds) ?? 2000,
                'max': _kelvin(e.minMireds) ?? 6500,
                'clamp': true,
                'unit': 'K',
              },
            },
            'command': {
              'esphome': 'light',
              'key': key,
              'state': true,
              'kelvin': '{{value}}',
            },
            'stateJsonPath': '\$.${id}_color_temp',
          },
      ],
      EsphomeKind.sensor || EsphomeKind.textSensor => [
        {
          'id': id,
          'type': 'sensor',
          'label': e.unit == null ? e.name : '${e.name} (${e.unit})',
          'stateJsonPath': '\$.$id',
        },
      ],
      EsphomeKind.binarySensor => [
        {
          'id': id,
          'type': 'sensor',
          'label': e.name,
          'values': [true, false],
          'stateJsonPath': '\$.$id',
        },
      ],
      EsphomeKind.button => [
        {
          'id': id,
          'type': 'action',
          'label': e.name,
          'command': {'esphome': 'button', 'key': key},
        },
      ],
      EsphomeKind.number => [
        {
          'id': id,
          'type': 'level',
          'label': e.unit == null ? e.name : '${e.name} (${e.unit})',
          'params': {
            'value': {
              'type': 'number',
              'min': ?_finite(e.min),
              'max': ?_finite(e.max),
              if (_wholeSteps(e)) 'integer': true,
              'unit': ?e.unit,
            },
          },
          'command': {'esphome': 'number', 'key': key, 'state': '{{value}}'},
          'stateJsonPath': '\$.$id',
        },
      ],
      EsphomeKind.select when e.options.isNotEmpty => [
        {
          'id': id,
          'type': 'action',
          'label': e.name,
          'params': {
            'value': {'type': 'enum', 'values': e.options},
          },
          'command': {'esphome': 'select', 'key': key, 'state': '{{value}}'},
          'stateJsonPath': '\$.$id',
        },
      ],
      EsphomeKind.cover when e.position => [
        {
          'id': id,
          'type': 'level',
          'label': '${e.name} position (% open)',
          'params': {
            'value': {
              'type': 'number',
              'integer': true,
              'min': 0,
              'max': 100,
              'clamp': true,
              'unit': '%',
            },
          },
          'command': {'esphome': 'cover', 'key': key, 'position': '{{value}}'},
          'stateJsonPath': '\$.$id',
        },
      ],
      EsphomeKind.cover || EsphomeKind.select => [
        {
          'id': id,
          'type': 'sensor',
          'label': e.name,
          'stateJsonPath': '\$.$id',
        },
      ],
    },
  ];
  final out = <CapabilitySpec>[];
  for (final json in specs) {
    // Parsed like a manifest's own, so a device's odd entity cannot slip
    // past the checks a driver author's capability gets.
    final spec = CapabilitySpec.parse(json, r'$.entity', IssueCollector());
    if (spec != null) out.add(spec);
  }
  return out;
}

/// What one entity's value becomes in the device state, by capability id.
Map<String, Object?> esphomeStateOf(EsphomeEntity e, Object? value) {
  final id = esphomeCapabilityId(e);
  if (e.kind == EsphomeKind.button) return const {};
  if (e.kind == EsphomeKind.light && value is Map) {
    return {
      id: value['state'],
      if (e.brightness || e.rgb) '${id}_brightness': value['brightness'],
      if (e.rgb) '${id}_rgb': value['rgb'],
      if (e.colorTemperature && value['kelvin'] != null)
        '${id}_color_temp': value['kelvin'],
    };
  }
  return {id: value};
}

int? _kelvin(double? mireds) =>
    mireds == null || mireds <= 0 ? null : (1000000 / mireds).round();

double? _finite(double? v) => v == null || !v.isFinite ? null : v;

bool _wholeSteps(EsphomeEntity e) =>
    [e.step, e.min, e.max].every((v) => v == null || v == v.roundToDouble()) &&
    (e.step ?? 1) >= 1;
