import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:html/parser.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/core.dart';
import '../api/model/model.dart';
import '../api/model/narrow.dart';
import '../api/route/channels.dart';
import '../api/route/messages.dart';
import '../model/content.dart';
import '../model/internal_link.dart';
import '../model/narrow.dart';
import '../model/nivasky_chats.dart';
import '../model/store.dart';
import 'actions.dart';
import 'content.dart';
import 'message_list.dart';
import 'nivasky_new_chat.dart';
import 'nivasky_tools.dart';
import 'nivasky_ui.dart';
import 'page.dart';
import 'profile.dart';
import 'store.dart';
import 'user.dart';

/// Open the page about a person or a group.
void openChatInfo(BuildContext context, Narrow narrow) {
  final store = PerAccountStoreWidget.of(context);
  final page = switch (narrow) {
    DmNarrow(:final otherRecipientIds) when otherRecipientIds.length < 2 =>
      ProfilePage(userId: otherRecipientIds.firstOrNull ?? store.selfUserId),
    TopicNarrow(:final channelId) =>
      GroupInfoPage(narrow: ChannelNarrow(channelId)),
    _ => GroupInfoPage(narrow: narrow),
  };
  unawaited(Navigator.push(context,
    MaterialAccountWidgetRoute<void>(context: context, page: page)));
}

/// Where messages to [narrow] go.
SendableNarrow destinationOf(PerAccountStore store, Narrow narrow) => switch (narrow) {
  ChannelNarrow(:final channelId) =>
    TopicNarrow(channelId, mainTopic(store, channelId)),
  _ => narrow as SendableNarrow,
};

/// The picture, name and quick actions at the top of an info page.
class InfoHeader extends StatelessWidget {
  const InfoHeader({
    super.key,
    required this.narrow,
    this.title,
    this.subtitles = const [],
    this.onPhotoTap,
    this.photoBadge,
    this.actions = const [],
  });

  final Narrow narrow;
  final String? title;
  final List<String> subtitles;
  final VoidCallback? onPhotoTap;
  final IconData? photoBadge;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    return NvSection(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
        child: Column(children: [
          GestureDetector(
            onTap: onPhotoTap,
            child: Stack(children: [
              ChatAvatar(narrow: narrow, size: 116),
              if (photoBadge != null)
                PositionedDirectional(end: 0, bottom: 0,
                  child: CircleAvatar(radius: 19, backgroundColor: colors.paper,
                    child: CircleAvatar(radius: 17, backgroundColor: kNvBrand,
                      foregroundColor: Colors.white,
                      child: Icon(photoBadge, size: 18)))),
            ])),
          const SizedBox(height: 12),
          Text(title ?? chatName(store, narrow), textAlign: TextAlign.center,
            style: TextStyle(fontSize: 23, height: 1.3,
              fontWeight: FontWeight.w600, color: colors.ink)),
          for (final subtitle in subtitles)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: SelectableText(subtitle, textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, height: 1.35, color: colors.muted))),
          if (actions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 18),
              child: Row(spacing: 10, children: [
                for (final action in actions) Expanded(child: action),
              ])),
        ])),
    ]);
  }
}

class InfoAction extends StatelessWidget {
  const InfoAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = NvColors.of(context);
    return Material(
      color: colors.paper,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colors.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Column(spacing: 5, children: [
            Icon(icon, color: colors.accent),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, color: colors.ink)),
          ]))));
  }
}

/// Message, call and search buttons for a chat.
List<Widget> chatInfoActions(BuildContext context, Narrow narrow) {
  final store = PerAccountStoreWidget.of(context);
  return [
    InfoAction(icon: Icons.chat_outlined, label: 'Message',
      onTap: () {
        // Return to the chat if this page was opened from it.
        var found = false;
        Navigator.popUntil(context, (route) {
          found = found || (route is MaterialAccountWidgetRoute
            && route.page is MessageListPage
            && (route.page as MessageListPage).initNarrow == narrow);
          return found || route.isFirst;
        });
        if (!found) {
          unawaited(Navigator.push(context,
            MessageListPage.buildRoute(context: context, narrow: narrow)));
        }
      }),
    if (!Platform.isIOS && !isBroadcast(store, narrow))
      for (final voice in [true, false])
        InfoAction(
          icon: voice ? Icons.call_outlined : Icons.videocam_outlined,
          label: voice ? 'Audio' : 'Video',
          onTap: () => startLanCall(context, destinationOf(store, narrow), voice)),
  ];
}

