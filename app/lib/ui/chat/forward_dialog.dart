import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hanashi_protocol/hanashi_protocol.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/local/database.dart';
import '../../data/models.dart';
import '../../state/providers.dart';
import '../theme/hanashi_theme.dart';
import '../widgets/avatar.dart';
import '../widgets/emoji_text.dart';

/// Asks which chats to forward [message] to, forwards it there and says so.
Future<void> forwardMessage(BuildContext context, ChatMessage message) async {
  final count = await showDialog<int>(
    context: context,
    builder: (_) => ForwardDialog(message: message),
  );
  if (count == null || !context.mounted) return;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(count == 1 ? 'Forwarded' : 'Forwarded to $count chats')));
}

/// The chats to forward a message to, newest first, and a message of the
/// user's own to go after it. Pops with how many chats it went to.
class ForwardDialog extends ConsumerStatefulWidget {
  const ForwardDialog({super.key, required this.message});

  final ChatMessage message;

  @override
  ConsumerState<ForwardDialog> createState() => _ForwardDialogState();
}

class _ForwardDialogState extends ConsumerState<ForwardDialog> {
  final _search = TextEditingController();
  final _note = TextEditingController();
  final _chosen = <String>{};
  var _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    _note.dispose();
    super.dispose();
  }

  bool get _ready => !_busy && _chosen.isNotEmpty;

  void _toggle(String id, bool on) => setState(() => on ? _chosen.add(id) : _chosen.remove(id));

  Future<void> _send() async {
    if (!_ready) return;
    final chosen = [..._chosen];
    final note = _note.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    final repository = ref.read(chatRepositoryProvider);
    try {
      await Future.wait([
        for (final id in chosen) repository.forward(widget.message.id, id, note: note.isEmpty ? null : note),
      ]);
      if (mounted) Navigator.pop(context, chosen.length);
    } on Exception catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not forward the message: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final contacts = ref.watch(contactsProvider).value ?? const <String, ContactState>{};
    final chats = [
      for (final c in ref.watch(conversationsProvider).value ?? const <ConversationSummary>[])
        // Not to someone the user blocked.
        if (c.conversation.isGroup || contacts[c.avatarId] != ContactState.blocked) c,
    ];
    final query = _search.text.trim().toLowerCase();
    final shown = [
      for (final c in chats)
        if (c.title.toLowerCase().contains(query) ||
            (c.conversation.isDirect && c.avatarId.toLowerCase().contains(query)))
          c,
    ];
    final secondary = TextStyle(color: context.palette.textSecondary);

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Forward', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              _Forwarding(envelope: widget.message.envelope),
              const SizedBox(height: 4),
              TextField(
                key: const Key('forward-search'),
                controller: _search,
                decoration: const InputDecoration(hintText: 'Search chats', prefixIcon: Icon(Icons.search)),
              ),
              Flexible(
                child: shown.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(chats.isEmpty ? 'No chats to forward to.' : 'No chats match.', style: secondary),
                      )
                    : ListView(
                        shrinkWrap: true,
                        children: [
                          for (final c in shown)
                            CheckboxListTile(
                              key: ValueKey('forward-to-${c.id}'),
                              value: _chosen.contains(c.id),
                              onChanged: _busy ? null : (on) => _toggle(c.id, on ?? false),
                              secondary: Avatar(id: c.avatarId, label: c.title, picture: c.picture, size: 36),
                              title: EmojiText(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                c.conversation.isGroup ? '${c.conversation.members.length} members' : c.avatarId,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: secondary,
                              ),
                              controlAffinity: ListTileControlAffinity.trailing,
                            ),
                        ],
                      ),
              ),
              TextField(
                key: const Key('forward-note'),
                controller: _note,
                enabled: !_busy,
                minLines: 1,
                maxLines: 3,
                // Enter forwards, as it sends in the composer.
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(hintText: 'Add a message (optional)'),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    key: const Key('forward-error'),
                    style: TextStyle(color: context.palette.failed),
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('forward-send'),
                    onPressed: _ready ? _send : null,
                    child: Text(_chosen.length > 1 ? 'Forward to ${_chosen.length}' : 'Forward'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The message being forwarded, in short, as a reply quotes it.
class _Forwarding extends StatelessWidget {
  const _Forwarding({required this.envelope});

  final Envelope envelope;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('forward-preview'),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(color: context.palette.listBackground, borderRadius: BorderRadius.circular(4)),
    child: IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(width: 3, color: context.palette.replyAccent),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 7),
              child: EmojiText(
                AppDatabase.quotePreview(envelope),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                emojis: envelope.messageType == MessageType.text ? envelope.emojis : const {},
                style: TextStyle(fontSize: 13.5, height: 1.3, color: context.palette.textPrimary),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
