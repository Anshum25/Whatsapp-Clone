import 'package:material_ui/material_ui.dart';

import '../api/model/model.dart';
import '../model/narrow.dart';
import '../model/nivasky_chats.dart';
import '../model/store.dart';
import 'action_sheet.dart';
import 'actions.dart';
import 'message_list.dart';
import 'nivasky_new_chat.dart';
import 'nivasky_ui.dart';
import 'store.dart';

/// The chat list, and on wide screens the open chat beside it.
///
/// With [channels] this lists the channels to follow instead.
class NivaskyChats extends StatefulWidget {
  const NivaskyChats({super.key, this.channels = false});

  final bool channels;

  @override
  State<NivaskyChats> createState() => _NivaskyChatsState();
}

typedef _Chat = ({
  Narrow narrow,
  String name,
  bool group,
  bool pinned,
  bool muted,
  int count,
  int lastId,
});

class _NivaskyChatsState extends State<NivaskyChats> with PerAccountStoreAwareStateMixin {
  String query = '';
  String filter = 'All';
  Narrow? selected;
  PerAccountStore? _store;

  @override
  void onNewStore() {
    final store = PerAccountStoreWidget.of(context);
    _store = store;
    if (widget.channels) return; // The chats page already fetches these.
    fetchLatestMessages(store,
      isCancelled: () => !mounted || !identical(store, _store),
    ).whenComplete(() {
      if (mounted) setState(() {});
    });
  }

  void open(Narrow narrow, bool wide) {
    if (wide) {
      setState(() => selected = narrow);
    } else {
      Navigator.push(context,
        MessageListPage.buildRoute(context: context, narrow: narrow));
    }
  }

  Future<void> _startChat(bool wide) async {
    final narrow = await Navigator.push(context,
      NewChatPage.buildRoute(context: context));
    if (narrow != null && mounted) open(narrow, wide);
  }

  List<_Chat> _chats(PerAccountStore store, Map<int, Message> latest) {
    final rows = <_Chat>[];
    if (!widget.channels) {
      for (final dm in store.recentDmConversationsView.sorted) {
        if (store.shouldMuteDmConversation(dm) || _isWelcomeBot(store, dm)) continue;
        rows.add((
          narrow: dm,
          name: chatName(store, dm),
          group: dm.otherRecipientIds.length > 1,
          pinned: false,
          muted: false,
          count: store.unreads.countInDmNarrow(dm),
          lastId: store.recentDmConversationsView.map[dm] ?? 0,
        ));
      }
    }
    for (final sub in store.subscriptions.values) {
      if (sub.isArchived || (sub.isBroadcast == true) != widget.channels) continue;
      rows.add((
        narrow: ChannelNarrow(sub.streamId),
        name: sub.name,
        group: true,
        pinned: sub.pinToTop,
        muted: sub.isMuted,
        count: store.unreads.countInChannelNarrow(sub.streamId),
        lastId: latest[sub.streamId]?.id ?? 0,
      ));
    }
    rows.removeWhere((row) =>
      !row.name.toLowerCase().contains(query)
      || (filter == 'Unread' && row.count == 0)
      || (filter == 'Groups' && !row.group)
      || (filter == 'Direct' && row.group));
    rows.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return a.lastId == b.lastId
        ? a.name.compareTo(b.name) : b.lastId.compareTo(a.lastId);
    });
    return rows;
  }

  static bool _isWelcomeBot(PerAccountStore store, DmNarrow dm) {
    if (dm.otherRecipientIds.length != 1) return false;
    final user = store.getUser(dm.otherRecipientIds.single);
    return user != null && user.isBot && user.email.startsWith('welcome-bot@');
  }

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 850;
      final sidebar = ListenableBuilder(
        listenable: Listenable.merge([
          store, store.recentDmConversationsView, store.unreads, store.newestMessage]),
        builder: (context, _) => _buildList(context, store, wide));
      if (!wide) return sidebar;
      return Row(children: [
        SizedBox(width: 380, child: sidebar),
        const VerticalDivider(width: 1),
        Expanded(
          child: selected == null
            ? const ChatWallpaper(
                child: Center(child: Text('Select a chat to start messaging')))
            : MessageListPage(key: ValueKey(selected), initNarrow: selected!)),
      ]);
    });
  }

  Widget _buildList(BuildContext context, PerAccountStore store, bool wide) {
    final colors = NvColors.of(context);
    final latest = latestChannelMessages(store);
    final rows = _chats(store, latest);
    final toFollow = [
      if (widget.channels)
        for (final channel in store.streams.values)
          if (channel.isBroadcast == true
              && channel is! Subscription && !channel.isArchived
              && channel.name.toLowerCase().contains(query))
            channel,
    ]..sort((a, b) => a.name.compareTo(b.name));

    return Material(
      color: colors.paper,
      child: Stack(children: [
        CustomScrollView(slivers: [
          SliverToBoxAdapter(child: _buildSearch(colors)),
          if (!widget.channels)
            SliverToBoxAdapter(child: _buildFilters(colors)),
          if (rows.isEmpty && toFollow.isEmpty)
            SliverFillRemaining(hasScrollBody: false,
              child: Center(child: Text(
                filter == 'Unread' ? 'No unread chats'
                  : widget.channels ? 'No channels yet'
                  : query.isEmpty ? 'No chats yet' : 'Nothing found',
                style: TextStyle(color: colors.muted)))),
          SliverList.builder(itemCount: rows.length, itemBuilder: (context, i) {
            final row = rows[i];
            return _ChatRow(
              chat: row,
              message: store.messages[row.lastId],
              selected: wide && selected == row.narrow,
              onTap: () => open(row.narrow, wide));
          }),
          if (toFollow.isNotEmpty)
            SliverToBoxAdapter(child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text('Find channels to follow',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600,
                  color: colors.ink)))),
          SliverList.builder(itemCount: toFollow.length, itemBuilder: (context, i) {
            final channel = toFollow[i];
            final narrow = ChannelNarrow(channel.streamId);
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              leading: ChatAvatar(narrow: narrow, size: 50),
              title: Text(channel.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 17, color: colors.ink)),
              trailing: OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: colors.accent,
                  side: BorderSide(color: colors.accent)),
                onPressed: () => ZulipAction.subscribeToChannel(context,
                  channelId: channel.streamId),
                child: const Text('Follow')),
              onTap: () => open(narrow, wide));
          }),
          // Keep the last chat clear of the button.
          const SliverToBoxAdapter(child: SizedBox(height: 88)),
        ]),
        if (!widget.channels)
          PositionedDirectional(end: 16, bottom: 16,
            child: FloatingActionButton(
              tooltip: 'New chat',
              backgroundColor: kNvBrand,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              onPressed: () => _startChat(wide),
              child: const Icon(Icons.add_comment_rounded))),
      ]));
  }

  Widget _buildSearch(NvColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: TextField(
        onChanged: (value) => setState(() => query = value.trim().toLowerCase()),
        style: TextStyle(fontSize: 16, color: colors.ink),
        decoration: InputDecoration(
          hintText: widget.channels ? 'Search channels' : 'Search chats and groups',
          hintStyle: TextStyle(color: colors.muted),
          filled: true,
          fillColor: colors.soft,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          prefixIcon: Icon(Icons.search, color: colors.muted),
          border: OutlineInputBorder(
            borderSide: BorderSide.none,
            borderRadius: BorderRadius.circular(28)))));
  }

  Widget _buildFilters(NvColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: Wrap(spacing: 8, children: [
        for (final label in ['All', 'Unread', 'Direct', 'Groups'])
          ChoiceChip(
            label: Text(label),
            labelPadding: const EdgeInsets.symmetric(horizontal: 4),
            visualDensity: VisualDensity.compact,
            showCheckmark: false,
            backgroundColor: colors.paper,
            selectedColor: colors.active,
            side: BorderSide(color: filter == label ? colors.active : colors.line),
            shape: const StadiumBorder(),
            labelStyle: TextStyle(fontSize: 14, fontWeight: FontWeight.w500,
              color: filter == label ? colors.accent : colors.muted),
            selected: filter == label,
            onSelected: (_) => setState(() => filter = label)),
      ]));
  }
}

