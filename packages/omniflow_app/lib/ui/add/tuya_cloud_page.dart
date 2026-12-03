import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/engine_calls.dart';
import '../../state/providers.dart';
import '../design/design.dart';

/// Every `tuya.cloud.*` call the Tuya cloud page makes, with the fields
/// read back. When the engine's shape changes, the change is made here and
/// nowhere else.
abstract final class TuyaCloudCalls {
  static const signIn = 'tuya.cloud.signin';
  static const devices = 'tuya.cloud.devices';
  static const fetch = 'tuya.cloud.fetch';
  static const forget = 'tuya.cloud.forget';
  static const status = 'tuya.cloud.status';

  /// Signing in and fetching wait on the Tuya cloud.
  static const longRunning = {signIn, devices, fetch};

  static Json signInArgs({
    required String region,
    required String accessId,
    required String accessSecret,
    required bool keep,
  }) => {
    'region': region,
    'accessId': accessId,
    'accessSecret': accessSecret,
    'keep': keep,
  };

  static Json fetchArgs(List<String> thingIds) => {'ids': thingIds};

  /// The data centres, in the order the page offers them.
  static const regions = [
    ('in', 'India', 'Wipro and most devices bought in India'),
    ('eu', 'Central Europe', null),
    ('eu-w', 'Western Europe', null),
    ('us', 'Western America', null),
    ('us-e', 'Eastern America', null),
    ('cn', 'China', null),
  ];
}

/// One device of the linked account, from `tuya.cloud.devices`.
class TuyaCloudDevice {
  const TuyaCloudDevice(this.json);

  final Json json;

  String get id => '${json['id']}';
  String get name => '${json['name'] ?? id}';
  String get product => '${json['product'] ?? ''}';
  String? get thingId => (json['thing'] as Map?)?['id'] as String?;
  String? get thingName => (json['thing'] as Map?)?['name'] as String?;
  bool get hasKey => json['hasKey'] == true;
  bool? get online => json['online'] as bool?;
}

/// Opens the Tuya cloud key fetch. The Add page offers it for Tuya and
/// Wipro devices.
Future<void> openTuyaCloud(BuildContext context) => Navigator.of(
  context,
  rootNavigator: true,
).push(MaterialPageRoute<void>(builder: (_) => const TuyaCloudPage()));

enum _Step { why, signIn, devices, done }

/// Fetches Tuya and Wipro local keys through the user's own Tuya cloud
/// project, in four steps: why and what is sent, the sign-in (data centre,
/// Access ID and Secret, and whether to keep it), the account's devices
/// with a tick for each to fetch, then what was stored. Keys never reach
/// the app: the engine stores each one as that thing's secret.
class TuyaCloudPage extends ConsumerStatefulWidget {
  const TuyaCloudPage({super.key});

  @override
  ConsumerState<TuyaCloudPage> createState() => _TuyaCloudPageState();
}

class _TuyaCloudPageState extends ConsumerState<TuyaCloudPage> {
  var _step = _Step.why;
  var _region = 'in';
  final _accessId = TextEditingController();
  final _secret = TextEditingController();
  var _keep = false;
  var _busy = false;
  ApiFailure? _failure;
  List<TuyaCloudDevice>? _devices;
  final _picked = <String>{};
  Json? _result;

  /// A kept sign-in from before goes straight to the devices.
  var _wasKept = false;

  @override
  void initState() {
    super.initState();
    unawaited(_checkKept());
  }

  @override
  void dispose() {
    _accessId.dispose();
    _secret.dispose();
    super.dispose();
  }

  Future<Json?> _call(String command, [Json args = const {}]) async {
    Json result;
    try {
      result = await ref.read(engineClientProvider).call(command, args);
    } on Object {
      setState(() => _failure = ApiFailure.unreachable);
      return null;
    }
    if (!mounted) return null;
    if (result['ok'] != true) {
      setState(() => _failure = ApiFailure.of(result));
      return null;
    }
    return result;
  }

