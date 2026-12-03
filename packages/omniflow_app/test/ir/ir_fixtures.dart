import '../fake_engine.dart';

/// Answers in the shapes the engine's `IrCommands` gives
/// (`packages/omniflow_engine/lib/src/ir/ir_commands.dart`).
Map<String, Object?> irStatus({bool? hasEmitter = true, bool board = false}) {
  final senders = [
    if (hasEmitter == true) {'id': 'phone', 'name': 'Pixel', 'kind': 'phone'},
    if (board) {'id': 'den_board', 'name': 'Den board', 'kind': 'board'},
  ];
  return {
    'ok': true,
    'phone': 'phone',
    'hasEmitter': hasEmitter,
    'frequencies': hasEmitter == true
        ? [
            [30000, 60000],
          ]
        : const [],
    'senders': senders,
    'available': senders.isNotEmpty,
  };
}

const _tvKeys = [
  'power',
  'input',
  'menu',
  'up',
  'down',
  'left',
  'right',
  'ok',
  'info',
  'volume_up',
  'volume_down',
  'mute',
  'channel_up',
  'channel_down',
  'digit_0',
  'digit_1',
  'digit_2',
  'digit_3',
  'digit_4',
  'digit_5',
  'digit_6',
  'digit_7',
  'digit_8',
  'digit_9',
];

final tvCodesets = {
  'ok': true,
  'codesets': [
    {
      'id': 'tv.philips',
      'kind': 'tv',
      'brand': 'Philips',
      'name': 'Philips TV (RC6)',
      'protocol': 'rc6',
      'keys': ['power', 'volume_up', 'volume_down', 'mute'],
      'source': 'RC6 mode 0',
      'checked': false,
    },
    {
      'id': 'tv.philips_rc5',
      'kind': 'tv',
      'brand': 'Philips',
      'name': 'Philips TV (RC5, older sets)',
      'protocol': 'rc5',
      'keys': _tvKeys,
      'source': 'RC5 command tables',
      'checked': true,
    },
    {
      'id': 'tv.samsung',
      'kind': 'tv',
      'brand': 'Samsung',
      'name': 'Samsung TV',
      'protocol': 'samsung32',
      'keys': _tvKeys,
      'source': 'Samsung32 device 7',
      'checked': false,
    },
  ],
  'brands': [
    {'kind': 'tv', 'brand': 'Hisense', 'codesets': <String>[], 'learn': true},
    {
      'kind': 'tv',
      'brand': 'Philips',
      'codesets': ['tv.philips', 'tv.philips_rc5'],
    },
    {
      'kind': 'tv',
      'brand': 'Samsung',
      'codesets': ['tv.samsung'],
    },
  ],
};

final acCodesets = {
  'ok': true,
  'codesets': [
    {
      'id': 'ac.voltas',
      'kind': 'ac',
      'brand': 'Voltas',
      'name': 'Voltas air conditioner',
      'protocol': 'voltas_ac',
      'keys': <String>[],
      'ac': {
        'protocol': 'voltas_ac',
        'modes': ['cool', 'dry', 'fan', 'heat'],
        'fans': ['auto', 'low', 'medium', 'high'],
        'minTemperature': 16,
        'maxTemperature': 30,
      },
      'source': 'IRremoteESP8266',
      'checked': true,
    },
  ],
  'brands': [
    {
      'kind': 'ac',
      'brand': 'Voltas',
      'codesets': ['ac.voltas'],
    },
  ],
};

Map<String, Object?> tvRemote({String? senderProblem}) => {
  'ok': true,
  'id': 'living_tv',
  'name': 'Living room TV',
  'codeset': {'id': 'tv.samsung', 'kind': 'tv', 'name': 'Samsung TV'},
  'sender': 'phone',
  'senderProblem': ?senderProblem,
  'keys': [
    for (final k in [
      ('power', 'Power'),
      ('power_on', 'Power on'),
      ('power_off', 'Power off'),
      ('input', 'Input'),
      ('home', 'Home'),
      ('menu', 'Menu'),
      ('up', 'Up'),
      ('down', 'Down'),
      ('left', 'Left'),
      ('right', 'Right'),
      ('ok', 'OK'),
      ('back', 'Back'),
      ('exit', 'Exit'),
      ('info', 'Info'),
      ('volume_up', 'Volume up'),
      ('volume_down', 'Volume down'),
      ('mute', 'Mute'),
      ('channel_up', 'Channel up'),
      ('channel_down', 'Channel down'),
      for (var d = 0; d <= 9; d++) ('digit_$d', '$d'),
    ])
      {'key': k.$1, 'label': k.$2},
  ],
  'digits': true,
};

Map<String, Object?> acRemote({Map<String, Object?>? state}) => {
  'ok': true,
  'id': 'bedroom_ac',
  'name': 'Bedroom AC',
  'codeset': {
    'id': 'ac.voltas',
    'kind': 'ac',
    'name': 'Voltas air conditioner',
  },
  'sender': 'phone',
  'keys': const [],
  'digits': false,
  'ac': {
    'protocol': 'voltas_ac',
    'modes': ['cool', 'dry', 'fan', 'heat'],
    'fans': ['auto', 'low', 'medium', 'high'],
    'minTemperature': 16,
    'maxTemperature': 30,
    'state':
        state ??
        {
          'power': true,
          'mode': 'cool',
          'temperature': 24,
          'fan': 'auto',
          'swing': false,
        },
    'known': true,
  },
};

/// A fake engine with the IR answers in place.
FakeEngine irEngine({Map<String, Object?>? status}) {
  final engine = FakeEngine();
  engine.answers['ir.status'] = status ?? irStatus();
  engine.answerers['ir.codesets'] = (args) =>
      args['kind'] == 'ac' ? acCodesets : tvCodesets;
  engine.answerers['ir.remote'] = (args) =>
      args['id'] == 'bedroom_ac' ? acRemote() : tvRemote();
  engine.answerers['ir.ac'] = (args) {
    final state = {
      'power': true,
      'mode': 'cool',
      'temperature': 24,
      'fan': 'auto',
      'swing': false,
      for (final k in const ['power', 'mode', 'temperature', 'fan', 'swing'])
        if (args[k] != null) k: args[k],
    };
    return {'ok': true, 'id': args['id'], 'sent': true, 'ac': state};
  };
  engine.answerers['ir.add'] = (args) => {
    'ok': true,
    'device': {
      'id': args['codeset'] == 'ac.voltas' ? 'bedroom_ac' : 'living_tv',
    },
  };
  return engine;
}
