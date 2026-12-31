import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import '../model/narrow.dart';
import '../model/store.dart';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../model/internal_link.dart';
import 'profile.dart';
import 'settings.dart';
import 'store.dart';
import 'user.dart';

const lanBridge = MethodChannel('nivasky/lan');

Future<bool?> lanRequest(PerAccountStore store, String method, {bool? enable, Map<String, Object>? call}) {
  final account = store.account;
  return lanBridge.invokeMethod<bool>(method, {
    'account': store.accountId, 'root': store.realmUrl.toString(),
    'email': account.email, 'key': account.apiKey,
    'enable': enable, if (call != null) 'call': jsonEncode(call),
  });
}

Future<void> startLanCall(BuildContext context, SendableNarrow target, bool voice) async {
  final store = PerAccountStoreWidget.of(context);
  final kind = voice ? 'voice' : 'video';
  final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
    title: Text('Start a $kind call?'),
    content: Text(target is TopicNarrow ? 'Ring the members of this group on the local network.' : 'Ring this chat on the local network.'),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Call')),
    ],
  ));
  if (confirmed != true || !context.mounted) return;
  try {
    await lanRequest(store, 'call', call: {
      'op': 'start', 'video': !voice,
      if (target is TopicNarrow) 'channel': target.channelId,
      if (target is DmNarrow) 'users': target.allRecipientIds,
    });
  } on PlatformException catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message ?? 'Could not call')));
  }
}

class LanBell extends StatefulWidget {
  const LanBell({super.key});
  @override State<LanBell> createState() => _LanBellState();
}

class _LanBellState extends State<LanBell> with WidgetsBindingObserver {
  bool active = false;
  bool busy = false;
  @override void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && Platform.isAndroid) configure();
    });
  }
  @override void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && Platform.isAndroid) configure();
  }
  Future<void> configure({bool ask = false}) async {
    if (busy) return;
    busy = true;
    final store = PerAccountStoreWidget.of(context);
    try {
      bool? enabled = ask ? null : await lanRequest(store, 'resume');
      if (!mounted) return;
      if (enabled == null) {
        final choice = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
          title: const Text('Calls and message alerts'),
          content: const Text('Keep NIVASKY connected to this account on Wi-Fi when the app closes? This shows an ongoing notification and uses battery. Use the bell to change this later.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Turn off')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Enable')),
          ],
        ));
        if (choice == null || !mounted) return;
        enabled = await lanRequest(store, 'enable', enable: choice);
      }
      if (mounted) setState(() { active = enabled == true; });
    } on PlatformException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message ?? 'Connection unavailable')));
    } finally { busy = false; }
  }
  @override Widget build(BuildContext context) => IconButton(
    tooltip: active ? 'Background alerts on' : 'Enable calls and alerts',
    icon: Icon(active ? Icons.notifications_active_outlined : Icons.notifications_none),
    onPressed: () => configure(ask: true));
}

class NivaskyProfileButton extends StatelessWidget {
  const NivaskyProfileButton({super.key});

