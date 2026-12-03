import 'dart:convert';
import 'dart:io';

import '../../storage/secret_store.dart';
import '../adb/adb_key.dart';
import '../adb/adb_tls.dart';
import 'atv_names.dart';

/// The one client identity every Android TV trusts once it is paired: an
/// RSA-2048 key and its self-signed certificate. Both stay in the secret
/// store, so a TV paired once keeps working after the engine restarts.
class AtvIdentity {
  AtvIdentity(this.key, this.certificatePem);

  final AdbHostKey key;
  final String certificatePem;

  /// A client TLS context presenting this identity and trusting no roots:
  /// the TV's certificate is self-signed, so it is pinned instead.
  late final SecurityContext context = SecurityContext(withTrustedRoots: false)
    ..useCertificateChainBytes(utf8.encode(certificatePem))
    ..usePrivateKeyBytes(utf8.encode(key.toPem()));
}

/// The subject of the client certificate. The TV keeps it in its list of
/// paired remotes.
const _subject = [('2.5.4.3', 'omniflow')];

/// Reads the identity, making and storing it on first use.
Future<AtvIdentity> loadOrCreateAtvIdentity(
  SecretStore secrets, {
  Future<AdbHostKey> Function() generate = AdbHostKey.generate,
}) async {
  final keyPem = await secrets.read(atvClientKeySecret);
  final certPem = await secrets.read(atvClientCertSecret);
  if (keyPem != null && certPem != null) {
    return AtvIdentity(AdbHostKey.fromPem(keyPem), certPem);
  }
  final key = keyPem == null ? await generate() : AdbHostKey.fromPem(keyPem);
  final cert = adbCertificatePem(key, subject: _subject);
  await secrets.write(atvClientKeySecret, key.toPem());
  await secrets.write(atvClientCertSecret, cert);
  return AtvIdentity(key, cert);
}
