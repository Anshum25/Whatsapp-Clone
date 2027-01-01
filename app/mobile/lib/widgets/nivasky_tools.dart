import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import '../model/narrow.dart';
import '../model/store.dart';

import 'package:material_ui/material_ui.dart';

import 'store.dart';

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
