import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart';

import '../api/model/model.dart';
import '../api/model/narrow.dart';
import '../api/route/messages.dart';
import 'narrow.dart';
import 'store.dart';

/// The name a chat is listed under.
String chatName(PerAccountStore store, Narrow narrow) {
  switch (narrow) {
    case DmNarrow(otherRecipientIds: []):
      return '${store.selfUser.fullName} (You)';
    case DmNarrow(:final otherRecipientIds):
      return otherRecipientIds.map(store.userDisplayName).join(', ');
    case ChannelNarrow(:final channelId) || TopicNarrow(:final channelId):
      return store.streams[channelId]?.name ?? 'Group';
    default:
      return 'NIVASKY';
  }
}

/// Whether this chat is a channel, where only admins post.
bool isBroadcast(PerAccountStore store, Narrow narrow) => switch (narrow) {
  ChannelNarrow(:final channelId) || TopicNarrow(:final channelId) =>
    store.streams[channelId]?.isBroadcast == true,
  _ => false,
};

/// The topic that a group's messages go to; people see only the group.
TopicName mainTopic(PerAccountStore store, int channelId) => TopicName(
  store.effectiveTopicsPolicy(channelId) == ChannelTopicsPolicy.disableEmptyTopic
    ? 'General' : '');

final _previews = Expando<({String content, String text})>();

/// One line of plain text for the chat list, like "📷 Photo".
String messagePreview(Message message) {
  final cached = _previews[message];
  if (cached != null && cached.content == message.content) return cached.text;
  final text = _computePreview(message.content);
  _previews[message] = (content: message.content, text: text);
  return text;
}

