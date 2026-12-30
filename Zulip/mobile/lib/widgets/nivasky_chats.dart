import 'package:material_ui/material_ui.dart';

import '../api/model/model.dart';
import '../model/narrow.dart';
import 'icons.dart';
import 'message_list.dart';
import 'new_dm_sheet.dart';
import 'recent_dm_conversations.dart';
import 'store.dart';

const _brand = Color(0xff007c70);

class NivaskyChats extends StatefulWidget {
  const NivaskyChats({super.key});

  @override
  State<NivaskyChats> createState() => _NivaskyChatsState();
}

typedef _Chat = ({Narrow narrow, String name, bool group, int count, int last});

class _NivaskyChatsState extends State<NivaskyChats> {
  String query = '';
  String filter = 'All';
  Narrow? selected;

  void open(Narrow narrow, bool wide) {
    if (wide) {
      setState(() => selected = narrow);
    } else {
      Navigator.push(
        context,
        MessageListPage.buildRoute(context: context, narrow: narrow),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final dms = store.recentDmConversationsView;
    final unread = store.unreads;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 850;
        final colors = Theme.of(context).colorScheme;
        final sidebar = ListenableBuilder(
          listenable: Listenable.merge([store, dms, unread]),
          builder: (context, _) {
            final rows = <_Chat>[];
            for (final dm in dms.sorted) {
              if (store.shouldMuteDmConversation(dm)) continue;
              final ids = dm.otherRecipientIds;
              rows.add((
                narrow: dm,
                group: ids.length > 1,
                name: ids.isEmpty
                    ? store.selfUser.fullName
                    : ids.map((id) => store.userDisplayName(id)).join(', '),
                count: unread.countInDmNarrow(dm),
                last: dms.map[dm] ?? 0,
              ));
            }
            final latest = <int, int>{};
            for (final message in store.messages.values) {
              if (message is StreamMessage &&
                  message.id > (latest[message.streamId] ?? 0)) {
                latest[message.streamId] = message.id;
              }
            }
            for (final sub in store.subscriptions.values) {
              rows.add((
                narrow: ChannelNarrow(sub.streamId),
                group: true,
                name: sub.name,
                count: unread.countInChannel(sub.streamId),
                last: latest[sub.streamId] ?? 0,
              ));
            }
            rows.removeWhere(
              (r) =>
                  !r.name.toLowerCase().contains(query) ||
                  (filter == 'Unread' && r.count == 0) ||
                  (filter == 'Groups' && !r.group) ||
                  (filter == 'Direct' && r.group),
            );
            rows.sort(
              (a, b) => a.last == b.last
                  ? a.name.compareTo(b.name)
                  : b.last.compareTo(a.last),
            );
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 10, 0),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Chats',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton.filled(
                        tooltip: 'New chat',
                        icon: const Icon(ZulipIcons.plus),
                        style: IconButton.styleFrom(
                          backgroundColor: _brand,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => showNewDmSheet(context, (dm) {
                          Navigator.pop(context);
                          open(dm, wide);
                        }),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: TextField(
                    onChanged: (value) =>
                        setState(() => query = value.trim().toLowerCase()),
                    decoration: InputDecoration(
                      hintText: 'Search chats and groups',
                      filled: true,
                      isDense: true,
                      prefixIcon: const Icon(ZulipIcons.search),
                      border: OutlineInputBorder(
                        borderSide: BorderSide.none,
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Wrap(
                    children: [
                      for (final label in ['All', 'Unread', 'Direct', 'Groups'])
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: ChoiceChip(
                            label: Text(label),
                            labelPadding: const EdgeInsets.symmetric(
                              horizontal: 6,
                            ),
                            padding: EdgeInsets.zero,
                            showCheckmark: false,
                            selectedColor: _brand,
                            labelStyle: TextStyle(
                              fontSize: 13,
                              color: filter == label
                                  ? Colors.white
                                  : colors.onSurface,
                            ),
                            selected: filter == label,
                            onSelected: (_) => setState(() => filter = label),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: rows.isEmpty
                      ? Center(
                          child: Text(
                            filter == 'Unread'
                                ? 'No unread chats'
                                : 'No matching chats',
                          ),
                        )
                      : ListView.builder(
                          itemCount: rows.length,
                          itemBuilder: (context, index) {
                            final row = rows[index];
                            final narrow = row.narrow;
                            return ListTile(
                              selected: wide && selected == narrow,
                              selectedTileColor: _brand.withValues(alpha: 0.14),
                              leading: narrow is DmNarrow
                                  ? DmConversationAvatar(
                                      narrow: narrow,
                                      backgroundColor: colors.surface,
                                    )
                                  : const CircleAvatar(
                                      backgroundColor: Color(0xffd4f4eb),
                                      child: Icon(
                                        ZulipIcons.two_person,
                                        color: _brand,
                                      ),
                                    ),
                              title: Text(
                                row.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                row.group
                                    ? 'Group conversation'
                                    : 'Direct message',
                              ),
                              trailing: row.count > 0
                                  ? Badge(
                                      backgroundColor: _brand,
                                      textColor: Colors.white,
                                      label: Text('${row.count}'),
                                    )
                                  : null,
                              onTap: () => open(narrow, wide),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        );
        if (!wide) return sidebar;
        return Row(
          children: [
            SizedBox(width: 330, child: sidebar),
            const VerticalDivider(width: 1),
            Expanded(
              child: selected == null
                  ? const Center(
                      child: Text('Select a chat to start messaging'),
                    )
                  : MessageListPage(
                      key: ValueKey(selected),
                      initNarrow: selected!,
                    ),
            ),
          ],
        );
      },
    );
  }
}
