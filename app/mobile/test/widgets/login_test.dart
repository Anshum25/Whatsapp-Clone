import 'package:checks/checks.dart';
import 'package:flutter_checks/flutter_checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:zulip/api/route/account.dart';
import 'package:zulip/api/route/realm.dart';
import 'package:zulip/nivasky.dart';
import 'package:zulip/widgets/app.dart';
import 'package:zulip/widgets/home.dart';
import 'package:zulip/widgets/login.dart';
import 'package:zulip/widgets/page.dart';

import '../api/fake_api.dart';
import '../example_data.dart' as eg;
import '../model/binding.dart';
import '../stdlib_checks.dart';
import '../test_navigation.dart';
import 'checks.dart';
import 'dialog_checks.dart';

void main() {
  TestZulipBinding.ensureInitialized();

  final findEmail = find.widgetWithText(TextFormField, 'Email');
  final findPassword = find.widgetWithText(TextFormField, 'Password');
  final findLogIn = find.widgetWithText(FilledButton, 'Log in');

  late GetServerSettingsResult server;
  late List<Route<dynamic>> pushedRoutes;

  FakeApiConnection connection() => testBinding.globalStore.apiConnection(
    realmUrl: server.realmUrl, zulipFeatureLevel: server.zulipFeatureLevel,
  ) as FakeApiConnection;

  Future<void> prepare(WidgetTester tester, {GetServerSettingsResult? settings}) async {
    addTearDown(testBinding.reset);
    server = settings ?? eg.serverSettings();
    pushedRoutes = [];
    final observer = TestNavigatorObserver();
    observer.onPushed = (route, _) => pushedRoutes.add(route);
    observer.onReplaced = (route, _) => pushedRoutes.add(route!);
    await tester.pumpWidget(ZulipApp(navigatorObservers: [observer]));
    await tester.pump();
    testBinding.globalStore.useCachedApiConnections = true;
  }

  void prepareServer() => (testBinding.globalStore.apiConnection(
      realmUrl: Uri.parse(kNivaskyServer), zulipFeatureLevel: null) as FakeApiConnection)
    .prepare(json: server.toJson());

  Future<void> logIn(WidgetTester tester, {String? email, String password = 'p455w0rd'}) async {
    await tester.enterText(findEmail, email ?? eg.selfAccount.email);
    await tester.enterText(findPassword, password);
    await tester.tap(findLogIn);
    await tester.pumpAndSettle();
  }

  void prepareApiKey() => connection().prepare(json: FetchApiKeyResult(
    apiKey: eg.selfAccount.apiKey,
    email: eg.selfAccount.email,
    userId: eg.selfAccount.userId).toJson());

  testWidgets('the app starts with email and password, and nothing else', (tester) async {
    await prepare(tester);
    check(find.byType(LoginPage)).findsOne();
    check(findEmail).findsOne();
    check(findPassword).findsOne();
    check(findLogIn).findsOne();
    check(find.byType(TextFormField)).findsExactly(2);
    check(find.textContaining('server', findRichText: true)).findsNothing();
    check(find.byType(BackButton)).findsNothing();
  });

  testWidgets('the password can be shown', (tester) async {
    await prepare(tester);
    bool obscured() => tester.widget<EditableText>(find.descendant(
      of: findPassword, matching: find.byType(EditableText))).obscureText;
    check(obscured()).isTrue();
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    check(obscured()).isFalse();
    await tester.tap(find.byTooltip('Hide password'));
    await tester.pump();
    check(obscured()).isTrue();
  });

  testWidgets('both fields are needed', (tester) async {
    await prepare(tester);
    await tester.tap(findLogIn);
    await tester.pumpAndSettle();
    check(find.textContaining('email')).findsAny();
    check(testBinding.globalStore.accounts).isEmpty();
  });

  testWidgets('logs in and opens the chats', (tester) async {
    await prepare(tester);
    prepareServer();
    final api = connection();
    prepareApiKey();
    await tester.enterText(findEmail, '  ${eg.selfAccount.email}  ');
    await tester.enterText(findPassword, 'p455w0rd');
    await tester.tap(findLogIn);
    await tester.idle();

    check(api.takeRequests()).last.isA<http.Request>()
      ..method.equals('POST')
      ..url.path.equals('/api/v1/fetch_api_key')
      ..bodyFields.deepEquals({
        'username': eg.selfAccount.email, 'password': 'p455w0rd'});
    final account = testBinding.globalStore.accounts.single;
    check(account.email).equals(eg.selfAccount.email);
    check(account.apiKey).equals(eg.selfAccount.apiKey);
    check(pushedRoutes).last.isA<WidgetRoute<void>>().page.isA<HomePage>();
  });

  testWidgets('a wrong password keeps what was typed', (tester) async {
    await prepare(tester);
    prepareServer();
    connection().prepare(httpStatus: 401, json: {
      'result': 'error', 'code': 'AUTHENTICATION_FAILED',
      'msg': 'Your username or password is incorrect'});
    await logIn(tester);
    checkErrorDialog(tester, expectedTitle: 'Could not log in',
      expectedMessage: 'Your username or password is incorrect');
    check(testBinding.globalStore.accounts).isEmpty();
    check(find.text(eg.selfAccount.email)).findsOne();
  });

  testWidgets('says so when there is no connection', (tester) async {
    await prepare(tester);
    (testBinding.globalStore.apiConnection(realmUrl: Uri.parse(kNivaskyServer),
        zulipFeatureLevel: null) as FakeApiConnection)
      .prepare(httpException: http.ClientException('no network'));
    await logIn(tester);
    checkErrorDialog(tester, expectedTitle: 'Can’t reach NIVASKY');
  });
}