Future<String?> _askText(BuildContext context, {
  required String title,
  required String initial,
  required int maxLength,
  bool multiline = false,
  bool allowEmpty = false,
}) async {
  var value = initial;
  final result = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextFormField(
        initialValue: initial,
        autofocus: true,
        maxLength: maxLength,
        maxLines: multiline ? 5 : 1,
        minLines: 1,
        onChanged: (newValue) => value = newValue),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context),
          child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, value.trim()),
          child: const Text('Save')),
      ]));
  if (result == null || result == initial || (result.isEmpty && !allowEmpty)) return null;
  return result;
}

Future<void> editOwnName(BuildContext context) async {
  final store = PerAccountStoreWidget.of(context);
  final name = await _askText(context, title: 'Your name',
    initial: store.selfUser.fullName, maxLength: 100);
  if (name == null || !context.mounted) return;
  await tryAction(context, failure: 'Could not change your name.', () =>
    store.connection.patch<void>('updateName', (_) {}, 'settings',
      {'full_name': RawParameter(name)}));
}

Future<void> changeOwnPhoto(BuildContext context) async {
  final store = PerAccountStoreWidget.of(context);
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
      for (final (key, label, icon) in [
        ('view', 'View photo', Icons.person_outline_rounded),
        ('camera', 'Take photo', Icons.photo_camera_outlined),
        ('gallery', 'Choose from gallery', Icons.photo_library_outlined),
      ])
        NvTile(icon: icon, title: label, onTap: () => Navigator.pop(sheet, key)),
      NvTile(icon: Icons.delete_outline_rounded, title: 'Remove photo',
        danger: true, onTap: () => Navigator.pop(sheet, 'remove')),
    ])));
  if (choice == null || !context.mounted) return;
  if (choice == 'view') return openPhoto(context, store.selfUserId);
  await tryAction(context, failure: 'Could not change your photo.', () async {
    if (choice == 'remove') {
      await store.connection.delete<void>('removeAvatar', (_) {}, 'users/me/avatar', null);
      return;
    }
    final image = await ImagePicker().pickImage(
      source: choice == 'camera' ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 1024, maxHeight: 1024, imageQuality: 90);
    if (image == null) return;
    await store.connection.postFileFromStream<void>('setAvatar', (_) {},
      'users/me/avatar', image.openRead(), await image.length(),
      filename: image.name);
  });
}

/// Show someone's picture on the whole screen.
void openPhoto(BuildContext context, int userId) {
  unawaited(Navigator.push(context, MaterialAccountWidgetRoute<void>(
    context: context, page: _PhotoPage(userId: userId))));
}

class _PhotoPage extends StatelessWidget {
  const _PhotoPage({required this.userId});

  final int userId;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white,
        title: Text(store.userDisplayName(userId, replaceIfMuted: false),
          style: const TextStyle(fontSize: 19, color: Colors.white))),
      body: LayoutBuilder(builder: (context, constraints) => InteractiveViewer(
        maxScale: 5,
        child: Center(child: SizedBox.square(
          dimension: constraints.biggest.shortestSide,
          child: AvatarImage(userId: userId, replaceIfMuted: false,
            size: constraints.biggest.shortestSide))))));
  }
}

/// The newest pictures of a chat, and the way to all its media.
class MediaSection extends StatefulWidget {
  const MediaSection({super.key, required this.narrow});

  final Narrow narrow;

  @override
  State<MediaSection> createState() => _MediaSectionState();
}

class _MediaSectionState extends State<MediaSection> with PerAccountStoreAwareStateMixin {
  ChatMedia? _media;

  @override
  void onNewStore() async {
    final store = PerAccountStoreWidget.of(context);
    try {
      final media = await ChatMedia.fetch(store, widget.narrow);
      if (mounted) setState(() => _media = media);
    } catch (_) {
      // The page that this opens says what went wrong.
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = NvColors.of(context);
    final media = _media;
    void open() => Navigator.push(context,
      ChatMediaPage.buildRoute(context: context, narrow: widget.narrow));
    return NvSection(children: [
      NvTile(icon: Icons.perm_media_outlined, title: 'Media, links and docs',
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (media != null) Text('${media.count}',
            style: TextStyle(fontSize: 14, color: colors.muted)),
          Icon(Icons.chevron_right_rounded, color: colors.muted),
        ]),
        onTap: open),
      if (media != null && media.images.isNotEmpty)
        SizedBox(height: 92,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            itemCount: media.images.take(10).length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (context, i) => ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SquareImage(message: media.images[i].message,
                node: media.images[i].node, size: 80)))),
    ]);
  }
}