  Future<void> _checkKept() async {
    final status = await _call(TuyaCloudCalls.status);
    if (!mounted || status == null) return;
    if (status['signedIn'] == true && status['keep'] == true) {
      setState(() {
        _wasKept = true;
        _keep = true;
        _region = '${status['region'] ?? _region}';
      });
    }
  }

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final result = await _call(
      TuyaCloudCalls.signIn,
      TuyaCloudCalls.signInArgs(
        region: _region,
        accessId: _accessId.text.trim(),
        accessSecret: _secret.text.trim(),
        keep: _keep,
      ),
    );
    if (!mounted) return;
    // The secret is in the engine's secret store now, or was refused.
    if (result != null) _secret.clear();
    setState(() => _busy = false);
    if (result != null) await _loadDevices();
  }

  Future<void> _loadDevices() async {
    setState(() {
      _busy = true;
      _failure = null;
      _step = _Step.devices;
    });
    final result = await _call(TuyaCloudCalls.devices);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result == null) return;
      _devices = [
        for (final d in result['devices'] as List? ?? const [])
          if (d is Map) TuyaCloudDevice(Map<String, Object?>.from(d)),
      ];
      _picked
        ..clear()
        ..addAll([
          for (final d in _devices!)
            if (d.thingId != null && !d.hasKey) d.thingId!,
        ]);
    });
  }

  Future<void> _fetch() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final result = await _call(
      TuyaCloudCalls.fetch,
      TuyaCloudCalls.fetchArgs(_picked.toList()),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result != null) {
        _result = result;
        _step = _Step.done;
      }
    });
    if (result != null) await ref.read(devicesProvider.notifier).refresh();
  }

  Future<void> _forget() async {
    await _call(TuyaCloudCalls.forget);
    if (!mounted) return;
    setState(() {
      _wasKept = false;
      _keep = false;
    });
  }

  bool get _canSignIn =>
      !_busy &&
      _accessId.text.trim().isNotEmpty &&
      _secret.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final banners = [
      if (_busy)
        OmniBanner.info(
          key: const ValueKey('tuya-busy'),
          _step == _Step.devices && _devices != null
              ? 'Fetching the keys from the Tuya cloud…'
              : 'Asking the Tuya cloud…',
        ),
      if (_failure case final f?)
        OmniBanner.error(key: const ValueKey('tuya-error'), f.message),
    ];
    return switch (_step) {
      _Step.why => StepFlow(
        key: const ValueKey('tuya-step-why'),
        title: 'Tuya and Wipro keys',
        count: 4,
        current: 1,
        heading: 'Get local keys from your Tuya account',
        why:
            'Tuya and Wipro devices lock their messages with a local key '
            'that their apps keep hidden. OmniFlow can read it once through '
            'a free cloud project of your own.',
        banners: banners,
        primaryLabel: _wasKept ? 'Pick devices' : 'Next',
        onPrimary: () => _wasKept
            ? _loadDevices()
            : setState(() {
                _failure = null;
                _step = _Step.signIn;
              }),
        children: (context) => [
          const OmniSectionHeader('What is sent'),
          const OmniListRow(
            key: ValueKey('tuya-sent'),
            icon: OmniIcons.upload,
            title: 'Your Access ID and a signature',
            subtitle:
                'They go only to the Tuya data centre you pick. The Access '
                'Secret signs each request and is never sent.',
            subtitleLines: 3,
          ),
          const OmniListRow(
            key: ValueKey('tuya-back'),
            icon: OmniIcons.download,
            title: 'Your device list and the keys you tick',
            subtitle:
                'Each key is stored as that device\'s secret on this phone. '
                'Nothing else is read.',
            subtitleLines: 3,
          ),
          const OmniListRow(
            key: ValueKey('tuya-forgotten'),
            icon: OmniIcons.delete,
            title: 'Then the sign-in is deleted',
            subtitle: 'Unless you choose to keep it for devices you add later.',
            subtitleLines: 2,
          ),
          const OmniSectionHeader('Before you start'),
          const Padding(
            key: ValueKey('tuya-steps'),
            padding: EdgeInsets.only(bottom: OmniSpace.md),
            child: Text(
              '1. On a computer, make a free account at iot.tuya.com and '
              'open Cloud, Development, Create Cloud Project. Pick Smart Home '
              'and the data centre for your country.\n'
              '2. In the project open Devices, Link App Account, and scan '
              'the code with the Smart Life or Wipro app.\n'
              '3. Copy the Access ID and Access Secret from the project '
              'Overview.',
            ),
          ),
        ],
      ),
      _Step.signIn => StepFlow(
        key: const ValueKey('tuya-step-signin'),
        title: 'Tuya and Wipro keys',
        count: 4,
        current: 2,
        heading: 'Sign in to your cloud project',
        why: 'Use the data centre you picked when you made the project.',
        banners: banners,
        primaryLabel: 'Sign in',
        primaryKey: const ValueKey('tuya-signin'),
        missing: 'Type the Access ID and Access Secret',
        onPrimary: _canSignIn ? _signIn : null,
        onBack: _busy ? null : () => setState(() => _step = _Step.why),
        children: (context) => [
          const OmniSectionHeader('Data centre'),
          for (final (id, name, note) in TuyaCloudCalls.regions)
            OmniListRow(
              key: ValueKey('tuya-region-$id'),
              icon: OmniIcons.network,
              title: name,
              subtitle: note,
              selected: id == _region,
              trailing: id == _region
                  ? Icon(OmniIcons.check, color: OmniPalette.of(context).accent)
                  : null,
              onTap: () => setState(() => _region = id),
            ),
          const SizedBox(height: OmniSpace.md),
          TextField(
            key: const ValueKey('tuya-access-id'),
            controller: _accessId,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Access ID'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: OmniSpace.sm),
          TextField(
            key: const ValueKey('tuya-access-secret'),
            controller: _secret,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Access Secret',
              helperText: 'Kept only in this phone\'s secret store',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: OmniSpace.sm),
          OmniListRow(
            key: const ValueKey('tuya-keep'),
            title: 'Keep the sign-in',
            subtitle: 'Off deletes it right after the keys are fetched',
            trailing: Switch(
              key: const ValueKey('tuya-keep-switch'),
              value: _keep,
              onChanged: (v) => setState(() => _keep = v),
            ),
            onTap: () => setState(() => _keep = !_keep),
          ),
        ],
      ),
      _Step.devices => StepFlow(
        key: const ValueKey('tuya-step-devices'),
        title: 'Tuya and Wipro keys',
        count: 4,
        current: 3,
        heading: 'Pick the devices',
        why:
            'Only the devices you tick get their key fetched. A device '
            'not added to OmniFlow yet can be added first, then come back.',
        banners: banners,
        state: _devices == null && _busy
            ? const OmniLoad.loading()
            : const OmniLoad.data(),
        primaryLabel: 'Fetch keys',
        primaryKey: const ValueKey('tuya-fetch'),
        missing: 'Tick at least one device',
        onPrimary: _busy || _picked.isEmpty ? null : _fetch,
        onBack: _busy || _wasKept
            ? null
            : () => setState(() {
                _failure = null;
                _step = _Step.signIn;
              }),
        children: (context) => [
          if (_devices case final list? when list.isEmpty)
            const OmniEmptyState(
              key: ValueKey('tuya-no-devices'),
              icon: OmniIcons.devices,
              title: 'No devices in this account',
              message:
                  'Link your Smart Life or Wipro app account to the cloud '
                  'project, then try again.',
            ),
          for (final d in _devices ?? const <TuyaCloudDevice>[])
            _deviceRow(context, d),
          if (_wasKept) ...[
            const SizedBox(height: OmniSpace.md),
            OmniButton.ghost(
              key: const ValueKey('tuya-forget'),
              label: 'Forget the kept sign-in',
              icon: OmniIcons.delete,
              onPressed: _busy
                  ? null
                  : () async {
                      await _forget();
                      if (mounted) setState(() => _step = _Step.signIn);
                    },
            ),
          ],
        ],
      ),
      _Step.done => StepFlow(
        key: const ValueKey('tuya-step-done'),
        title: 'Tuya and Wipro keys',
        count: 4,
        current: 4,
        heading: _doneHeading(),
        banners: banners,
        primaryLabel: 'Done',
        primaryKey: const ValueKey('tuya-done'),
        onPrimary: () => Navigator.of(context).pop(),
        children: (context) => _doneRows(),
      ),
    };
  }

  Widget _deviceRow(BuildContext context, TuyaCloudDevice d) {
    final thing = d.thingId;
    final picked = thing != null && _picked.contains(thing);
    final subtitle = [
      if (d.product.isNotEmpty) d.product,
      thing == null
          ? 'Not added to OmniFlow yet'
          : d.hasKey
          ? '${d.thingName} here, key already stored'
          : '${d.thingName} here',
    ].join(', ');
    return OmniListRow(
      key: ValueKey('tuya-device-${d.id}'),
      leading: Checkbox(
        key: ValueKey('tuya-pick-${d.id}'),
        value: picked,
        onChanged: thing == null || _busy
            ? null
            : (v) => setState(
                () => v == true ? _picked.add(thing) : _picked.remove(thing),
              ),
      ),
      title: d.name,
      subtitle: subtitle,
      subtitleLines: 2,
      enabled: thing != null,
      dot: d.online == null
          ? null
          : d.online!
          ? StatusKind.online
          : StatusKind.offline,
      onTap: thing == null || _busy
          ? null
          : () => setState(
              () => picked ? _picked.remove(thing) : _picked.add(thing),
            ),
    );
  }

  String _doneHeading() {
    final n = (_result?['fetched'] as List? ?? const []).length;
    return n == 0
        ? 'No keys were stored'
        : n == 1
        ? 'One key stored'
        : '$n keys stored';
  }

  List<Widget> _doneRows() {
    final result = _result ?? const <String, Object?>{};
    final fetched = {
      ...(result['fetched'] as List? ?? const []).cast<Object?>(),
    };
    final failed = [
      for (final f in result['failed'] as List? ?? const [])
        if (f is Map) f,
    ];
    final names = {
      for (final d in _devices ?? const <TuyaCloudDevice>[])
        if (d.thingId != null) d.thingId!: d.thingName ?? d.name,
    };
    return [
      for (final id in fetched)
        OmniListRow(
          key: ValueKey('tuya-fetched-$id'),
          icon: OmniIcons.check,
          title: names[id] ?? '$id',
          subtitle: 'Key stored. OmniFlow connects with it now',
        ),
      for (final f in failed)
        OmniListRow(
          key: ValueKey('tuya-failed-${f['id']}'),
          icon: OmniIcons.warning,
          title: names[f['id']] ?? '${f['id']}',
          subtitle: '${f['reason']}',
          subtitleLines: 3,
        ),
      const SizedBox(height: OmniSpace.md),
      OmniBanner.info(
        key: const ValueKey('tuya-signin-after'),
        result['forgotten'] == true
            ? 'The cloud sign-in is deleted from this phone.'
            : 'The cloud sign-in is kept for later. Open this again to '
                  'forget it.',
      ),
    ];
  }
}
