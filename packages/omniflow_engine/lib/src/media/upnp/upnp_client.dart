import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../transports/udp_transport.dart' show TransportTimeoutException;
import '../media_backend.dart';
import 'upnp_xml.dart';

/// The UPnP service types a renderer is driven through.
const avTransportService = 'urn:schemas-upnp-org:service:AVTransport:1';
const renderingControlService =
    'urn:schemas-upnp-org:service:RenderingControl:1';
const contentDirectoryService =
    'urn:schemas-upnp-org:service:ContentDirectory:1';

/// The device refused a SOAP action with a UPnP error. [code] is the UPnP
/// error code (701 transition not available, 714 illegal MIME type ...).
class UpnpFaultException extends MediaFailedException {
  UpnpFaultException(this.action, this.code, this.description)
    : super(
        'the device refused $action: UPnP error $code'
        '${description == null || description.isEmpty ? '' : ' ($description)'}',
      );

  final String action;
  final int code;
  final String? description;
}

/// One service a device description lists: its exact type (with its
/// version) and where its actions go.
class UpnpService {
  const UpnpService(this.type, this.control);

  final String type;
  final Uri control;
}

/// What a UPnP device description says: its name and ids, and the control
/// address of each service, every one pointed at the device's own address.
class UpnpDescription {
  const UpnpDescription({
    required this.services,
    this.friendlyName,
    this.udn,
    this.manufacturer,
    this.modelName,
  });

  final String? friendlyName;

  /// `uuid:...`, the id SSDP announces in its USN.
  final String? udn;
  final String? manufacturer;
  final String? modelName;
  final List<UpnpService> services;

  /// The service of [kind] (`AVTransport`, `RenderingControl`), any
  /// version, or null.
  UpnpService? service(String kind) => services
      .where((s) => RegExp('^urn:[^:]+:service:$kind:\\d+\$').hasMatch(s.type))
      .firstOrNull;

  /// Reads the description fetched from [location]. Control addresses are
  /// relative to `URLBase` when it is there, else to [location], and are
  /// always sent to [host], the address the device answered from: a
  /// description can name any host, and commands go only to the device.
  static UpnpDescription parse(
    String xml,
    Uri location, {
    required String host,
  }) {
    final root = xmlElements(xml, 'root').firstOrNull;
    final body = root?.inner ?? xml;
    final urlBase = xmlElements(body, 'URLBase').firstOrNull;
    var base = location;
    if (urlBase != null) {
      final parsed = Uri.tryParse(xmlText(urlBase.inner));
      if (parsed != null && parsed.hasScheme) base = parsed;
    }
    final device = xmlElements(body, 'device').firstOrNull;
    final services = <UpnpService>[];
    for (final s in xmlElements(body, 'service')) {
      final type = s.child('serviceType');
      final control = s.child('controlURL');
      if (type == null || control == null || control.isEmpty) continue;
      final resolved = Uri.tryParse(control);
      if (resolved == null) continue;
      final url = base.resolveUri(resolved);
      if (url.scheme != 'http') continue;
      services.add(
        UpnpService(
          type,
          url.replace(host: host, port: url.hasPort ? url.port : 80),
        ),
      );
    }
    return UpnpDescription(
      services: services,
      friendlyName: device?.child('friendlyName'),
      udn: device?.child('UDN'),
      manufacturer: device?.child('manufacturer'),
      modelName: device?.child('modelName'),
    );
  }
}

/// Plain HTTP and SOAP to UPnP devices. A request never follows a
/// redirect, a reply is read up to [maxReply] bytes, and every argument is
/// escaped ([soapRequest]).
class UpnpClient {
  UpnpClient({
    this.timeout = const Duration(seconds: 4),
    this.maxReply = 2 << 20,
  });

  final Duration timeout;
  final int maxReply;

  /// GETs [url] and returns the body.
  Future<String> get(Uri url) async {
    final (status, text) = await _exchange('GET', url, const {}, null);
    if (status != 200) {
      throw MediaFailedException(
        'the device answered HTTP $status for its description',
      );
    }
    return text;
  }

  /// Runs [action] of [service] at [control] with [args], in order, and
  /// returns the reply's out arguments by name, unescaped. A UPnP fault is
  /// an [UpnpFaultException].
  Future<Map<String, String>> call(
    Uri control,
    String service,
    String action, [
    Map<String, Object?> args = const {},
  ]) async {
    final (envelope, soapAction) = soapRequest({
      'service': service,
      'action': action,
      'args': args,
    });
    final (status, text) = await _exchange('POST', control, {
      'SOAPACTION': '"$soapAction"',
      HttpHeaders.contentTypeHeader: 'text/xml; charset="utf-8"',
    }, envelope);
    if (status >= 300) {
      final error = xmlElements(text, 'UPnPError').firstOrNull;
      final code = int.tryParse(error?.child('errorCode') ?? '');
      if (code != null) {
        throw UpnpFaultException(
          action,
          code,
          error?.child('errorDescription'),
        );
      }
      throw MediaFailedException('the device answered HTTP $status to $action');
    }
    final response = xmlElements(text, '${action}Response').firstOrNull;
    if (response == null) return const {};
    return {
      for (final m in RegExp(
        r'<([A-Za-z_][\w.-]*)(?:\s[^>]*)?>([\s\S]*?)</\1\s*>|<([A-Za-z_][\w.-]*)(?:\s[^>]*)?/>',
      ).allMatches(response.inner))
        if (m[1] != null) m[1]!: xmlText(m[2]!) else m[3]!: '',
    };
  }

  Future<(int, String)> _exchange(
    String method,
    Uri url,
    Map<String, String> headers,
    String? body,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..findProxy = (_) => 'DIRECT';
    try {
      final request = await client.openUrl(method, url).timeout(timeout);
      request.followRedirects = false;
      headers.forEach(request.headers.set);
      if (body != null) {
        final bytes = utf8.encode(body);
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close().timeout(timeout);
      final out = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        out.add(chunk);
        if (out.length > maxReply) {
          throw MediaFailedException('the device sent too long a reply');
        }
      }
      return (
        response.statusCode,
        utf8.decode(out.takeBytes(), allowMalformed: true),
      );
    } on TimeoutException {
      throw TransportTimeoutException('no answer from ${url.host}:${url.port}');
    } on HttpException catch (e) {
      throw MediaFailedException(
        'the device broke off the reply (${e.message})',
      );
    } finally {
      client.close(force: true);
    }
  }
}

/// [ms] as UPnP's `H:MM:SS`.
String upnpTime(int ms) {
  final total = ms ~/ 1000;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// UPnP's `H:MM:SS` or `H:MM:SS.mmm` as milliseconds; null for
/// `NOT_IMPLEMENTED`, an empty value or anything else.
int? parseUpnpTime(String? text) {
  final m = RegExp(r'^\s*(\d+):(\d{1,2}):(\d{1,2})(?:\.(\d{1,3}))?\s*$')
      .firstMatch(text ?? '');
  if (m == null) return null;
  final frac = m[4] == null ? 0 : int.parse(m[4]!.padRight(3, '0'));
  return ((int.parse(m[1]!) * 60 + int.parse(m[2]!)) * 60 + int.parse(m[3]!)) *
          1000 +
      frac;
}

/// A UPnP transport state as [NowPlaying.state] names it.
String upnpPlaybackState(String? state) => switch (state) {
  'PLAYING' => 'playing',
  'PAUSED_PLAYBACK' || 'PAUSED_RECORDING' => 'paused',
  'STOPPED' => 'stopped',
  'TRANSITIONING' => 'buffering',
  _ => 'idle',
};
