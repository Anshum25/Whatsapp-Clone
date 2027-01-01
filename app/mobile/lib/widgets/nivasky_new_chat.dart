import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/core.dart';
import '../api/exception.dart';
import '../api/model/model.dart';
import '../api/route/messages.dart';
import '../model/narrow.dart';
import '../model/nivasky_chats.dart';
import '../model/store.dart';
import 'nivasky_ui.dart';
import 'page.dart';
import 'store.dart';
import 'user.dart';

List<User> _colleagues(PerAccountStore store) => store.allUsers
  .where((user) => user.isActive && !user.isBot
    && user.userId != store.selfUserId && !store.isUserMuted(user.userId))
  .toList()
  ..sort((a, b) => a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()));

/// A title bar that turns into a search field.
class _SearchPage extends StatefulWidget {
  const _SearchPage({
    required this.title,
    this.subtitle,
    required this.builder,
    this.floatingActionButton,
  });

  final String title;
  final String? subtitle;
  final List<Widget> Function(BuildContext context, String query) builder;
  final Widget? floatingActionButton;

  @override
  State<_SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<_SearchPage> {
  bool _searching = false;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final colors = NvColors.of(context);
    return PopScope(
      canPop: !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() { _searching = false; _query = ''; });
      },
      child: Scaffold(
        backgroundColor: colors.paper,
        floatingActionButton: widget.floatingActionButton,
        appBar: AppBar(
          title: _searching
            ? TextField(
                autofocus: true,
                onChanged: (value) =>
                  setState(() => _query = value.trim().toLowerCase()),
                style: TextStyle(fontSize: 18, color: colors.ink),
                decoration: InputDecoration(border: InputBorder.none,
                  hintText: 'Search…', hintStyle: TextStyle(color: colors.muted)))
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.title, style: const TextStyle(height: 1.25)),
                if (widget.subtitle != null)
                  Text(widget.subtitle!, style: TextStyle(fontSize: 13, height: 1.3,
                    fontWeight: FontWeight.w400, color: colors.muted)),
              ]),
          actions: [
            if (!_searching)
              IconButton(tooltip: 'Search', icon: const Icon(Icons.search_rounded),
                onPressed: () => setState(() => _searching = true)),
          ]),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 90),
          children: widget.builder(context, _query))));
  }
}

class PersonTile extends StatelessWidget {
  const PersonTile({
    super.key,
    required this.user,
    this.subtitle,
    this.trailing,
    this.selected = false,
    required this.onTap,
    this.onLongPress,
  });

  final User user;
  final String? subtitle;
  final Widget? trailing;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    final subtitle = this.subtitle ?? store.getUserStatus(user.userId).text;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: Stack(clipBehavior: Clip.none, children: [
        Avatar(userId: user.userId, size: 44, borderRadius: 22, showPresence: false),
        if (selected)
          PositionedDirectional(end: -3, bottom: -3,
            child: CircleAvatar(radius: 11, backgroundColor: colors.paper,
              child: const CircleAvatar(radius: 9, backgroundColor: kNvBrand,
                child: Icon(Icons.check_rounded, size: 14, color: Colors.white)))),
      ]),
      title: Text(
        user.userId == store.selfUserId ? 'You' : store.userDisplayName(user.userId),
        maxLines: 1, overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 16.5, color: colors.ink)),
      subtitle: subtitle == null ? null : Text(subtitle,
        maxLines: 1, overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 14, color: colors.muted)),
      trailing: trailing,
      onTap: onTap,
      onLongPress: onLongPress);
  }
}

/// Everyone in the company, to start a chat with. Gives the chosen chat.
class NewChatPage extends StatelessWidget {
  const NewChatPage({super.key});

  static Route<Narrow> buildRoute({required BuildContext context}) =>
    MaterialAccountWidgetRoute(context: context, page: const NewChatPage());

  Future<void> _newGroup(BuildContext context) async {
    final group = await Navigator.push(context,
      NewGroupPage.buildRoute(context: context));
    if (group != null && context.mounted) Navigator.pop(context, group);
  }

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    final people = _colleagues(store);
    return _SearchPage(
      title: 'New chat',
      subtitle: people.length == 1 ? '1 contact' : '${people.length} contacts',
      builder: (context, query) => [
        if (query.isEmpty) ...[
          if (isNivaskyAdmin(store))
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              leading: const CircleAvatar(radius: 22, backgroundColor: kNvBrand,
                child: Icon(Icons.group_add_rounded, color: Colors.white)),
              title: Text('New group', style: TextStyle(fontSize: 16.5,
                fontWeight: FontWeight.w600, color: colors.ink)),
              onTap: () => _newGroup(context)),
          PersonTile(user: store.selfUser, subtitle: 'Message yourself',
            onTap: () => Navigator.pop<Narrow>(context,
              DmNarrow.withUser(store.selfUserId, selfUserId: store.selfUserId))),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Text('Contacts on NIVASKY',
              style: TextStyle(fontSize: 14, color: colors.muted))),
        ],
        for (final user in people)
          if (user.fullName.toLowerCase().contains(query))
            PersonTile(user: user,
              onTap: () => Navigator.pop<Narrow>(context,
                DmNarrow.withUser(user.userId, selfUserId: store.selfUserId))),
      ]);
  }
}

