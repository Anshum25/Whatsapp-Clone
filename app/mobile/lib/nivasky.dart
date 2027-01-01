/// The NIVASKY server this app is for. To build for another server, pass
/// `--dart-define=NIVASKY_SERVER=https://chat.example.com`.
const kNivaskyServer = String.fromEnvironment('NIVASKY_SERVER',
  defaultValue: 'https://ec.itfarmer.in');

/// The office test server, which uses its own certificate.
/// Only debug builds trust that certificate.
const kNivaskyLanServer = 'https://192.168.0.108:9443';

/// Whether live alerts and calls should run for the server at [realmUrl].
bool isNivaskyServer(Uri realmUrl) =>
  realmUrl.origin == kNivaskyServer || realmUrl.origin == kNivaskyLanServer;
