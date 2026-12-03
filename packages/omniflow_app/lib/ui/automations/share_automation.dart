import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../api/share_calls.dart';
import '../../rules/things.dart';
import '../../state/providers.dart';
import '../design/design.dart';
import 'automations_state.dart';
import 'dialogs.dart' show askName;
import 'form_parts.dart';
import 'review_page.dart';
import 'rule_words.dart' show ThingWords;

/// The largest shared file read in: an automation is a few kilobytes.
const sharedFileMaxBytes = 1 << 20;

/// Sends a shared automation or template out: as a file to save or send,
/// or as text to paste in a message. Tests stand in for it.
final shareOutProvider =
    Provider<
      Future<void> Function({
        required String fileName,
        required String text,
        required bool asFile,
        required String subject,
      })
    >(
      (ref) =>
          ({
            required fileName,
            required text,
            required asFile,
            required subject,
          }) async {
            await SharePlus.instance.share(
              asFile
                  ? ShareParams(
                      files: [
                        XFile.fromData(
                          utf8.encode(text),
                          mimeType: 'application/json',
                          name: fileName,
                        ),
                      ],
                      fileNameOverrides: [fileName],
                      subject: subject,
                    )
                  : ShareParams(text: text, subject: subject),
            );
          },
    );

/// Reads a shared file the person picks, or null when they pick none.
/// Tests stand in for it.
final pickSharedFileProvider = Provider<Future<String?> Function()>(
  (ref) => () async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    final path = files.firstOrNull?.path;
    if (path == null) return null;
    final file = File(path);
    if (await file.length() > sharedFileMaxBytes) return '';
    return utf8.decode(await file.readAsBytes(), allowMalformed: true);
  },
);

/// How a share goes out.
enum _ShareAs { file, text }

/// Shares the automation [id] called [name]: asks file or text, then
/// opens the share sheet. The file holds the automation and the names of
/// the things it uses, never an address or a key.
Future<void> shareAutomation(
  BuildContext context,
  WidgetRef ref,
  String id,
  String name,
) async {
  final reply = await ShareApi(ref.read(engineClientProvider)).export(id);
  if (!context.mounted) return;
  if (reply.failure case final f?) {
    showMessage(f.message);
    return;
  }
  await _shareOut(context, ref, reply.value!, name);
}

/// Shares the saved template [id] called [name] the same way.
Future<void> shareTemplate(
  BuildContext context,
  WidgetRef ref,
  String id,
  String name,
) async {
  final reply = await ShareApi(ref.read(engineClientProvider))
      .exportTemplate(id);
  if (!context.mounted) return;
  if (reply.failure case final f?) {
    showMessage(f.message);
    return;
  }
  await _shareOut(context, ref, reply.value!, name);
}

Future<void> _shareOut(
  BuildContext context,
  WidgetRef ref,
  ({String fileName, String text}) file,
  String name,
) async {
  final how = await showPickerSheet<_ShareAs>(
    context,
    title: 'Share $name',
    subtitle: 'It holds the steps and the names of the things it uses.',
    sections: const [
      PickerSection([
        PickerItem(
          key: ValueKey('share-as-file'),
          value: _ShareAs.file,
          title: 'As a file',
          subtitle: 'To save, or send with any app',
          icon: OmniIcons.download,
        ),
        PickerItem(
          key: ValueKey('share-as-text'),
          value: _ShareAs.text,
          title: 'As text',
          subtitle: 'To paste in a message',
          icon: OmniIcons.edit,
        ),
      ]),
    ],
  );
  if (how == null) return;
  await ref.read(shareOutProvider)(
    fileName: file.fileName,
    text: file.text,
    asFile: how == _ShareAs.file,
    subject: 'OmniFlow: $name',
  );
}

/// Saves the rule [id] as a template, under a name the person gives.
Future<void> saveAsTemplate(
  BuildContext context,
  WidgetRef ref,
  String id,
  String name,
) async {
  final named = await askName(
    context,
    title: 'Name the template',
    initial: name,
  );
  if (named == null || !context.mounted) return;
  final reply = await ShareApi(ref.read(engineClientProvider))
      .saveTemplate(id, name: named);
  if (reply.failure case final f?) {
    showMessage(f.message);
    return;
  }
  showMessage('Saved $named. It is in New, under Your templates');
}

/// Opens [ImportPage].
Future<void> openImport(BuildContext context) =>
    Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => const ImportPage()));

/// Adds an automation or a template someone shared: from a file or pasted
/// text. An automation is checked first, saying what it adds and which of
/// its things this home lacks, so each can be pointed at one of yours.
/// What it adds is someone else's: a step that runs commands waits for
/// your approval, as an agent's does.
class ImportPage extends ConsumerStatefulWidget {
  const ImportPage({super.key});

  @override
  ConsumerState<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends ConsumerState<ImportPage> {
  final _text = TextEditingController();
  ImportCheck? _check;
  final _things = <String, String>{};
  var _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  ShareApi get _api => ShareApi(ref.read(engineClientProvider));

  SharedKind get _kind => ShareCalls.kindOf(_text.text.trim());

  Future<void> _pick() async {
    final text = await ref.read(pickSharedFileProvider)();
    if (text == null || !mounted) return;
    setState(() {
      _check = null;
      _things.clear();
      if (text.isEmpty) {
        _error = 'That file is too big to be a shared automation.';
        return;
      }
      _error = null;
      _text.text = text;
    });
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || !mounted) return;
    setState(() {
      _check = null;
      _things.clear();
      _error = null;
      _text.text = text;
    });
  }

  String _failureText(({String message, List<String> issues}) f) =>
      [f.message, ...f.issues].join('\n');