String _computePreview(String content) {
  final body = parseFragment(content);

  // An answer shows its own text, not the quote above it.
  final blocks = body.children.toList();
  if (blocks.length > 1
      && blocks[1].localName == 'blockquote'
      && blocks[0].querySelector('.user-mention.silent') != null) {
    blocks[0].remove();
    blocks[1].remove();
  }

  final first = body.children.firstOrNull;
  if (first?.localName == 'p' && first!.text.trim() == '\u{21AA} Forwarded') {
    first.remove();
  }

  final hasImage = body.querySelector('img:not(.emoji)') != null;
  final files = body.querySelectorAll('a').where(
    (link) => (link.attributes['href'] ?? '').contains('/user_uploads/')).toList();
  for (final emoji in body.querySelectorAll('.emoji')) {
    final code = RegExp(r'emoji-([0-9a-f-]+)').firstMatch(emoji.className)?.group(1);
    if (code == null) continue;
    emoji.replaceWith(dom.Text(String.fromCharCodes(
      code.split('-').map((part) => int.tryParse(part, radix: 16)).nonNulls)));
  }
  for (final node in body.querySelectorAll('.message_inline_image, .message_embed')) {
    node.remove();
  }
  if (hasImage) {
    for (final file in files) {
      file.remove();
    }
  }

  final text = (body.text ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
  if (hasImage) return '📷 ${text.isEmpty ? 'Photo' : text}';
  if (files.isNotEmpty) return '📎 ${text.isEmpty ? 'File' : text}';
  return text.isEmpty ? 'Message' : text;
}

/// The newest message we know of in each group and channel.
Map<int, Message> latestChannelMessages(PerAccountStore store) {
  final latest = <int, Message>{};
  for (final message in store.messages.values) {
    if (message is! StreamMessage) continue;
    final old = latest[message.streamId];
    if (old == null || old.id < message.id) latest[message.streamId] = message;
  }
  return latest;
}

/// Get the last message of each chat, for the chat list.
///
/// Chats whose message can't be fetched go without a preview.
Future<void> fetchLatestMessages(PerAccountStore store, {
  required bool Function() isCancelled,
}) async {
  Future<void> fetch(ApiNarrow narrow, int count) async {
    final result = await getMessages(store.connection, narrow: narrow,
      anchor: AnchorCode.newest, numBefore: count, numAfter: 0,
      allowEmptyTopicName: true);
    if (isCancelled()) return;
    store.reconcileMessages(result.messages);
  }

  try {
    await fetch([], 200);
    if (isCancelled()) return;
    final withMessage = latestChannelMessages(store).keys.toSet();
    final missing = <Narrow>[
      for (final MapEntry(:key, :value) in store.recentDmConversationsView.map.entries)
        if (store.messages[value] == null) key,
      for (final id in store.subscriptions.keys)
        if (!withMessage.contains(id)) ChannelNarrow(id),
    ];
    // Older chats need a request each.
    for (final narrow in missing.take(30)) {
      await fetch(narrow.apiEncode(), 1);
      if (isCancelled()) return;
    }
  } catch (_) {
    // The list works without previews; the next connection tries again.
  }
}

final _members = Expando<Map<int, List<int>>>();

/// The members of a group, as far as we've fetched them.
List<int>? knownGroupMembers(PerAccountStore store, int channelId) =>
  _members[store]?[channelId];

Future<List<int>> fetchGroupMembers(PerAccountStore store, int channelId) async {
  final result = await store.connection.get('getSubscribers',
    (data) => (data['subscribers'] as List<dynamic>).cast<int>(),
    'streams/$channelId/members', null);
  final sorted = result.sortedBy((id) => store.userDisplayName(id).toLowerCase());
  (_members[store] ??= {})[channelId] = sorted;
  return sorted;
}

// As on the web, in nivasky_attachments.ts and nivasky_reply.ts.
final _quote = RegExp(
  r'^@_\*\*([^\n|]+)\|(\d+)\*\*[^\n]*\n(`{3,})quote\n([\s\S]*?)\n\3(?:\n+|$)');

const _forwarded = '\u{21AA} *Forwarded*\n\n';

/// What this person wrote or forwarded, without what they were answering.
String ownMarkdown(String rawContent) {
  final content = rawContent.replaceFirst(_quote, '');
  return content.startsWith(_forwarded)
    ? content.substring(_forwarded.length) : content;
}

String forwardedMarkdown(String rawContent) {
  // Forwarding must not notify the people mentioned in the original.
  return _forwarded + ownMarkdown(rawContent)
    .replaceAll('@**', '@_**')
    .replaceAllMapped(RegExp(r'@\*(?=[^*])'), (_) => '@_*');
}

final _markdownUpload = RegExp(r'!?\[([^\]]*)\]\([^)]*user_uploads[^)]*\)');
final _imageName = RegExp(r'\.(?:png|jpe?g|gif|webp|heic|bmp)$', caseSensitive: false);

/// One line of plain text for Markdown that the server hasn't rendered yet.
String markdownPreview(String rawContent) => markdownUploadNames(rawContent)
  .replaceAll(RegExp(r'\*\*|__|~~|^> ?', multiLine: true), '')
  .trim().replaceAll(RegExp(r'\s+'), ' ');

/// Markdown with names in place of its links to files.
String markdownUploadNames(String rawContent) =>
  rawContent.replaceAllMapped(_markdownUpload, (match) =>
    _imageName.hasMatch(match[1]!) ? '📷 Photo' : '📎 ${match[1]}');

/// What a message answers, shown in a box above its own text.
typedef QuotedMessage = ({String name, int? senderId, int? messageId, String preview});

final _quotes = Expando<({String content, QuotedMessage? quote})>();

/// The message that [message] answers, if it is a reply.
///
/// In a reply, the first two blocks of the content are this quote.
QuotedMessage? quotedMessageOf(Message message) {
  final cached = _quotes[message];
  if (cached != null && cached.content == message.content) return cached.quote;
  final quote = _parseQuote(message.content);
  _quotes[message] = (content: message.content, quote: quote);
  return quote;
}

QuotedMessage? _parseQuote(String content) {
  if (!content.contains('<blockquote>')) return null;
  final blocks = parseFragment(content).children;
  if (blocks.length < 2 || blocks[1].localName != 'blockquote') return null;
  final mention = blocks[0].querySelector('.user-mention.silent');
  if (mention == null || blocks[0].children.firstOrNull != mention) return null;
  final link = blocks[0].querySelector('a')?.attributes['href'] ?? '';
  final messageId = RegExp(r'/near/(\d+)').firstMatch(link)?.group(1);
  if (messageId == null) return null;
  return (
    name: mention.text,
    senderId: int.tryParse(mention.attributes['data-user-id'] ?? ''),
    messageId: int.parse(messageId),
    preview: _computePreview(blocks[1].innerHtml),
  );
}

/// As [quotedMessageOf], for a message that is still being sent.
QuotedMessage? quoteInMarkdown(String rawContent) {
  final match = _quote.firstMatch(rawContent);
  if (match == null) return null;
  return (
    name: match[1]!,
    senderId: int.tryParse(match[2]!),
    messageId: null,
    preview: markdownPreview(match[4]!),
  );
}

bool isForwardedMarkdown(String rawContent) => rawContent.startsWith(_forwarded);

/// Which of the user's own messages in a chat were read.
///
/// The server doesn't announce this, so it is asked again while the chat
/// is open and the newest message is unread.
class ReadTicks extends ChangeNotifier {
  ReadTicks(this.store, this.narrow) {
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => check());
  }

  final PerAccountStore store;
  final Narrow narrow;
  late final Timer _timer;
  bool _checking = false;
  bool _disposed = false;

  /// This message and the user's messages before it were read.
  int _readUpTo = 0;

  bool isRead(int messageId) => messageId <= _readUpTo;

  Future<void> check() async {
    if (_checking || _disposed || !store.realmEnableReadReceipts) return;
    final ids = [
      for (final message in store.messages.values)
        if (message.senderId == store.selfUserId
            && message.id > _readUpTo
            && narrow.containsMessage(message) == true)
          message.id,
    ]..sort((a, b) => b - a);
    if (ids.isEmpty) return;
    _checking = true;
    try {
      // People who read a message also read the ones before it.
      for (final id in ids.take(4)) {
        final readers = (await getReadReceipts(store.connection, messageId: id)).userIds;
        if (_disposed) return;
        if (readers.length < _requiredReaders()) continue;
        _readUpTo = id;
        notifyListeners();
        break;
      }
    } catch (_) {
      // The ticks stay as they are until the next check.
    } finally {
      _checking = false;
    }
  }

  int _requiredReaders() {
    final others = switch (narrow) {
      DmNarrow(:final otherRecipientIds) => otherRecipientIds.length,
      ChannelNarrow(:final channelId) =>
        (knownGroupMembers(store, channelId)?.length ?? 2) - 1,
      _ => 1,
    };
    return others < 1 ? 1 : others;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer.cancel();
    super.dispose();
  }
}