typedef _SharedLink = ({Message message, String url, String title});

/// The pictures, files and links in the newest messages of a chat.
class ChatMedia {
  final images = <({Message message, ImageNode node})>[];
  final files = <_SharedLink>[];
  final links = <_SharedLink>[];

  int get count => images.length + files.length + links.length;

  static Future<ChatMedia> fetch(PerAccountStore store, Narrow narrow) async {
    final result = await getMessages(store.connection,
      narrow: [...narrow.apiEncode(), ApiNarrowHas('link')],
      anchor: AnchorCode.newest, numBefore: 200, numAfter: 0,
      allowEmptyTopicName: true);
    final media = ChatMedia();
    for (final message in result.messages.reversed) {
      media._add(message);
    }
    return media;
  }

  void _add(Message message) {
    final imageNames = <String>{};
    final content = parseMessageContent(message);
    if (content is ZulipContent) {
      for (final node in content.nodes) {
        if (node is! ImagePreviewNodeList) continue;
        for (final image in node.imagePreviews) {
          images.add((message: message, node: image));
          final original = image.originalSrc;
          if (original != null) imageNames.add(original.split('/').last);
        }
      }
    }

    final seen = <String>{};
    final body = parseFragment(message.content);
    for (final quote in body.querySelectorAll('blockquote, .message_inline_image, .message_embed')) {
      quote.remove();
    }
    for (final link in body.querySelectorAll('a')) {
      final url = link.attributes['href'] ?? '';
      // Links within NIVASKY, as in replies, aren't shared links.
      if (url.isEmpty || url.startsWith('#') || url.contains('/#narrow')) continue;
      if (!seen.add(url)) continue;
      final text = link.text.trim();
      if (url.contains('/user_uploads/')) {
        final name = url.split('/').last;
        if (imageNames.contains(name)) continue;
        files.add((message: message, url: url, title: text.isEmpty ? name : text));
      } else {
        links.add((message: message, url: url, title: text.isEmpty ? url : text));
      }
    }
  }
}

/// All pictures, files and links of a chat.
class ChatMediaPage extends StatefulWidget {
  const ChatMediaPage({super.key, required this.narrow});

  final Narrow narrow;

  static Route<void> buildRoute({
    required BuildContext context,
    required Narrow narrow,
  }) => MaterialAccountWidgetRoute(context: context,
    page: ChatMediaPage(narrow: narrow));

  @override
  State<ChatMediaPage> createState() => _ChatMediaPageState();
}

class _ChatMediaPageState extends State<ChatMediaPage> with PerAccountStoreAwareStateMixin {
  Future<ChatMedia>? _media;

  @override
  void onNewStore() {
    _media = ChatMedia.fetch(PerAccountStoreWidget.of(context), widget.narrow);
  }

  Widget _empty(String text) => Center(child: Padding(
    padding: const EdgeInsets.all(40),
    child: Text(text, textAlign: TextAlign.center,
      style: TextStyle(fontSize: 16, color: NvColors.of(context).muted))));

