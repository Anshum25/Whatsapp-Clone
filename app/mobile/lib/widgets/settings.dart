import 'package:app_settings/app_settings.dart';
import 'package:material_ui/material_ui.dart';

import '../api/model/initial_snapshot.dart';
import '../api/model/model.dart';
import '../api/route/settings.dart';
import '../generated/l10n/zulip_localizations.dart';
import '../log.dart';
import '../model/narrow.dart';
import '../model/settings.dart';
import 'about_zulip.dart';
import 'app.dart';
import 'message_list.dart';
import 'nivasky_info.dart';
import 'nivasky_tools.dart';
import 'nivasky_ui.dart';
import 'page.dart';
import 'profile.dart';
import 'remote_settings.dart';
import 'store.dart';
import 'user.dart';

/// The settings on a page of their own; see [SettingsPageBody].
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  static AccountRoute<void> buildRoute({required BuildContext context}) {
    return MaterialAccountWidgetRoute(
      context: context, page: const SettingsPage());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(ZulipLocalizations.of(context).settingsPageTitle)),
      body: const SettingsPageBody());
  }
}

/// The user's profile, and the groups of settings below it.
class SettingsPageBody extends StatelessWidget {
  const SettingsPageBody({super.key});

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    final colors = NvColors.of(context);
    final user = store.selfUser;
    void open(Widget page) => Navigator.push(context,
      MaterialAccountWidgetRoute<void>(context: context, page: page));

    return Material(
      color: colors.paper,
      child: ListView(children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          leading: Avatar(userId: user.userId, size: 60, borderRadius: 30,
            showPresence: false),
          title: Text(user.fullName, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600,
              color: colors.ink)),
          subtitle: Text(
            store.getUserStatus(user.userId).text ?? 'Hey there! I am using NIVASKY.',
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14.5, color: colors.muted)),
          onTap: () => open(ProfilePage(userId: user.userId))),
        Divider(height: 1, color: colors.line),
        NvTile(icon: Icons.lock_outline_rounded, title: 'Privacy',
          subtitle: 'Last seen and online, read receipts',
          onTap: () => open(const PrivacySettingsPage())),
        NvTile(icon: Icons.chat_outlined, title: 'Chats',
          subtitle: 'Theme, opening and reading messages',
          onTap: () => open(const ChatSettingsPage())),
        NvTile(icon: Icons.notifications_none_rounded, title: 'Notifications',
          subtitle: 'Messages, groups and calls',
          onTap: () => open(const NotificationSettingsPage())),
        NvTile(icon: Icons.star_outline_rounded, title: 'Starred messages',
          onTap: () => Navigator.push(context, MessageListPage.buildRoute(
            context: context, narrow: const StarredMessagesNarrow()))),
        NvTile(icon: Icons.info_outline_rounded, title: 'About NIVASKY',
          subtitle: 'App version and licenses',
          onTap: () => Navigator.push(context, AboutZulipPage.buildRoute(context))),
        NvTile(icon: Icons.switch_account_outlined, title: 'Switch account',
          onTap: () => Navigator.push(context,
            MaterialWidgetRoute<void>(page: const ChooseAccountPage()))),
        NvTile(icon: Icons.logout_rounded, title: 'Log out', danger: true,
          onTap: () async {
            final globalStore = GlobalStoreWidget.of(context);
            if (!await confirm(context, title: 'Log out of NIVASKY?',
                message: 'You will need your email and password to log in again.',
                action: 'Log out')) {
              return;
            }
            if (context.mounted) await logOutAndLeave(context, globalStore, store.accountId);
          }),
        const SizedBox(height: 24),
      ]));
  }
}

/// A switch for a setting that is kept on the server.
class _ServerSwitch extends StatelessWidget {
  const _ServerSwitch({
    required this.title,
    this.subtitle,
    required this.name,
    required this.find,
  });

  final String title;
  final String? subtitle;
  final UserSettingName name;
  final bool Function(UserSettings settings) find;

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    return RemoteSettingBuilder<bool>(
      findValueInStore: (store) => find(store.userSettings),
      sendValueToServer: (value) =>
        updateSettings(store.connection, newSettings: {name: value}),
      onError: (e, requestedValue) =>
        reportErrorToUserBriefly('Could not change “$title”'),
      builder: (value, onChanged) => _NvSwitch(title: title, subtitle: subtitle,
        value: value, onChanged: onChanged));
  }
}

class _NvSwitch extends StatelessWidget {
  const _NvSwitch({
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = NvColors.of(context);
    return SwitchListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
      activeTrackColor: kNvBrand,
      title: Text(title, style: TextStyle(fontSize: 16, color: colors.ink)),
      subtitle: subtitle == null ? null : Text(subtitle!,
        style: TextStyle(fontSize: 14, color: colors.muted)),
      value: value, onChanged: onChanged);
  }
}