/// Choose people. Gives their IDs.
class PickPeoplePage extends StatefulWidget {
  const PickPeoplePage({super.key, required this.title, this.exclude = const {}});

  final String title;
  final Set<int> exclude;

  static Route<List<int>> buildRoute({
    required BuildContext context,
    required String title,
    Set<int> exclude = const {},
  }) => MaterialAccountWidgetRoute(context: context,
    page: PickPeoplePage(title: title, exclude: exclude));

  @override
  State<PickPeoplePage> createState() => _PickPeoplePageState();
}

class _PickPeoplePageState extends State<PickPeoplePage> {
  final _selected = <int>{};

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    final people = _colleagues(store)
      .where((user) => !widget.exclude.contains(user.userId)).toList();
    return _SearchPage(
      title: widget.title,
      subtitle: _selected.isEmpty ? 'Choose people'
        : '${_selected.length} of ${people.length} selected',
      floatingActionButton: _selected.isEmpty ? null : FloatingActionButton(
        tooltip: 'Continue',
        backgroundColor: kNvBrand,
        foregroundColor: Colors.white,
        onPressed: () => Navigator.pop(context, _selected.toList()),
        child: const Icon(Icons.arrow_forward_rounded)),
      builder: (context, query) => [
        if (people.isEmpty)
          Padding(padding: const EdgeInsets.all(40),
            child: Text('Everyone is already here', textAlign: TextAlign.center,
              style: TextStyle(color: colors.muted))),
        for (final user in people)
          if (user.fullName.toLowerCase().contains(query))
            PersonTile(user: user,
              selected: _selected.contains(user.userId),
              onTap: () => setState(() {
                if (!_selected.remove(user.userId)) _selected.add(user.userId);
              })),
      ]);
  }
}

/// Name a new group and choose its members. Gives the group's chat.
class NewGroupPage extends StatefulWidget {
  const NewGroupPage({super.key});

  static Route<Narrow> buildRoute({required BuildContext context}) =>
    MaterialAccountWidgetRoute(context: context, page: const NewGroupPage());

  @override
  State<NewGroupPage> createState() => _NewGroupPageState();
}

class _NewGroupPageState extends State<NewGroupPage> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _members = <int>[];
  bool _creating = false;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _pickMembers() async {
    final picked = await Navigator.push(context, PickPeoplePage.buildRoute(
      context: context, title: 'Add members', exclude: _members.toSet()));
    if (picked != null && mounted) setState(() => _members.addAll(picked));
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final store = PerAccountStoreWidget.of(context);
    setState(() => _creating = true);
    int? id;
    try {
      // The server would otherwise add people to an existing group.
      if (store.streamsByName.keys.any(
          (other) => other.toLowerCase() == name.toLowerCase())) {
        throw const _NameTakenException();
      }
      await store.connection.post<void>('createGroup', (_) {},
        'users/me/subscriptions', {
          'subscriptions': [{
            'name': name, 'description': _description.text.trim(),
          }],
          'principals': [store.selfUserId, ..._members],
          'invite_only': true,
          'history_public_to_subscribers': true,
        });
      id = await store.connection.get('getStreamId',
        (json) => json['stream_id'] as int,
        'get_stream_id', {'stream': RawParameter(name)});
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
        switch (e) {
          _NameTakenException() => 'There is already a group with this name.',
          ApiRequestException(:final message) => message,
          _ => 'Could not create the group.',
        })));
    }
    if (!mounted) return;
    if (id != null) {
      // Opening the chat needs the group's details, which arrive separately.
      for (var i = 0; i < 25 && !store.subscriptions.containsKey(id); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (!mounted) return;
      }
      if (mounted) Navigator.pop(context, ChannelNarrow(id));
      return;
    }
    setState(() => _creating = false);
  }

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    InputDecoration decoration(String label) => InputDecoration(
      labelText: label,
      labelStyle: TextStyle(color: colors.muted),
      floatingLabelStyle: TextStyle(color: colors.accent),
      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: colors.line)),
      focusedBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: colors.accent, width: 2)));

    return NvPage(title: 'New group', children: [
      NvSection(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
          child: Column(spacing: 12, children: [
            const CircleAvatar(radius: 42, backgroundColor: Color(0xffd4f4eb),
              child: Icon(Icons.groups_rounded, size: 48, color: Color(0xff117865))),
            TextField(controller: _name, autofocus: true, maxLength: 60,
              textCapitalization: TextCapitalization.words,
              style: TextStyle(color: colors.ink),
              onChanged: (_) => setState(() {}),
              decoration: decoration('Group name')),
            TextField(controller: _description, maxLines: null, maxLength: 1024,
              textCapitalization: TextCapitalization.sentences,
              style: TextStyle(color: colors.ink),
              decoration: decoration('Description (optional)')),
          ])),
      ]),
      NvSection(title: 'Members: ${_members.length + 1}', children: [
        NvTile(icon: Icons.person_add_alt_rounded, title: 'Add members',
          accent: true, onTap: _pickMembers),
        PersonTile(user: store.selfUser, onTap: null),
        for (final id in _members)
          if (store.getUser(id) case final user?)
            PersonTile(user: user, onTap: null,
              trailing: IconButton(tooltip: 'Remove', color: colors.muted,
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(() => _members.remove(id)))),
      ]),
      Padding(
        padding: const EdgeInsets.all(20),
        child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: kNvBrand,
            foregroundColor: Colors.white, minimumSize: const Size.fromHeight(50)),
          onPressed: _creating || _name.text.trim().isEmpty ? null : _create,
          child: Text(_creating ? 'Creating…' : 'Create group'))),
    ]);
  }
}