  Future<void> _commit() async {
    final text = _text.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    final kind = _kind;
    if (kind == SharedKind.template) {
      final reply = await _api.importTemplate(text);
      if (!mounted) return;
      setState(() => _busy = false);
      if (reply.failure case final f?) {
        setState(
          () => _error = _failureText((
            message: f.message,
            issues: [for (final i in f.issues) '${i.path}: ${i.message}'],
          )),
        );
        return;
      }
      showMessage(
        'Added the template ${reply.value!['name']}. It is in New, under '
        'Your templates',
      );
      Navigator.of(context).pop();
      return;
    }
    if (_check == null) {
      final reply = await _api.check(text);
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (reply.failure case final f?) {
          _error = _failureText((
            message: f.message,
            issues: [for (final i in f.issues) '${i.path}: ${i.message}'],
          ));
        } else {
          _check = reply.value;
        }
      });
      return;
    }
    final reply = await _api.import(text, things: _things);
    if (!mounted) return;
    setState(() => _busy = false);
    if (reply.failure case final f?) {
      setState(
        () => _error = _failureText((
          message: f.message,
          issues: [for (final i in f.issues) i.message],
        )),
      );
      return;
    }
    final saved = reply.value!;
    await ref.read(automationsProvider.notifier).refresh();
    if (!mounted) return;
    final name = '${saved['name'] ?? _check!.name}';
    if (saved['waitsForApproval'] == true) {
      showMessage('Added $name. It runs once you approve it');
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => ReviewPage(id: '${saved['id']}'),
        ),
      );
      return;
    }
    showMessage('Added $name');
    Navigator.of(context).pop();
  }

  bool get _mapped =>
      _check?.missing.every((m) => _things.containsKey(m.id)) ?? true;

  @override
  Widget build(BuildContext context) {
    final check = _check;
    final kind = _kind;
    final empty = _text.text.trim().isEmpty;
    final things = ref.watch(ruleThingsProvider);
    return FormPage(
      title: 'Add from a file',
      commitLabel: _busy
          ? 'Checking'
          : kind == SharedKind.template
          ? 'Add the template'
          : check == null
          ? 'Check it'
          : 'Add',
      commitKey: const ValueKey('import-commit'),
      onCommit: _busy || empty || !_mapped ? null : _commit,
      missing: empty
          ? 'Choose a file, or paste what was shared.'
          : !_mapped
          ? 'Pick one of yours for each thing first.'
          : null,
      banners: [
        if (_error case final e?)
          OmniBanner.error(e, key: const ValueKey('import-error')),
      ],
      children: (context) => [
        Text(
          'An automation or a template someone shared. What it adds runs '
          'as theirs: a step that runs commands waits for your approval.',
          style: OmniText.captionOf(context),
        ),
        const SizedBox(height: OmniSpace.md),
        OmniButton(
          key: const ValueKey('import-pick'),
          label: 'Choose a file',
          icon: OmniIcons.upload,
          onPressed: _busy ? null : _pick,
        ),
        const SizedBox(height: OmniSpace.sm),
        OmniButton.ghost(
          key: const ValueKey('import-paste'),
          label: 'Paste',
          icon: OmniIcons.edit,
          onPressed: _busy ? null : _paste,
        ),
        const SizedBox(height: OmniSpace.md),
        TextField(
          key: const ValueKey('import-text'),
          controller: _text,
          minLines: 3,
          maxLines: 8,
          decoration: const InputDecoration(
            labelText: 'Or paste it here',
            alignLabelWithHint: true,
          ),
          onChanged: (_) => setState(() {
            _check = null;
            _things.clear();
            _error = null;
          }),
        ),
        if (!empty && kind == SharedKind.unknown)
          Padding(
            padding: const EdgeInsets.only(top: OmniSpace.sm),
            child: Text(
              'This does not look like an OmniFlow file.',
              key: const ValueKey('import-not-ours'),
              style: OmniText.captionOf(context),
            ),
          ),
        if (check != null) ..._preview(context, check, things),
      ],
    );
  }

  List<Widget> _preview(
    BuildContext context,
    ImportCheck check,
    List<Thing> things,
  ) => [
    OmniSectionHeader(
      check.form == 'scene' ? 'Adds a scene' : 'Adds an automation',
    ),
    OmniListRow(
      key: const ValueKey('import-name'),
      icon: OmniIcons.automations,
      title: check.name.isEmpty ? 'An automation' : check.name,
      subtitle: check.missing.isEmpty
          ? 'Everything it uses is here'
          : 'It uses ${check.missing.length} '
                '${check.missing.length == 1 ? 'thing' : 'things'} this home '
                'does not have',
      divider: false,
    ),
    for (final m in check.missing) ...[
      OmniSectionHeader('Instead of ${m.called}'),
      for (final t in _choicesFor(m, things))
        ChoiceRow(
          key: ValueKey('import-use-${m.id}-${t.id}'),
          title: t.name,
          subtitle: t.room,
          icon: t.icon,
          selected: _things[m.id] == t.id,
          onTap: () => setState(() => _things[m.id] = t.id),
        ),
    ],
  ];

  /// This home's things a missing one could be: of the same kind first,
  /// else any thing.
  static List<Thing> _choicesFor(MissingThing m, List<Thing> things) {
    final same = [
      for (final t in things)
        if (m.kind != null && t.json['category'] == m.kind) t,
    ];
    return same.isNotEmpty ? same : things;
  }
}

/// [json]'s `imported` flag: a template from a file, whose rule is saved
/// as someone else's.
bool importedTemplate(Json json) => json['imported'] == true;
