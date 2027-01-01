import 'package:material_ui/material_ui.dart';

import '../api/exception.dart';
import '../api/route/account.dart';
import '../api/route/realm.dart';
import '../generated/l10n/zulip_localizations.dart';
import '../model/server_support.dart';
import '../model/store.dart';
import '../nivasky.dart';
import 'dialog.dart';
import 'home.dart';
import 'nivasky_ui.dart';
import 'page.dart';
import 'store.dart';

/// The first page of the app: email, password, and nothing else.
///
/// The server is the one this app was built for; see [kNivaskyServer].
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  static Route<void> buildRoute() => MaterialWidgetRoute(page: const LoginPage());

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _inProgress = false;
  bool _obscurePassword = true;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() async {
    if (_inProgress || !_form.currentState!.validate()) return;
    setState(() => _inProgress = true);
    try {
      await _logIn();
    } finally {
      if (mounted) setState(() => _inProgress = false);
    }
  }

  void _showError(String title, String message) {
    if (!mounted) return;
    showErrorDialog(context: context, title: title, message: message);
  }

  Future<void> _logIn() async {
    final globalStore = GlobalStoreWidget.of(context);
    final email = _email.text.trim();

    final GetServerSettingsResult server;
    try {
      server = await globalStore.fetchServerSettings(Uri.parse(kNivaskyServer));
      if (ZulipVersionData.fromServerSettings(server).isNotAllowed) {
        _showError('Update needed',
          'This app does not work with the NIVASKY server yet. Ask your admin for help.');
        return;
      }
    } catch (_) {
      _showError('Can’t reach NIVASKY',
        'Check your internet connection and try again.');
      return;
    }

    final FetchApiKeyResult result;
    final connection = globalStore.apiConnection(realmUrl: server.realmUrl,
      zulipFeatureLevel: server.zulipFeatureLevel);
    try {
      result = await fetchApiKey(connection,
        username: email, password: _password.text);
    } on ZulipApiException catch (e) {
      _showError('Could not log in', e.message);
      return;
    } on ApiRequestException catch (_) {
      _showError('Could not log in',
        'Check your internet connection and try again.');
      return;
    } finally {
      connection.close();
    }

    int accountId;
    try {
      accountId = await globalStore.insertAccount(AccountsCompanion.insert(
        realmUrl: server.realmUrl,
        realmName: Value(server.realmName),
        realmIcon: Value(server.realmIcon),
        email: result.email,
        apiKey: result.apiKey,
        userId: result.userId,
        zulipFeatureLevel: server.zulipFeatureLevel,
        zulipVersion: server.zulipVersion,
        zulipMergeBase: Value(server.zulipMergeBase),
        possibleLegacyPushToken: const Value(false)));
    } on AccountAlreadyExistsException {
      // This person is already logged in here, so open their chats.
      accountId = globalStore.accountEntries.firstWhere((entry) =>
        entry.account.realmUrl.origin == server.realmUrl.origin
        && entry.account.userId == result.userId).accountId;
    }
    if (mounted) HomePage.navigate(context, accountId: accountId);
  }

  @override
  Widget build(BuildContext context) {
    assert(!PerAccountStoreWidget.debugExistsOf(context));
    final zulipLocalizations = ZulipLocalizations.of(context);
    final colors = NvColors.of(context);

    InputDecoration decoration(String label, IconData icon, {Widget? suffixIcon}) =>
      InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: colors.muted),
        floatingLabelStyle: TextStyle(color: colors.accent),
        prefixIcon: Icon(icon, color: colors.muted),
        suffixIcon: suffixIcon,
        filled: true,
        fillColor: colors.soft,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.line)),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.accent, width: 2)),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: NvColors.danger)),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: NvColors.danger, width: 2)));

    final form = Form(
      key: _form,
      child: AutofillGroup(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Center(child: NivaskyLogo(size: 84)),
          const SizedBox(height: 20),
          Text('NIVASKY', textAlign: TextAlign.center,
            style: TextStyle(fontSize: 26, letterSpacing: 4,
              fontWeight: FontWeight.w800, color: colors.accent)),
          const SizedBox(height: 6),
          Text('Log in to your company chat', textAlign: TextAlign.center,
            style: TextStyle(fontSize: 16, color: colors.muted)),
          const SizedBox(height: 36),
          TextFormField(
            controller: _email,
            autofillHints: const [AutofillHints.username, AutofillHints.email],
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            style: TextStyle(fontSize: 17, color: colors.ink),
            validator: (value) => value!.trim().isEmpty
              ? zulipLocalizations.loginErrorMissingEmail : null,
            decoration: decoration('Email', Icons.mail_outline_rounded)),
          const SizedBox(height: 16),
          TextFormField(
            controller: _password,
            autofillHints: const [AutofillHints.password],
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.go,
            onFieldSubmitted: (_) => _submit(),
            style: TextStyle(fontSize: 17, color: colors.ink),
            validator: (value) => value!.isEmpty
              ? zulipLocalizations.loginErrorMissingPassword : null,
            decoration: decoration('Password', Icons.lock_outline_rounded,
              suffixIcon: IconButton(
                tooltip: _obscurePassword ? 'Show password' : 'Hide password',
                color: colors.muted,
                icon: Icon(_obscurePassword
                  ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword)))),
          const SizedBox(height: 28),
          SizedBox(height: 52,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: kNvBrand,
                foregroundColor: Colors.white,
                disabledBackgroundColor: kNvBrand.withValues(alpha: 0.6),
                shape: const StadiumBorder()),
              onPressed: _inProgress ? null : _submit,
              child: _inProgress
                ? const SizedBox.square(dimension: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5, color: Colors.white))
                : const Text('Log in',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)))),
          const SizedBox(height: 24),
          Text('No account, or forgot your password? Ask your NIVASKY admin.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, height: 1.4, color: colors.muted)),
        ])));

    return Scaffold(
      backgroundColor: colors.paper,
      // Only there to go back when adding a second account.
      appBar: Navigator.of(context).canPop()
        ? AppBar(backgroundColor: colors.paper) : null,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: form)))));
  }
}
