import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/model/model.dart';
import '../generated/l10n/zulip_localizations.dart';
import '../model/content.dart';
import '../model/narrow.dart';
import 'actions.dart';
import 'app_bar.dart';
import 'content.dart';
import 'nivasky_info.dart';
import 'nivasky_ui.dart';
import 'page.dart';
import 'set_status.dart';
import 'store.dart';
import 'text.dart';
import 'user.dart';

class _TextStyles {
  static TextStyle customProfileFieldLabel(BuildContext context) =>
    const TextStyle(fontSize: 15)
      .merge(weightVariableTextStyle(context, wght: 700));

  static const customProfileFieldText = TextStyle(fontSize: 15);
}

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key, required this.userId});

  final int userId;

  static AccountRoute<void> buildRoute({int? accountId, BuildContext? context,
      required int userId}) {
    return MaterialAccountWidgetRoute(accountId: accountId, context: context,
      page: ProfilePage(userId: userId));
  }

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final user = store.getUser(userId);
    if (user == null) {
      return const _ProfileErrorPage();
    }
    return userId == store.selfUserId
      ? _OwnProfile(user: user) : _ContactInfo(user: user);
  }
}

/// The user's own page, where they change their photo, name and about.
class _OwnProfile extends StatelessWidget {
  const _OwnProfile({required this.user});

  final User user;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final status = store.getUserStatus(user.userId);
    final email = user.deliveryEmail;
    final edit = Icon(Icons.edit_outlined, size: 20, color: NvColors.of(context).accent);
    return NvPage(title: 'Profile', children: [
      InfoHeader(
        narrow: DmNarrow.withUser(user.userId, selfUserId: store.selfUserId),
        title: user.fullName,
        onPhotoTap: () => changeOwnPhoto(context),
        photoBadge: Icons.photo_camera_rounded),
      NvSection(children: [
        NvTile(icon: Icons.person_outline_rounded, title: 'Name',
          subtitle: user.fullName, trailing: edit,
          onTap: () => editOwnName(context)),
        NvTile(icon: Icons.info_outline_rounded, title: 'About',
          subtitle: status.text ?? 'Tell your team what you’re up to', trailing: edit,
          onTap: () => Navigator.push(context,
            SetStatusPage.buildRoute(context: context, oldStatus: status))),
        if (email != null)
          NvTile(icon: Icons.mail_outline_rounded, title: 'Email', subtitle: email),
        NvTile(icon: Icons.badge_outlined, title: 'Role',
          subtitle: roleToLabel(user.role, ZulipLocalizations.of(context))),
      ]),
      _ProfileDataTable(profileData: user.profileData),
    ]);
  }
}

/// The page about a colleague.
class _ContactInfo extends StatelessWidget {
  const _ContactInfo({required this.user});

  final User user;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    final userId = user.userId;
    final narrow = DmNarrow.withUser(userId, selfUserId: store.selfUserId);
    final about = store.getUserStatus(userId).text;
    final email = user.deliveryEmail;
    final name = store.userDisplayName(userId, replaceIfMuted: false);
    final isBlocked = store.isUserMuted(userId);

    return NvPage(title: 'Contact info', children: [
      ListenableBuilder(listenable: store.presence, builder: (context, _) => InfoHeader(
        narrow: narrow,
        title: name,
        subtitles: [?email, ?formatLastSeen(store, context, userId)],
        onPhotoTap: () => openPhoto(context, userId),
        actions: user.isActive ? chatInfoActions(context, narrow) : const [])),
      NvSection(children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
          title: Text(about ?? 'Hey there! I am using NIVASKY.',
            style: TextStyle(fontSize: 16, color: colors.ink)),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('About', style: TextStyle(fontSize: 13.5, color: colors.muted)))),
      ]),
      MediaSection(narrow: narrow),
      NvSection(children: [
        NvTile(icon: Icons.badge_outlined, title: 'Role',
          subtitle: roleToLabel(user.role, ZulipLocalizations.of(context))),
        if (email != null)
          NvTile(icon: Icons.mail_outline_rounded, title: 'Copy email', subtitle: email,
            onTap: () => PlatformActions.copyWithPopup(context: context,
              data: ClipboardData(text: email),
              successContent: const Text('Email copied'))),
      ]),
      _ProfileDataTable(profileData: user.profileData),
      CommonGroups(userId: userId),
      NvSection(children: [
        NvTile(
          icon: Icons.block_rounded,
          title: isBlocked ? 'Unmute $name' : 'Mute $name',
          danger: !isBlocked,
          onTap: () => _toggleMuted(context, isMuted: isBlocked)),
      ]),
    ]);
  }

  Future<void> _toggleMuted(BuildContext context, {required bool isMuted}) async {
    final store = PerAccountStoreWidget.of(context);
    if (!isMuted && !await confirm(context, title: 'Mute ${user.fullName}?',
        message: 'You won’t get notifications from them, and their messages '
          'will be hidden. They won’t be told.',
        action: 'Mute')) {
      return;
    }
    if (!context.mounted) return;
    await tryAction(context, failure: 'Could not save the change.', () {
      final path = 'users/me/muted_users/${user.userId}';
      return isMuted
        ? store.connection.delete<void>('unmuteUser', (_) {}, path, null)
        : store.connection.post<void>('muteUser', (_) {}, path, null);
    });
  }
}