class _NameTakenException implements Exception {
  const _NameTakenException();
}

/// Choose where to send a copy of a message.
class ForwardPage extends StatefulWidget {
  const ForwardPage({super.key, required this.rawContent});

  final String rawContent;

  static Route<void> buildRoute({
    required BuildContext context,
    required String rawContent,
  }) => MaterialAccountWidgetRoute(context: context,
    page: ForwardPage(rawContent: rawContent));

  @override
  State<ForwardPage> createState() => _ForwardPageState();
}

class _ForwardPageState extends State<ForwardPage> {
  final _selected = <Narrow>{};
  bool _sending = false;

  List<Narrow> _targets(PerAccountStore store) {
    final latest = latestChannelMessages(store);
    final recent = store.recentDmConversationsView.map;
    final chats = <Narrow, int>{
      for (final MapEntry(key: dm, :value) in recent.entries)
        if (dm.otherRecipientIds.map(store.getUser).every(
            (user) => user != null && user.isActive && !user.isBot))
          dm: value,
      for (final sub in store.subscriptions.values)
        if (!sub.isArchived
            && store.selfCanSendMessage(inChannel: sub, byDate: DateTime.now()))
          ChannelNarrow(sub.streamId): latest[sub.streamId]?.id ?? 0,
    };
    for (final user in [store.selfUser, ..._colleagues(store)]) {
      chats.putIfAbsent(
        DmNarrow.withUser(user.userId, selfUserId: store.selfUserId), () => 0);
    }
    return chats.keys.toList()..sort((a, b) {
      final byTime = chats[b]!.compareTo(chats[a]!);
      return byTime != 0 ? byTime : chatName(store, a).compareTo(chatName(store, b));
    });
  }

  Future<void> _send() async {
    final store = PerAccountStoreWidget.of(context);
    final content = forwardedMarkdown(widget.rawContent);
    setState(() => _sending = true);
    final sent = await tryAction(context, failure: 'Could not forward the message.', () async {
      for (final narrow in _selected.toList()) {
        await store.sendMessage(content: content, destination: switch (narrow) {
          ChannelNarrow(:final channelId) =>
            StreamDestination(channelId, mainTopic(store, channelId)),
          _ => (narrow as DmNarrow).destination,
        });
        // If a later chat fails, trying again must not repeat this one.
        _selected.remove(narrow);
      }
    });
    if (!mounted) return;
    if (sent) {
      Navigator.pop(context);
    } else {
      setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    final targets = _targets(store);
    return _SearchPage(
      title: 'Forward to…',
      subtitle: _selected.isEmpty ? null : '${_selected.length} selected',
      floatingActionButton: _selected.isEmpty ? null : FloatingActionButton(
        tooltip: 'Send',
        backgroundColor: kNvBrand,
        foregroundColor: Colors.white,
        onPressed: _sending ? null : _send,
        child: _sending
          ? const SizedBox.square(dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
          : const Icon(Icons.send_rounded)),
      builder: (context, query) => [
        for (final narrow in targets)
          if (chatName(store, narrow).toLowerCase().contains(query))
            CheckboxListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              activeColor: kNvBrand,
              checkboxShape: const CircleBorder(),
              secondary: ChatAvatar(narrow: narrow, size: 44),
              title: Text(chatName(store, narrow),
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16.5, color: colors.ink)),
              value: _selected.contains(narrow),
              onChanged: _sending ? null : (_) => setState(() {
                if (!_selected.remove(narrow)) _selected.add(narrow);
              })),
      ]);
  }
}