  @override
  Widget build(BuildContext context) {
    final store = PerAccountStoreWidget.of(context);
    return IconButton(
      tooltip: 'Profile and settings',
      icon: Avatar(
        userId: store.selfUserId,
        size: 30,
        borderRadius: 15,
        showPresence: false,
      ),
      onPressed: () async {
        final choice = await showModalBottomSheet<String>(
          context: context,
          showDragHandle: true,
          builder: (context) => SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    title: Text(store.selfUser.fullName),
                    subtitle: const Text('My profile'),
                    leading: const Icon(Icons.person_outline),
                    onTap: () => Navigator.pop(context, 'profile'),
                  ),
                  for (final (key, label, icon) in [
                    (
                      'photo',
                      'Change profile picture',
                      Icons.add_a_photo_outlined,
                    ),
                    ('name', 'Edit display name', Icons.edit_outlined),
                    ('settings', 'Settings', Icons.settings_outlined),
                  ])
                    ListTile(
                      leading: Icon(icon),
                      title: Text(label),
                      onTap: () => Navigator.pop(context, key),
                    ),
                ],
              ),
            ),
          ),
        );
        if (!context.mounted || choice == null) return;
        try {
          switch (choice) {
            case 'profile':
              await Navigator.push(
                context,
                ProfilePage.buildRoute(
                  context: context,
                  userId: store.selfUserId,
                ),
              );
              return;
            case 'settings':
              await Navigator.push(
                context,
                SettingsPage.buildRoute(context: context),
              );
              return;
            case 'name':
              var name = store.selfUser.fullName;
              final result = await showDialog<String>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Display name'),
                  content: TextFormField(
                    initialValue: name,
                    autofocus: true,
                    onChanged: (value) => name = value,
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, name.trim()),
                      child: const Text('Save'),
                    ),
                  ],
                ),
              );
              if (result == null || result.isEmpty) return;
              await store.connection.patch<void>(
                'updateSettings',
                (_) {},
                'settings',
                {'full_name': result},
              );
            case 'photo':
              final image = await ImagePicker().pickImage(
                source: ImageSource.gallery,
                maxWidth: 1024,
                maxHeight: 1024,
                imageQuality: 90,
              );
              if (image == null) return;
              await store.connection.postFileFromStream<void>(
                'setAvatar',
                (_) {},
                'users/me/avatar',
                image.openRead(),
                await image.length(),
                filename: image.name,
              );
            default:
              return;
          }
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('Profile updated')));
          }
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Could not update your profile. Check your connection and account permissions.',
                ),
              ),
            );
          }
        }
      },
    );
  }
}

Future<void> showGroupInfo(BuildContext context, int id) async {
  final store = PerAccountStoreWidget.of(context);
  final sub = store.subscriptions[id];
  if (sub == null) return;
  final members = store.connection.get<List<int>>(
    'getSubscribers',
    (data) => (data['subscribers'] as List<dynamic>).cast<int>(),
    'streams/$id/members',
    null,
  );
  final userId = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => PerAccountStoreWidget(
      accountId: store.accountId,
      child: SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .72,
          child: Column(
            children: [
              ListTile(
                leading: const CircleAvatar(child: Icon(Icons.groups_outlined)),
                title: Text(sub.name),
                subtitle: Text(
                  sub.description.isEmpty ? 'Group info' : sub.description,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Wrap(
                children: [
                  for (final (tab, label) in [
                    ('subscribers', 'Manage members'),
                    ('permissions', 'Admins & permissions'),
                  ])
                    TextButton.icon(
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: Text(label),
                      onPressed: () async {
                        final url = store.realmUrl.replace(
                          fragment: groupSettingsFragment(id, sub.name, tab),
                        );
                        try {
                          if (await launchUrl(
                            url,
                            mode: LaunchMode.externalApplication,
                          )) {
                            return;
                          }
                        } catch (_) {}
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Could not open the portal.'),
                            ),
                          );
                        }
                      },
                    ),
                ],
              ),
              const Divider(),
              Expanded(
                child: FutureBuilder<List<int>>(
                  future: members,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Center(
                        child: Text('Member list unavailable.'),
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final ids = snapshot.requireData;
                    return ListView.builder(
                      itemCount: ids.length + 1,
                      itemBuilder: (context, i) {
                        if (i == 0) {
                          return ListTile(title: Text('${ids.length} members'));
                        }
                        final uid = ids[i - 1];
                        final user = store.getUser(uid);
                        return ListTile(
                          leading: Avatar(
                            userId: uid,
                            size: 36,
                            borderRadius: 18,
                          ),
                          title: Text(user?.fullName ?? 'User $uid'),
                          onTap: () => Navigator.pop(context, uid),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (userId != null && context.mounted) {
    await Navigator.push(
      context,
      ProfilePage.buildRoute(context: context, userId: userId),
    );
  }
}
