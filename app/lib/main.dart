import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'data/native.dart';
import 'data/services.dart';
import 'ui/legal/legal.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final native = NativeBridge();
  Future<String?> pem(String asset) async {
    try {
      final text = await rootBundle.loadString(asset);
      return text.trim().isEmpty ? null : text;
    } on Object {
      return null;
    }
  }

  final env = AppEnv(
    native: native,
    platform: await native.platform(),
    dir: await native.filesDir(),
    caPem: await pem('assets/ca.crt'),
    relayCaPem: await pem('assets/relay_ca.crt'),
  );

  Future<void> start() async {
    final services = await AppServices.open(env);
    runApp(AppRoot(env: env, initial: services));
  }

  // nothing (no database, no network) runs before the user agrees
  if (await env.privacyAccepted()) return start();
  // Android rejects captures until the current policy version is accepted.
  // Preserve the user's earlier choices and inbox across a policy update.
  if (!await env.hasPriorConsent()) await native.stopCapture(clear: true);
  runApp(
    PrivacyConsentApp(
      onAccepted: () async {
        await env.acceptPrivacy();
        await start();
      },
    ),
  );
}