  Widget _buildImages(ChatMedia media) {
    if (media.images.isEmpty) return _empty('No photos yet');
    return LayoutBuilder(builder: (context, constraints) {
      final columns = (constraints.maxWidth / 130).ceil().clamp(3, 8);
      return GridView.builder(
        padding: const EdgeInsets.all(3),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns, mainAxisSpacing: 3, crossAxisSpacing: 3),
        itemCount: media.images.length,
        itemBuilder: (context, i) => SquareImage(
          message: media.images[i].message, node: media.images[i].node,
          size: constraints.maxWidth / columns));
    });
  }

  Widget _buildList(List<_SharedLink> items, IconData icon, String empty) {
    if (items.isEmpty) return _empty(empty);
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (context, i) {
        final item = items[i];
        return ListTile(
          leading: CircleAvatar(backgroundColor: colors.active,
            foregroundColor: colors.accent, child: Icon(icon, size: 21)),
          title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 16, color: colors.ink)),
          subtitle: Text(
            '${store.senderDisplayName(item.message)}'
            ' · ${formatChatTime(store, context, item.message.timestamp)}',
            style: TextStyle(fontSize: 13.5, color: colors.muted)),
          onTap: () => openMessageLink(context, item.url));
      });
  }

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    return DefaultTabController(length: 3, child: Scaffold(
      backgroundColor: colors.paper,
      appBar: AppBar(
        title: Text(chatName(store, widget.narrow)),
        bottom: TabBar(
          labelColor: colors.accent,
          unselectedLabelColor: colors.muted,
          indicatorColor: colors.accent,
          dividerColor: colors.line,
          tabs: const [Tab(text: 'Media'), Tab(text: 'Docs'), Tab(text: 'Links')])),
      body: FutureBuilder(future: _media, builder: (context, snapshot) {
        if (snapshot.hasError) return _empty('Could not load. Check your connection.');
        final media = snapshot.data;
        if (media == null) {
          return Center(child: CircularProgressIndicator(color: colors.accent));
        }
        return TabBarView(children: [
          _buildImages(media),
          _buildList(media.files, Icons.insert_drive_file_outlined, 'No docs yet'),
          _buildList(media.links, Icons.link_rounded, 'No links yet'),
        ]);
      })));
  }
}

/// The groups that the user shares with someone.
class CommonGroups extends StatefulWidget {
  const CommonGroups({super.key, required this.userId});

  final int userId;

  @override
  State<CommonGroups> createState() => _CommonGroupsState();
}

class _CommonGroupsState extends State<CommonGroups> with PerAccountStoreAwareStateMixin {
  List<int> _groups = [];

  @override
  void onNewStore() async {
    final store = PerAccountStoreWidget.of(context);
    final ids = store.subscriptions.values
      .where((sub) => sub.isBroadcast != true && !sub.isArchived)
      .map((sub) => sub.streamId).take(25).toList();
    final shared = await Future.wait(ids.map((id) async {
      try {
        final members = knownGroupMembers(store, id)
          ?? await fetchGroupMembers(store, id);
        return members.contains(widget.userId);
      } catch (_) {
        return false;
      }
    }));
    if (!mounted) return;
    setState(() => _groups = [
      for (final (i, id) in ids.indexed) if (shared[i]) id,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    final groups = _groups.where(store.subscriptions.containsKey).toList();
    if (groups.isEmpty) return const SizedBox.shrink();
    return NvSection(
      title: groups.length == 1 ? '1 group in common' : '${groups.length} groups in common',
      children: [
        for (final id in groups)
          ListTile(
            leading: ChatAvatar(narrow: ChannelNarrow(id), size: 42),
            title: Text(chatName(store, ChannelNarrow(id)),
              style: TextStyle(fontSize: 16.5, color: colors.ink)),
            onTap: () => Navigator.push(context, MessageListPage.buildRoute(
              context: context, narrow: ChannelNarrow(id)))),
      ]);
  }
}

/// A group or channel: its picture, description, media, settings and members.
class GroupInfoPage extends StatefulWidget {
  const GroupInfoPage({super.key, required this.narrow});

  /// A [ChannelNarrow], or a [DmNarrow] with several people.
  final Narrow narrow;

  @override
  State<GroupInfoPage> createState() => _GroupInfoPageState();
}

class _GroupInfoPageState extends State<GroupInfoPage> with PerAccountStoreAwareStateMixin {
  List<int>? _members;
  bool _failed = false;
  String _query = '';

  @override
  void onNewStore() {
    final store = PerAccountStoreWidget.of(context);
    switch (widget.narrow) {
      case DmNarrow(:final allRecipientIds):
        _members = allRecipientIds;
      case ChannelNarrow(:final channelId):
        _members = knownGroupMembers(store, channelId);
        _fetchMembers();
      default:
    }
  }

  Future<void> _fetchMembers() async {
    final channelId = (widget.narrow as ChannelNarrow).channelId;
    try {
      final members = await fetchGroupMembers(PerAccountStoreWidget.of(context), channelId);
      if (mounted) setState(() { _members = members; _failed = false; });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _addMembers(ZulipStream channel) async {
    final store = PerAccountStoreWidget.of(context);
    final ids = await Navigator.push(context, PickPeoplePage.buildRoute(
      context: context, title: 'Add members', exclude: {...?_members}));
    if (ids == null || !mounted) return;
    await tryAction(context, failure: 'Could not add the members.', () async {
      await subscribeToChannel(store.connection,
        subscriptions: [channel.name], principals: ids);
      await _fetchMembers();
    });
  }

  void _showMemberMenu(ZulipStream? channel, User user, {required bool canRemove}) async {
    final store = PerAccountStoreWidget.of(context);
    final name = user.fullName;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        NvTile(icon: Icons.chat_outlined, title: 'Message $name',
          onTap: () => Navigator.pop(sheet, 'message')),
        NvTile(icon: Icons.person_outline_rounded, title: 'View $name',
          onTap: () => Navigator.pop(sheet, 'view')),
        if (canRemove)
          NvTile(icon: Icons.person_remove_outlined, title: 'Remove $name',
            danger: true, onTap: () => Navigator.pop(sheet, 'remove')),
      ])));
    if (choice == null || !mounted) return;
    final dm = DmNarrow.withUser(user.userId, selfUserId: store.selfUserId);
    switch (choice) {
      case 'message':
        unawaited(Navigator.push(context,
          MessageListPage.buildRoute(context: context, narrow: dm)));
      case 'view':
        openChatInfo(context, dm);
      case 'remove':
        if (!await confirm(context, title: 'Remove $name?',
            message: '$name will no longer get messages from “${channel!.name}”.',
            action: 'Remove')) {
          return;
        }
        if (!mounted) return;
        await tryAction(context, failure: 'Could not remove $name.', () async {
          await unsubscribeFromChannel(store.connection,
            subscriptions: [channel.name], principals: [user.userId]);
          await _fetchMembers();
        });
    }
  }

