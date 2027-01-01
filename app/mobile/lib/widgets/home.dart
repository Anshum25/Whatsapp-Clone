import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../api/core.dart';
import '../api/model/model.dart';
import '../generated/l10n/zulip_localizations.dart';
import '../model/narrow.dart';
import 'app.dart';
import 'app_bar.dart';
import 'banner.dart';
import 'button.dart';
import 'meetings.dart';
import 'message_list.dart';
import 'nivasky_chats.dart';
import 'nivasky_new_chat.dart';
import 'nivasky_tools.dart';
import 'nivasky_ui.dart';
import 'page.dart';
import 'settings.dart';
import 'store.dart';

enum _HomePageTab { chats, channels, meetings, settings }

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  static AccountRoute<void> buildRoute({required int accountId}) {
    return MaterialAccountWidgetRoute(accountId: accountId,
      loadingPlaceholderPage: _LoadingPlaceholderPage(accountId: accountId),
      page: const HomePage());
  }

  /// Navigate to [HomePage], ensuring that its route is at the root level.
  static void navigate(BuildContext context, {required int accountId}) {
    final navigator = Navigator.of(context);
    navigator.popUntil((route) => route.isFirst);
    unawaited(navigator.pushReplacement(
      HomePage.buildRoute(accountId: accountId)));
  }

  static String contentSemanticsIdentifier = 'home-page-content';
  static String titleSemanticsIdentifier = 'home-page-title';

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  var _tab = _HomePageTab.chats;

  void _openPage(Narrow narrow) => Navigator.push(context,
    MessageListPage.buildRoute(context: context, narrow: narrow));

  Future<void> _newChat() async {
    final narrow = await Navigator.push(context,
      NewChatPage.buildRoute(context: context));
    if (narrow != null && mounted) _openPage(narrow);
  }

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final colors = NvColors.of(context);
    final pageBodies = [
      (_HomePageTab.chats, const NivaskyChats()),
      (_HomePageTab.channels, const NivaskyChats(channels: true)),
      (_HomePageTab.meetings,
        MeetingsPageBody(isShown: _tab == _HomePageTab.meetings)),
      (_HomePageTab.settings, const SettingsPageBody()),
    ];

    return PopScope(
      // Like WhatsApp, Back returns to the chats before it leaves the app.
      canPop: _tab == _HomePageTab.chats,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _tab = _HomePageTab.chats);
      },
      child: Scaffold(
        backgroundColor: colors.paper,
        appBar: ZulipAppBar(titleSpacing: 16,
          title: Semantics(
            identifier: HomePage.titleSemanticsIdentifier,
            namesRoute: true,
            child: Text(
              switch (_tab) {
                _HomePageTab.chats => 'NIVASKY',
                _HomePageTab.channels => 'Channels',
                _HomePageTab.meetings => zulipLocalizations.meetingsPageTitle,
                _HomePageTab.settings => zulipLocalizations.settingsPageTitle,
              },
              style: _tab == _HomePageTab.chats
                ? TextStyle(fontSize: 23, letterSpacing: 1.5,
                    fontWeight: FontWeight.w800, color: colors.accent)
                : const TextStyle(fontSize: 23))),
          actions: _tab == _HomePageTab.meetings || _tab == _HomePageTab.settings ? null : [
            if (_tab == _HomePageTab.chats) const LanBell(),
            IconButton(
              icon: const Icon(Icons.search_rounded),
              tooltip: zulipLocalizations.searchMessagesPageTitle,
              onPressed: () => _openPage(KeywordSearchNarrow(''))),
            PopupMenuButton<VoidCallback>(
              tooltip: 'More options',
              icon: const Icon(Icons.more_vert_rounded),
              onSelected: (action) => action(),
              itemBuilder: (context) => [
                PopupMenuItem(value: _newChat, child: const Text('New chat')),
                PopupMenuItem(
                  value: () => _openPage(const StarredMessagesNarrow()),
                  child: const Text('Starred messages')),
                PopupMenuItem(
                  value: () => _openPage(const MentionsNarrow()),
                  child: const Text('Mentions')),
                PopupMenuItem(
                  value: () => setState(() => _tab = _HomePageTab.settings),
                  child: const Text('Settings')),
              ]),
          ]),
        body: Column(children: [
          const _ServerCompatBanner(),
          Expanded(
            child: Semantics(
              role: SemanticsRole.tabPanel,
              identifier: HomePage.contentSemanticsIdentifier,
              container: true,
              explicitChildNodes: true,
              child: Stack(children: [
                for (final (tab, body) in pageBodies)
                  Offstage(offstage: tab != _tab, child: body),
              ]))),
        ]),
        bottomNavigationBar: _buildNavigationBar(context, colors)));
  }

  Widget _buildNavigationBar(BuildContext context, NvColors colors) {
    final store = PerAccountStoreWidget.of(context);
    Widget withCount(Widget icon, int count) => Badge(
      isLabelVisible: count > 0,
      backgroundColor: kNvBrand,
      textColor: Colors.white,
      label: Text(count > 99 ? '99+' : '$count'),
      child: icon);

    return ListenableBuilder(
      listenable: Listenable.merge([store, store.unreads]),
      builder: (context, _) {
        final chats = countUnread(store, channels: false);
        final channels = countUnread(store, channels: true);
        return DecoratedBox(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: colors.line))),
          child: NavigationBarTheme(
            data: NavigationBarThemeData(
              labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
                fontSize: 12.5, color: colors.ink,
                fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w700 : FontWeight.w500)),
              iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
                color: states.contains(WidgetState.selected)
                  ? colors.accent : colors.muted))),
            child: NavigationBar(
              height: 68,
              elevation: 0,
              backgroundColor: colors.paper,
              indicatorColor: colors.active,
              selectedIndex: _tab.index,
              onDestinationSelected: (index) =>
                setState(() => _tab = _HomePageTab.values[index]),
              destinations: [
                NavigationDestination(label: 'Chats',
                  icon: withCount(const Icon(Icons.chat_outlined), chats),
                  selectedIcon: withCount(const Icon(Icons.chat_rounded), chats)),
                NavigationDestination(label: 'Channels',
                  icon: withCount(const Icon(Icons.campaign_outlined), channels),
                  selectedIcon: withCount(const Icon(Icons.campaign_rounded), channels)),
                const NavigationDestination(label: 'Meetings',
                  icon: Icon(Icons.videocam_outlined),
                  selectedIcon: Icon(Icons.videocam_rounded)),
                const NavigationDestination(label: 'Settings',
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings_rounded)),
              ])));
      });
  }
}

