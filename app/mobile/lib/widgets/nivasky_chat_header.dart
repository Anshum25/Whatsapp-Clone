import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';

import '../api/model/model.dart';
import '../model/narrow.dart';
import '../model/nivasky_chats.dart';
import '../model/store.dart';
import 'actions.dart';
import 'nivasky_info.dart';
import 'nivasky_tools.dart';
import 'nivasky_ui.dart';
import 'store.dart';

/// The bar above an open chat: who it is with, calls, and a menu.
class ChatHeader extends StatefulWidget implements PreferredSizeWidget {
  const ChatHeader({super.key, required this.narrow, required this.destination});

  /// The chat, as a [DmNarrow] or [ChannelNarrow].
  final Narrow narrow;

  /// Where messages and calls from this chat go.
  final SendableNarrow destination;

  @override
  Size get preferredSize => const Size.fromHeight(60);

  @override
  State<ChatHeader> createState() => _ChatHeaderState();
}

class _ChatHeaderState extends State<ChatHeader> with PerAccountStoreAwareStateMixin {
  // "last seen" and "online" depend on the time.
  Timer? _timer;

  @override
  void onNewStore() {
    _timer ??= Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
    if (widget.narrow case ChannelNarrow(:final channelId)) _fetchMembers(channelId);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _fetchMembers(int channelId) async {
    final store = PerAccountStoreWidget.of(context);
    try {
      await fetchGroupMembers(store, channelId);
    } catch (_) {
      // The header then shows no member names.
    }
    if (mounted) setState(() {});
  }

  String? _subtitle(PerAccountStore store) {
    final typing = store.typingStatus.typistIdsInNarrow(widget.destination)
      .whereNot(store.isUserMuted).toList();
    final narrow = widget.narrow;
    final isPair = narrow is DmNarrow && narrow.otherRecipientIds.length == 1;
    if (typing.isNotEmpty) {
      return isPair ? 'typing…'
        : typing.length == 1
          ? '${store.userDisplayName(typing.single).split(' ').first} is typing…'
          : '${typing.length} people are typing…';
    }
    String names(Iterable<int> ids) => [
      ...ids.where((id) => id != store.selfUserId)
        .map((id) => store.userDisplayName(id).split(' ').first),
      'You',
    ].join(', ');
    switch (narrow) {
      case DmNarrow(otherRecipientIds: []):
        return 'Message yourself';
      case DmNarrow(otherRecipientIds: [final userId]):
        return formatLastSeen(store, context, userId);
      case DmNarrow(:final allRecipientIds):
        return names(allRecipientIds);
      case ChannelNarrow(:final channelId):
        final members = knownGroupMembers(store, channelId);
        if (members == null) return 'Tap here for group info';
        return isBroadcast(store, narrow)
          ? '${members.length} ${members.length == 1 ? 'follower' : 'followers'}'
          : names(members);
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    final narrow = widget.narrow;
    final broadcast = isBroadcast(store, narrow);
    final channel = narrow is ChannelNarrow ? store.subscriptions[narrow.channelId] : null;
    void openInfo() => openChatInfo(context, narrow);

    return AppBar(
      toolbarHeight: widget.preferredSize.height,
      backgroundColor: colors.paper,
      shape: Border(bottom: BorderSide(color: colors.line)),
      titleSpacing: Navigator.of(context).canPop() ? 0 : 16,
      centerTitle: false,
      title: InkWell(
        onTap: openInfo,
        child: Tooltip(
          message: 'Chat info',
          excludeFromSemantics: true,
          child: Row(children: [
            ChatAvatar(narrow: narrow, size: 40),
            const SizedBox(width: 10),
            Expanded(child: ListenableBuilder(
              listenable: Listenable.merge([store.typingStatus, store.presence]),
              builder: (context, _) {
                final subtitle = _subtitle(store);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(chatName(store, narrow),
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 17.5, height: 1.3,
                        fontWeight: FontWeight.w600, color: colors.ink)),
                    if (subtitle != null)
                      Text(subtitle,
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, height: 1.3,
                          fontWeight: FontWeight.w400,
                          color: subtitle == 'online' || subtitle.endsWith('…')
                            ? colors.accent : colors.muted)),
                  ]);
              })),
          ]))),
      actions: [
        if (!broadcast && !Platform.isIOS)
          for (final voice in [false, true])
            IconButton(
              tooltip: voice ? 'Voice call' : 'Video call',
              visualDensity: VisualDensity.compact,
              icon: Icon(voice ? Icons.call_outlined : Icons.videocam_outlined),
              onPressed: () => startLanCall(context, widget.destination, voice)),
        PopupMenuButton<VoidCallback>(
          tooltip: 'More options',
          icon: const Icon(Icons.more_vert_rounded),
          onSelected: (action) => action(),
          itemBuilder: (_) => [
            PopupMenuItem(value: openInfo,
              child: Text(switch (narrow) {
                DmNarrow(otherRecipientIds: [] || [_]) => 'View contact',
                _ => broadcast ? 'Channel info' : 'Group info',
              })),
            PopupMenuItem(
              value: () => Navigator.push(context,
                ChatMediaPage.buildRoute(context: context, narrow: narrow)),
              child: const Text('Media, links and docs')),
            if (channel != null)
              PopupMenuItem(
                value: () => ZulipAction.updateSubscriptionSettings(context,
                  channelId: channel.streamId,
                  property: SubscriptionProperty.isMuted,
                  value: !channel.isMuted,
                  errorDialogTitle: 'Could not change notifications'),
                child: Text(channel.isMuted
                  ? 'Unmute notifications' : 'Mute notifications')),
          ]),
      ]);
  }
}