class PrivacySettingsPage extends StatelessWidget {
  const PrivacySettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    return NvPage(title: 'Privacy', children: [
      NvSection(title: 'Who can see my activity', children: [
        if (!store.realmPresenceDisabled)
          _ServerSwitch(title: 'Last seen and online',
            subtitle: 'Let your team see when you’re using NIVASKY.',
            name: UserSettingName.presenceEnabled,
            find: (settings) => settings.presenceEnabled),
        if (store.realmEnableReadReceipts) ...[
          for (final (title, name, find) in [
            ('Read receipts in direct chats',
              UserSettingName.sendPrivateReadReceipts,
              (UserSettings settings) => settings.sendPrivateReadReceipts),
            ('Read receipts in groups',
              UserSettingName.sendStreamReadReceipts,
              (UserSettings settings) => settings.sendStreamReadReceipts),
          ])
            _ServerSwitch(title: title,
              subtitle: 'If this is off, people don’t see blue ticks when you '
                'read their messages.',
              name: name, find: find),
        ],
      ]),
    ]);
  }
}

class ChatSettingsPage extends StatelessWidget {
  const ChatSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const NvPage(title: 'Chats', children: [
      NvSection(title: 'Display', children: [_ThemeSetting()]),
      NvSection(title: 'Chat settings', children: [
        _BrowserPreferenceSetting(),
        _VisitFirstUnreadSetting(),
        _MarkReadOnScrollSetting(),
      ]),
    ]);
  }
}

class NotificationSettingsPage extends StatelessWidget {
  const NotificationSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = NvColors.of(context);
    return NvPage(title: 'Notifications', children: [
      NvSection(title: 'On this phone', children: [
        NvTile(icon: Icons.notifications_active_outlined,
          title: 'Messages and calls',
          subtitle: 'Get alerts while NIVASKY is closed',
          trailing: const LanBell()),
        NvTile(icon: Icons.tune_rounded, title: 'Sound and vibration',
          subtitle: 'Opens your phone’s notification settings',
          onTap: () => AppSettings.openAppSettings(
            type: AppSettingsType.notification)),
      ]),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Text('To silence one group, open it, tap its name and choose '
          '“Mute notifications”.',
          style: TextStyle(fontSize: 14, color: colors.muted))),
    ]);
  }
}

class _ThemeSetting extends StatelessWidget {
  const _ThemeSetting();

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final globalSettings = GlobalStoreWidget.settingsOf(context);
    return NvTile(
      icon: Icons.brightness_6_outlined,
      title: zulipLocalizations.themeSettingTitle,
      subtitle: ThemeSetting.displayName(
        themeSetting: globalSettings.themeSetting,
        zulipLocalizations: zulipLocalizations),
      onTap: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(zulipLocalizations.themeSettingTitle),
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          content: RadioGroup<ThemeSetting?>(
            groupValue: globalSettings.themeSetting,
            onChanged: (newValue) {
              globalSettings.setThemeSetting(newValue);
              Navigator.pop(context);
            },
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final option in [null, ...ThemeSetting.values])
                RadioListTile<ThemeSetting?>(
                  title: Text(ThemeSetting.displayName(
                    themeSetting: option,
                    zulipLocalizations: zulipLocalizations)),
                  value: option),
            ])))));
  }
}

class _BrowserPreferenceSetting extends StatelessWidget {
  const _BrowserPreferenceSetting();

  void _handleChange(BuildContext context, bool newOpenLinksWithInAppBrowser) {
    final globalSettings = GlobalStoreWidget.settingsOf(context);
    globalSettings.setBrowserPreference(
      newOpenLinksWithInAppBrowser ? BrowserPreference.inApp
                                   : BrowserPreference.external);
  }

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final globalSettings = GlobalStoreWidget.settingsOf(context);
    final openLinksWithInAppBrowser =
      globalSettings.effectiveBrowserPreference == BrowserPreference.inApp;
    return _NvSwitch(
      title: zulipLocalizations.openLinksWithInAppBrowser,
      value: openLinksWithInAppBrowser,
      onChanged: (newValue) => _handleChange(context, newValue));
  }
}

class _VisitFirstUnreadSetting extends StatelessWidget {
  const _VisitFirstUnreadSetting();

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final globalSettings = GlobalStoreWidget.settingsOf(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      title: Text(zulipLocalizations.initialAnchorSettingTitle),
      subtitle: Text(VisitFirstUnreadSettingPage._valueDisplayName(
        globalSettings.visitFirstUnread, zulipLocalizations: zulipLocalizations)),
      onTap: () => Navigator.push(context,
        VisitFirstUnreadSettingPage.buildRoute()));
  }
}

class VisitFirstUnreadSettingPage extends StatelessWidget {
  const VisitFirstUnreadSettingPage({super.key});

  static WidgetRoute<void> buildRoute() {
    return MaterialWidgetRoute(page: const VisitFirstUnreadSettingPage());
  }

  static String _valueDisplayName(VisitFirstUnreadSetting value, {
    required ZulipLocalizations zulipLocalizations,
  }) {
    return switch (value) {
      VisitFirstUnreadSetting.always =>
        zulipLocalizations.initialAnchorSettingFirstUnreadAlways,
      VisitFirstUnreadSetting.conversations =>
        zulipLocalizations.initialAnchorSettingFirstUnreadConversations,
      VisitFirstUnreadSetting.never =>
        zulipLocalizations.initialAnchorSettingNewestAlways,
    };
  }