const kTryAnotherAccountWaitPeriod = Duration(seconds: 5);

class _LoadingPlaceholderPage extends StatefulWidget {
  const _LoadingPlaceholderPage({required this.accountId});

  /// The relevant account for this page.
  ///
  /// The account is not guaranteed to exist in the global store. This can
  /// happen briefly when the account is removed from the database for logout,
  /// but before [PerAccountStoreWidget.routeToRemoveOnLogout] is processed.
  final int accountId;

  @override
  State<_LoadingPlaceholderPage> createState() => _LoadingPlaceholderPageState();
}

class _LoadingPlaceholderPageState extends State<_LoadingPlaceholderPage> {
  Timer? tryAnotherAccountTimer;
  bool showTryAnotherAccount = false;

  @override
  void initState() {
    super.initState();
    tryAnotherAccountTimer = Timer(kTryAnotherAccountWaitPeriod, () {
      setState(() {
        showTryAnotherAccount = true;
      });
    });
  }

  @override
  void dispose() {
    tryAnotherAccountTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final zulipLocalizations = ZulipLocalizations.of(context);
    final account = GlobalStoreWidget.of(context).getAccount(widget.accountId);

    if (account == null) {
      // We should only reach this state very briefly.
      // See [_LoadingPlaceholderPage.accountId].
      return Scaffold(
        appBar: AppBar(),
        body: const SizedBox.shrink());
    }

    return Scaffold(
      appBar: AppBar(),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            Visibility(
              visible: showTryAnotherAccount,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Column(
                  children: [
                    const SizedBox(height: 16),
                    Text(textAlign: TextAlign.center,
                      'NIVASKY is taking a while to load. Check your internet connection.'),
                    const SizedBox(height: 8),
                    ElevatedButton(
                      onPressed: () => Navigator.push(context,
                        MaterialWidgetRoute(page: const ChooseAccountPage())),
                      child: Text(zulipLocalizations.tryAnotherAccountButton)),
                  ]))),
          ])));
  }
}

class _ServerCompatBanner extends StatelessWidget {
  const _ServerCompatBanner();

  @override
  Widget build(BuildContext context) {
    final globalStore = GlobalStoreWidget.of(context);
    final store = PerAccountStoreWidget.of(context);
    final zulipLocalizations = ZulipLocalizations.of(context);
    final showCompatBanner =
      store.zulipFeatureLevel < kMinSupportedZulipFeatureLevel
      && !globalStore.getServerCompatBannerDismissed(store.accountId);
    final isAtLeastAdmin = store.selfUser.role.isAtLeast(UserRole.administrator);
    final label = isAtLeastAdmin
      ? zulipLocalizations.serverCompatBannerAdminMessage(
          'NIVASKY', store.zulipVersion)
      : zulipLocalizations.serverCompatBannerUserMessage(
          'NIVASKY', store.zulipVersion);
    if (!showCompatBanner) return const SizedBox.shrink();
    return ZulipBanner(
      intent: .danger,
      label: label,
      actions: [
        ZulipWebUiKitButton(
          label: zulipLocalizations.serverCompatBannerDismissLabel,
          size: .small,
          intent: .danger,
          attention: .medium,
          onPressed: () => globalStore
            .setServerCompatBannerDismissed(store.accountId)),
      ]);
  }
}
