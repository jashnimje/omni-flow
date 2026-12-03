import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../state/providers.dart' show engineClientProvider, errorMessage;
import '../../design/design.dart';
import 'library_calls.dart';

/// Opens the Plex link sheet for the Plex server [id]. True once the
/// account is linked.
Future<bool> linkPlex(BuildContext context, String id) async =>
    await SheetTemplate.show<bool>(
      context,
      builder: (_) => PlexLinkSheet(id: id),
    ) ==
    true;

/// Links a Plex server to the user's Plex account: the engine asks plex.tv
/// for a code, the user signs in to Plex in the browser and allows
/// OmniFlow, and the engine keeps the token Plex issues. The sheet asks
/// the engine every [pollEvery] whether that happened.
class PlexLinkSheet extends ConsumerStatefulWidget {
  const PlexLinkSheet({
    super.key,
    required this.id,
    this.pollEvery = const Duration(seconds: 3),
    this.open = _openInBrowser,
  });

  final String id;
  final Duration pollEvery;

  /// Opens the sign-in link. A test passes its own.
  final Future<void> Function(Uri link) open;

  static Future<void> _openInBrowser(Uri link) async {
    await launchUrl(link, mode: LaunchMode.externalApplication);
  }

  @override
  ConsumerState<PlexLinkSheet> createState() => _PlexLinkSheetState();
}

class _PlexLinkSheetState extends ConsumerState<PlexLinkSheet> {
  PlexLinkView? _link;
  String? _error;
  Timer? _poll;
  var _checking = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _error = null;
      _link = null;
    });
    final r = await ref
        .read(engineClientProvider)
        .call(LibraryCalls.plexLinkStart, LibraryCalls.idArgs(widget.id));
    if (!mounted) return;
    setState(() {
      if (r['ok'] == true) {
        _link = PlexLinkView(r);
      } else {
        _error = errorMessage(r);
      }
    });
    _poll?.cancel();
    if (r['ok'] == true) {
      _poll = Timer.periodic(widget.pollEvery, (_) => _check());
    }
  }

  Future<void> _check() async {
    if (_checking) return;
    _checking = true;
    try {
      final r = await ref
          .read(engineClientProvider)
          .call(LibraryCalls.plexLinkFinish, LibraryCalls.idArgs(widget.id));
      if (!mounted) return;
      if (r['ok'] == true) {
        _poll?.cancel();
        Navigator.of(context).pop(true);
        return;
      }
      if (LibraryCalls.errorType(r) != 'needs_user') {
        _poll?.cancel();
        setState(() => _error = errorMessage(r));
      }
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final link = _link;
    return SheetTemplate(
      title: 'Link your Plex account',
      subtitle: 'So OmniFlow can browse this server and play on your players',
      state: OmniLoad.flags(
        loading: link == null && _error == null,
        error: _error,
        onRetry: _start,
      ),
      primaryLabel: 'Open Plex sign-in',
      primaryKey: const ValueKey('plex-link-open'),
      onPrimary: link?.link == null ? null : () => widget.open(link!.link!),
      secondaryLabel: 'I have signed in',
      onSecondary: link == null ? null : _check,
      children: (context) => [
        Text(
          'Sign in to Plex in the page that opens and allow OmniFlow. '
          'Your password stays with Plex. OmniFlow keeps only the key Plex '
          'gives it, on this phone.',
          style: OmniText.captionOf(context),
        ),
        const SizedBox(height: OmniSpace.md),
        if (link != null)
          OmniListRow(
            key: const ValueKey('plex-link-code'),
            icon: OmniIcons.permissions,
            title: 'Waiting for you to sign in',
            subtitle: 'The code is in the link, so there is nothing to type.',
            subtitleLines: 2,
            divider: false,
          ),
      ],
    );
  }
}