class _ProfileErrorPage extends StatelessWidget {
  const _ProfileErrorPage();

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    return Scaffold(
      appBar: ZulipAppBar(title: Text(zulipLocalizations.errorDialogTitle)),
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error),
              const SizedBox(width: 4),
              Text(zulipLocalizations.errorCouldNotShowUserProfile),
            ]))));
  }
}

String roleToLabel(UserRole role, ZulipLocalizations zulipLocalizations) {
  return switch (role) {
    UserRole.owner => zulipLocalizations.userRoleOwner,
    UserRole.administrator => zulipLocalizations.userRoleAdministrator,
    UserRole.moderator => zulipLocalizations.userRoleModerator,
    UserRole.member => zulipLocalizations.userRoleMember,
    UserRole.guest => zulipLocalizations.userRoleGuest,
    UserRole.unknown => zulipLocalizations.userRoleUnknown,
  };
}

class _ProfileDataTable extends StatelessWidget {
  const _ProfileDataTable({required this.profileData});

  final Map<int, ProfileFieldUserData>? profileData;

  static T? _tryDecode<T, U>(T Function(U) fromJson, String data) {
    try {
      return fromJson(jsonDecode(data) as U);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Widget? _buildCustomProfileFieldValue(BuildContext context, String value, CustomProfileField realmField) {
    final store = PerAccountStoreWidget.of(context);

    switch (realmField.type) {
      case CustomProfileFieldType.link:
        return _LinkWidget(url: value, text: value);

      case CustomProfileFieldType.choice:
        final choiceFieldData = _tryDecode(CustomProfileFieldChoiceDataItem.parseFieldDataChoices, realmField.fieldData);
        if (choiceFieldData == null) return null;
        final choiceItem = choiceFieldData[value];
        return (choiceItem == null) ? null : _TextWidget(text: choiceItem.text);

      case CustomProfileFieldType.externalAccount:
        final externalAccountFieldData = _tryDecode(CustomProfileFieldExternalAccountData.fromJson, realmField.fieldData);
        if (externalAccountFieldData == null) return null;
        final urlPattern = externalAccountFieldData.urlPattern ??
          store.realmDefaultExternalAccounts[externalAccountFieldData.subtype]?.urlPattern;
        if (urlPattern == null) return null;
        final url = urlPattern.replaceFirst('%(username)s', value);
        return _LinkWidget(url: url, text: value);

      case CustomProfileFieldType.user:
        // TODO(server): This is completely undocumented.  The key to
        //   reverse-engineering it was:
        //   https://github.com/zulip/zulip/blob/18230fcd9/static/js/settings_account.js#L247
        final userIds = _tryDecode((List<dynamic> json) {
          return json.map((e) => e as int).toList();
        }, value);
        if (userIds == null) return null;
        return Column(
          children: userIds.map((userId) => _UserWidget(userId: userId)).toList());

      case CustomProfileFieldType.date:
        // TODO(server): The value's format is undocumented, but empirically
        //   it's a date in ISO format, like 2000-01-01.
        // That's readable as is, but:
        // TODO(i18n) format this date using user's locale.
        return _TextWidget(text: value);

      case CustomProfileFieldType.shortText:
      case CustomProfileFieldType.longText:
      case CustomProfileFieldType.pronouns:
        // The web client appears to treat `longText` identically to `shortText`;
        // `pronouns` is explicitly meant to display the same as `shortText`.
        return _TextWidget(text: value);

      case CustomProfileFieldType.unknown:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    if (profileData == null) return const SizedBox.shrink();

    List<Widget> items = [];

    for (final realmField in store.customProfileFields) {
      final profileField = profileData![realmField.id];
      if (profileField == null) continue;
      final widget = _buildCustomProfileFieldValue(context, profileField.value, realmField);
      if (widget == null) continue; // TODO(log)

      items.add(Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: localizedTextBaseline(context),
        children: [
          SizedBox(width: 100,
            child: Text(style: _TextStyles.customProfileFieldLabel(context),
              realmField.name)),
          const SizedBox(width: 8),
          Flexible(child: widget),
        ]));
      items.add(const SizedBox(height: 8));
    }

    if (items.isEmpty) return const SizedBox.shrink();

    return NvSection(children: [Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: Column(children: items))]);
  }
}

class _LinkWidget extends StatelessWidget {
  const _LinkWidget({required this.url, required this.text});

  final String url;
  final String text;

  @override
  Widget build(BuildContext context) {
    final linkNode = LinkNode(url: url, nodes: [TextNode(text)]);
    final paragraph = DefaultTextStyle(
      style: ContentTheme.of(context).textStylePlainParagraph,
      child: Paragraph(node: ParagraphNode(nodes: [linkNode], links: [linkNode])));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: paragraph));
  }
}

class _TextWidget extends StatelessWidget {
  const _TextWidget({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text(text, style: _TextStyles.customProfileFieldText));
  }
}

// TODO(design) use [UserChip] instead, like in the new-DM UI?
class _UserWidget extends StatelessWidget {
  const _UserWidget({required this.userId});

  final int userId;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    return InkWell(
      onTap: () => Navigator.push(context,
        ProfilePage.buildRoute(context: context,
          userId: userId)),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(children: [
          // TODO(#196) render active status
          Avatar(userId: userId, size: 32, borderRadius: 32 / 8),
          const SizedBox(width: 8),
          Expanded(
            child: Text(store.userDisplayName(userId),
              style: _TextStyles.customProfileFieldText)),
        ])));
  }
}