  Future<void> _update(ZulipStream channel, Map<String, String> changes) =>
    tryAction(context, failure: 'Could not save the change.', () =>
      PerAccountStoreWidget.of(context).connection.patch<void>(
        'updateGroup', (_) {}, 'streams/${channel.streamId}', {
          for (final MapEntry(:key, :value) in changes.entries)
            key: RawParameter(value),
        }));

  Future<void> _exit(ZulipStream channel, String kind) async {
    final store = PerAccountStoreWidget.of(context);
    if (!await confirm(context, title: 'Exit “${channel.name}”?',
        message: 'You will stop getting its messages.'
          '${channel.inviteOnly ? ' Only an admin can add you again.' : ''}',
        action: 'Exit $kind')) {
      return;
    }
    if (!mounted) return;
    final left = await tryAction(context, failure: 'Could not exit the $kind.', () =>
      unsubscribeFromChannel(store.connection, subscriptions: [channel.name]));
    if (left && mounted) Navigator.popUntil(context, (route) => route.isFirst);
  }

  Future<void> _openPermissions(ZulipStream channel) async {
    final store = PerAccountStoreWidget.of(context);
    final url = store.realmUrl.replace(
      fragment: groupSettingsFragment(channel.streamId, channel.name, 'permissions'));
    await tryAction(context, failure: 'Could not open NIVASKY in the browser.', () async {
      if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
        throw PlatformException(code: 'not opened');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    final narrow = widget.narrow;
    final channel = switch (narrow) {
      ChannelNarrow(:final channelId) => store.streams[channelId],
      _ => null,
    };
    final sub = channel is Subscription ? channel : null;
    final isChannel = isBroadcast(store, narrow);
    final kind = isChannel ? 'channel' : 'group';
    final canManage = channel != null && isNivaskyAdmin(store);

    // Like WhatsApp: you first, then the admins, then the others.
    int rank(int id) => id == store.selfUserId ? 0
      : store.getUser(id)?.role.isAtLeast(UserRole.administrator) == true ? 1 : 2;
    final members = [...?_members]..sort((a, b) => rank(a).compareTo(rank(b)));
    final shown = members.where((id) =>
      store.userDisplayName(id).toLowerCase().contains(_query)).toList();
    final count = _members == null ? null
      : '${members.length} ${isChannel ? 'follower' : 'member'}${members.length == 1 ? '' : 's'}';

    return NvPage(
      title: isChannel ? 'Channel info' : 'Group info',
      actions: [
        if (canManage)
          IconButton(tooltip: 'Edit name', icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              final name = await _askText(context, title: 'Name of this $kind',
                initial: channel.name, maxLength: 60);
              if (name != null && mounted) await _update(channel, {'new_name': name});
            }),
      ],
      children: [
        InfoHeader(
          narrow: narrow,
          subtitles: [[isChannel ? 'Channel' : 'Group', ?count].join(' · ')],
          actions: channel != null && sub == null ? const []
            : chatInfoActions(context, narrow)),
        if (channel != null && (channel.description.isNotEmpty || canManage))
          NvSection(children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              title: Text(
                channel.description.isEmpty ? 'Add $kind description' : channel.description,
                style: TextStyle(fontSize: 16,
                  color: channel.description.isEmpty ? colors.accent : colors.ink)),
              subtitle: channel.dateCreated == 0 ? null : Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Created ${DateFormat.yMMMd().format(
                    DateTime.fromMillisecondsSinceEpoch(channel.dateCreated * 1000))}',
                  style: TextStyle(fontSize: 13.5, color: colors.muted))),
              onTap: !canManage ? null : () async {
                final text = await _askText(context, title: 'Description',
                  initial: channel.description, maxLength: 1024,
                  multiline: true, allowEmpty: true);
                if (text != null && mounted) await _update(channel, {'description': text});
              }),
          ]),
        if (channel == null || sub != null) MediaSection(narrow: narrow),
        if (sub != null)
          NvSection(children: [
            _SwitchTile(
              icon: Icons.notifications_off_outlined,
              title: 'Mute notifications',
              value: sub.isMuted,
              onChanged: (value) => ZulipAction.updateSubscriptionSettings(context,
                channelId: sub.streamId, property: SubscriptionProperty.isMuted,
                value: value, errorDialogTitle: 'Could not change notifications')),
            _SwitchTile(
              icon: Icons.push_pin_outlined,
              title: 'Pin to the top',
              value: sub.pinToTop,
              onChanged: (value) => ZulipAction.updateSubscriptionSettings(context,
                channelId: sub.streamId, property: SubscriptionProperty.pinToTop,
                value: value, errorDialogTitle: 'Could not pin this $kind')),
            if (canManage)
              NvTile(icon: Icons.admin_panel_settings_outlined,
                title: 'Admins & permissions',
                subtitle: 'Opens NIVASKY in the browser',
                onTap: () => _openPermissions(sub)),
          ]),
        NvSection(title: count ?? (_failed ? 'Could not load the members' : 'Loading members…'),
          children: [
            if (canManage && sub != null)
              NvTile(icon: Icons.person_add_alt_rounded, title: 'Add members',
                accent: true, onTap: () => _addMembers(sub)),
            if (members.length > 10)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: TextField(
                  onChanged: (value) =>
                    setState(() => _query = value.trim().toLowerCase()),
                  style: TextStyle(fontSize: 16, color: colors.ink),
                  decoration: InputDecoration(
                    hintText: 'Search members',
                    hintStyle: TextStyle(color: colors.muted),
                    prefixIcon: Icon(Icons.search_rounded, color: colors.muted),
                    isDense: true, filled: true, fillColor: colors.soft,
                    border: OutlineInputBorder(borderSide: BorderSide.none,
                      borderRadius: BorderRadius.circular(24))))),
            for (final id in shown)
              if (store.getUser(id) case final user?)
                PersonTile(
                  user: user,
                  trailing: !user.role.isAtLeast(UserRole.administrator) ? null
                    : Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(color: colors.active,
                          borderRadius: BorderRadius.circular(5)),
                        child: Text('Admin', style: TextStyle(fontSize: 12,
                          color: colors.accent))),
                  onTap: id == store.selfUserId ? null
                    : () => _showMemberMenu(channel, user, canRemove: canManage)),
          ]),
        if (sub != null)
          NvSection(children: [
            NvTile(icon: Icons.logout_rounded, title: 'Exit $kind', danger: true,
              onTap: () => _exit(sub, kind)),
          ]),
      ]);
  }
}

class _SwitchTile extends StatelessWidget {
  const _SwitchTile({
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => NvTile(icon: icon, title: title,
    trailing: Switch(value: value, activeTrackColor: kNvBrand, onChanged: onChanged),
    onTap: () => onChanged(!value));
}

/// Ask before something that is hard to undo.
Future<bool> confirm(BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async => await showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(title),
    content: Text(message),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false),
        child: const Text('Cancel')),
      TextButton(
        style: TextButton.styleFrom(foregroundColor: NvColors.danger),
        onPressed: () => Navigator.pop(context, true),
        child: Text(action)),
    ])) ?? false;