class _ChatRow extends StatelessWidget {
  const _ChatRow({
    required this.chat,
    required this.message,
    required this.selected,
    required this.onTap,
  });

  final _Chat chat;
  final Message? message;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    final message = this.message;
    final unread = chat.count > 0;

    final String preview;
    bool mine = false;
    if (message == null || store.isUserMuted(message.senderId)) {
      preview = chat.group ? 'Tap to open this group' : 'Tap to open this chat';
    } else {
      mine = message.senderId == store.selfUserId;
      final sender = !mine && chat.group && !isBroadcast(store, chat.narrow)
        ? '${store.senderDisplayName(message).split(' ').first}: ' : '';
      preview = sender + messagePreview(message);
    }

    return InkWell(
      onTap: onTap,
      onLongPress: () {
        switch (chat.narrow) {
          case ChannelNarrow(:final channelId):
            showChannelActionSheet(context, channelId: channelId);
          case DmNarrow() && final narrow:
            showDmActionSheet(context, narrow: narrow);
          default:
        }
      },
      child: Container(
        color: selected ? colors.active : null,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(children: [
          ChatAvatar(narrow: chat.narrow, size: 50),
          const SizedBox(width: 14),
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 3,
            children: [
              Row(children: [
                Expanded(child: Text(chat.name,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 17, height: 1.25, color: colors.ink,
                    fontWeight: FontWeight.w600))),
                if (message != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 8),
                    child: Text(formatChatTime(store, context, message.timestamp),
                      style: TextStyle(fontSize: 12.5,
                        color: unread ? colors.accent : colors.muted,
                        fontWeight: unread ? FontWeight.w600 : FontWeight.w400))),
              ]),
              Row(children: [
                if (mine)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 3),
                    child: Icon(Icons.done_rounded, size: 17, color: colors.muted)),
                Expanded(child: Text(preview,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, height: 1.3, color: colors.muted))),
                if (chat.muted)
                  Icon(Icons.notifications_off_outlined, size: 17, color: colors.muted),
                if (chat.pinned)
                  Icon(Icons.push_pin_outlined, size: 17, color: colors.muted),
                if (unread)
                  Container(
                    margin: const EdgeInsetsDirectional.only(start: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    constraints: const BoxConstraints(minWidth: 21, minHeight: 21),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: chat.muted ? colors.muted : kNvBrand,
                      borderRadius: BorderRadius.circular(11)),
                    child: Text(chat.count > 99 ? '99+' : '${chat.count}',
                      style: const TextStyle(fontSize: 12, height: 1.1,
                        color: Colors.white, fontWeight: FontWeight.w600))),
              ]),
            ])),
        ])));
  }
}

/// The number of unread messages in chats, or in channels.
int countUnread(PerAccountStore store, {required bool channels}) {
  int count = channels ? 0 : store.unreads.countInDms();
  for (final sub in store.subscriptions.values) {
    if ((sub.isBroadcast == true) == channels && !sub.isMuted) {
      count += store.unreads.countInChannelNarrow(sub.streamId);
    }
  }
  return count;
}