  void _handleChange(BuildContext context, VisitFirstUnreadSetting? value) {
    if (value == null) return; // TODO(log); can this actually happen? how?
    final globalSettings = GlobalStoreWidget.settingsOf(context);
    globalSettings.setVisitFirstUnread(value);
  }

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final globalSettings = GlobalStoreWidget.settingsOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(zulipLocalizations.initialAnchorSettingTitle)),
      body: RadioGroup<VisitFirstUnreadSetting>(
        groupValue: globalSettings.visitFirstUnread,
        onChanged: (newValue) => _handleChange(context, newValue),
        child: Column(children: [
          ListTile(title: Text(zulipLocalizations.initialAnchorSettingDescription)),
          for (final value in VisitFirstUnreadSetting.values)
            RadioListTile<VisitFirstUnreadSetting>.adaptive(
              title: Text(_valueDisplayName(value,
                zulipLocalizations: zulipLocalizations)),
              value: value),
        ])));
  }
}

class _MarkReadOnScrollSetting extends StatelessWidget {
  const _MarkReadOnScrollSetting();

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final globalSettings = GlobalStoreWidget.settingsOf(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      title: Text(zulipLocalizations.markReadOnScrollSettingTitle),
      subtitle: Text(MarkReadOnScrollSettingPage._valueDisplayName(
        globalSettings.markReadOnScroll, zulipLocalizations: zulipLocalizations)),
      onTap: () => Navigator.push(context,
        MarkReadOnScrollSettingPage.buildRoute()));
  }
}

class MarkReadOnScrollSettingPage extends StatelessWidget {
  const MarkReadOnScrollSettingPage({super.key});

  static WidgetRoute<void> buildRoute() {
    return MaterialWidgetRoute(page: const MarkReadOnScrollSettingPage());
  }

  static String _valueDisplayName(MarkReadOnScrollSetting value, {
    required ZulipLocalizations zulipLocalizations,
  }) {
    return switch (value) {
      MarkReadOnScrollSetting.always =>
        zulipLocalizations.markReadOnScrollSettingAlways,
      MarkReadOnScrollSetting.conversations =>
        zulipLocalizations.markReadOnScrollSettingConversations,
      MarkReadOnScrollSetting.never =>
        zulipLocalizations.markReadOnScrollSettingNever,
    };
  }

  static String? _valueDescription(MarkReadOnScrollSetting value, {
    required ZulipLocalizations zulipLocalizations,
  }) {
    return switch (value) {
      MarkReadOnScrollSetting.always => null,
      MarkReadOnScrollSetting.conversations =>
        zulipLocalizations.markReadOnScrollSettingConversationsDescription,
      MarkReadOnScrollSetting.never => null,
    };
  }

  void _handleChange(BuildContext context, MarkReadOnScrollSetting? value) {
    if (value == null) return; // TODO(log); can this actually happen? how?
    final globalSettings = GlobalStoreWidget.settingsOf(context);
    globalSettings.setMarkReadOnScroll(value);
  }

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final globalSettings = GlobalStoreWidget.settingsOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(zulipLocalizations.markReadOnScrollSettingTitle)),
      body: RadioGroup<MarkReadOnScrollSetting>(
        groupValue: globalSettings.markReadOnScroll,
        onChanged: (newValue) => _handleChange(context, newValue),
        child: Column(children: [
          ListTile(title: Text(zulipLocalizations.markReadOnScrollSettingDescription)),
          for (final value in MarkReadOnScrollSetting.values)
            RadioListTile<MarkReadOnScrollSetting>.adaptive(
              title: Text(_valueDisplayName(value,
                zulipLocalizations: zulipLocalizations)),
              subtitle: () {
                final result = _valueDescription(value,
                  zulipLocalizations: zulipLocalizations);
                return result == null ? null : Text(result);
              }(),
              value: value),
        ])));
  }
}

class ExperimentalFeaturesPage extends StatelessWidget {
  const ExperimentalFeaturesPage({super.key});

  static WidgetRoute<void> buildRoute() {
    return MaterialWidgetRoute(page: const ExperimentalFeaturesPage());
  }

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final globalSettings = GlobalStoreWidget.settingsOf(context);
    final flags = GlobalSettingsStore.experimentalFeatureFlags;
    assert(flags.isNotEmpty);
    return Scaffold(
      appBar: AppBar(
        title: Text(zulipLocalizations.experimentalFeatureSettingsPageTitle)),
      body: Column(children: [
        ListTile(
          title: Text(zulipLocalizations.experimentalFeatureSettingsWarning)),
        for (final flag in flags)
          SwitchListTile.adaptive(
            title: Text(flag.name), // no i18n; these are developer-facing settings
            value: globalSettings.getBool(flag),
            onChanged: (value) => globalSettings.setBool(flag, value)),
      ]));
  }
}
