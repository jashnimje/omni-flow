import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/design.dart';
import 'net_check_panel.dart';

/// Ping and the port check for any address or name typed in.
class PingPage extends ConsumerStatefulWidget {
  const PingPage({super.key, this.initial = ''});

  final String initial;

  @override
  ConsumerState<PingPage> createState() => _PingPageState();
}

final _addressLike = RegExp(r'^[A-Za-z0-9]([A-Za-z0-9.:-]{0,252})$');

class _PingPageState extends ConsumerState<PingPage> {
  late final _field = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _field.text.trim();
    final address = _addressLike.hasMatch(text) ? text : null;
    return ListPage(
      title: 'Ping and port check',
      children: (context) => [
        Text(
          'Does a device answer, and which of its common ports are open. '
          'The port check is for devices on your own network.',
          style: OmniText.captionOf(context),
        ),
        const SizedBox(height: OmniSpace.md),
        TextField(
          key: const ValueKey('ping-address'),
          controller: _field,
          keyboardType: TextInputType.url,
          autocorrect: false,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Address or name',
            hintText: '192.168.1.20 or nas.local',
          ),
        ),
        const SizedBox(height: OmniSpace.md),
        NetCheckPanel(address: address),
      ],
    );
  }
}
