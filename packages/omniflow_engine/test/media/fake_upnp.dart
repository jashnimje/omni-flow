import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One SOAP action the fake was sent.
typedef SoapCall = ({
  String path,
  String service,
  String action,
  Map<String, String> args,
});

/// A UPnP media renderer on loopback, built from the shapes of the UPnP
/// Device Architecture 1.0 (device description, section 2.3, and SOAP
/// control with UPnPError faults, section 3.2) and the AVTransport:1 and
/// RenderingControl:1 service templates. It keeps the transport state the
/// actions change, and fetches a link it is given the way a TV does.
class FakeRenderer {
  FakeRenderer._(this.server, {this.udn = 'uuid:fake-renderer-1'}) {
    server.listen(_handle);
  }

  static Future<FakeRenderer> start({
    String udn = 'uuid:fake-renderer-1',
  }) async => FakeRenderer._(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    udn: udn,
  );

  final HttpServer server;
  final String udn;

  int get port => server.port;

  /// Where the description is served.
  String descriptionPath = '/dmr/description.xml';

  /// A URLBase naming another host, which the client must not follow.
  String? urlBase;

  /// Whether the description lists RenderingControl.
  bool rendering = true;

  final calls = <SoapCall>[];

  /// The requests for anything but SOAP control.
  final gets = <String>[];

  /// Actions answered with this UPnP error code instead.
  final faults = <String, int>{};

  /// Extra actions (a Sonos service), answered with their out arguments.
  final extra = <String, Map<String, String> Function(Map<String, String>)>{};

  /// Called for every action before it is answered.
  void Function(SoapCall call)? onCall;

  String state = 'NO_MEDIA_PRESENT';
  String uri = '';
  String uriMetadata = '';
  int track = 0;
  int positionMs = 0;
  int durationMs = 0;
  String trackUri = '';
  String trackMetadata = '';
  int volume = 20;
  bool muted = false;

  /// What the fake got when it fetched a link it was given: status and
  /// body.
  final fetched = <(int, List<int>)>[];

  /// Whether a SetAVTransportURI to an http link is fetched at once.
  bool fetchLinks = true;

  Future<void> close() => server.close(force: true);

  String description() =>
      '<?xml version="1.0"?>'
      '<root xmlns="urn:schemas-upnp-org:device-1-0">'
      '<specVersion><major>1</major><minor>0</minor></specVersion>'
      '${urlBase == null ? '' : '<URLBase>$urlBase</URLBase>'}'
      '<device>'
      '<deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>'
      '<friendlyName>Fake TV</friendlyName>'
      '<manufacturer>Fake</manufacturer><modelName>R1</modelName>'
      '<UDN>$udn</UDN>'
      '<serviceList>'
      '<service><serviceType>urn:schemas-upnp-org:service:AVTransport:1'
      '</serviceType><serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>'
      '<SCPDURL>avt.xml</SCPDURL><controlURL>upnp/control/AVTransport1'
      '</controlURL><eventSubURL>upnp/event/AVTransport1</eventSubURL>'
      '</service>'
      '${rendering ? '<service><serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType><serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId><SCPDURL>rc.xml</SCPDURL><controlURL>/upnp/control/RenderingControl1</controlURL><eventSubURL>/upnp/event/RenderingControl1</eventSubURL></service>' : ''}'
      '</serviceList></device></root>';

  Future<void> _handle(HttpRequest request) async {
    final body = await utf8.decodeStream(request);
    final soapAction = request.headers.value('soapaction');
    if (request.method == 'GET' || soapAction == null) {
      gets.add(request.uri.path);
      if (request.uri.path == descriptionPath) {
        return _reply(request, 200, description());
      }
      return _reply(request, 404, 'not found');
    }
    final m = RegExp(r'^"?([^#"]+)#([A-Za-z]+)"?$').firstMatch(soapAction)!;
    final service = m[1]!;
    final action = m[2]!;
    final args = soapArgs(body, action);
    final call = (
      path: request.uri.path,
      service: service,
      action: action,
      args: args,
    );
    calls.add(call);
    onCall?.call(call);
    if (faults[action] case final code?) {
      return _reply(request, 500, fault(code));
    }
    final out = extra[action]?.call(args) ?? await _act(action, args);
    if (out == null) return _reply(request, 500, fault(401));
    return _reply(request, 200, response(service, action, out));
  }

  Future<Map<String, String>?> _act(
    String action,
    Map<String, String> args,
  ) async {
    switch (action) {
      case 'SetAVTransportURI':
        uri = args['CurrentURI'] ?? '';
        uriMetadata = args['CurrentURIMetaData'] ?? '';
        trackUri = uri;
        trackMetadata = uriMetadata;
        positionMs = 0;
        state = 'STOPPED';
        final link = Uri.tryParse(uri);
        if (fetchLinks && link != null && link.scheme == 'http') {
          final client = HttpClient();
          try {
            final r = await (await client.getUrl(link)).close();
            final bytes = <int>[];
            await for (final c in r) {
              bytes.addAll(c);
            }
            fetched.add((r.statusCode, bytes));
          } finally {
            client.close(force: true);
          }
        }
        return {};
      case 'Play':
        state = 'PLAYING';
        return {};
      case 'Pause':
        state = 'PAUSED_PLAYBACK';
        return {};
      case 'Stop':
        state = 'STOPPED';
        return {};
      case 'Next':
      case 'Previous':
        return {};
      case 'Seek':
        if (args['Unit'] == 'REL_TIME') {
          final p = args['Target']!.split(':').map(int.parse).toList();
          positionMs = ((p[0] * 60 + p[1]) * 60 + p[2]) * 1000;
        } else if (args['Unit'] == 'TRACK_NR') {
          track = int.parse(args['Target']!);
        }
        return {};
      case 'GetTransportInfo':
        return {
          'CurrentTransportState': state,
          'CurrentTransportStatus': 'OK',
          'CurrentSpeed': '1',
        };
      case 'GetPositionInfo':
        return {
          'Track': '$track',
          'TrackDuration': clock(durationMs),
          'TrackMetaData': trackMetadata,
          'TrackURI': trackUri,
          'RelTime': clock(positionMs),
          'AbsTime': 'NOT_IMPLEMENTED',
          'RelCount': '2147483647',
          'AbsCount': '2147483647',
        };
      case 'GetMediaInfo':
        return {
          'NrTracks': '1',
          'MediaDuration': clock(durationMs),
          'CurrentURI': uri,
          'CurrentURIMetaData': uriMetadata,
          'NextURI': '',
          'NextURIMetaData': '',
          'PlayMedium': 'NETWORK',
          'RecordMedium': 'NOT_IMPLEMENTED',
          'WriteStatus': 'NOT_IMPLEMENTED',
        };
      case 'GetVolume':
        return {'CurrentVolume': '$volume'};
      case 'SetVolume':
        volume = int.parse(args['DesiredVolume']!);
        return {};
      case 'GetMute':
        return {'CurrentMute': muted ? '1' : '0'};
      case 'SetMute':
        muted = args['DesiredMute'] == '1' || args['DesiredMute'] == 'true';
        return {};
    }
    return null;
  }

  static Future<void> _reply(HttpRequest r, int status, String body) async {
    r.response
      ..statusCode = status
      ..headers.contentType = ContentType('text', 'xml', charset: 'utf-8')
      ..write(body);
    await r.response.close();
  }
}

/// The arguments of [action] in a SOAP request body, unescaped once.
Map<String, String> soapArgs(String body, String action) {
  final inner = RegExp('<u:$action[^>]*>([\\s\\S]*)</u:$action>')
      .firstMatch(body)![1]!;
  return {
    for (final m in RegExp(r'<(\w+)>([\s\S]*?)</\1>').allMatches(inner))
      m[1]!: unescape(m[2]!),
    for (final m in RegExp(r'<(\w+)\s*/>').allMatches(inner)) m[1]!: '',
  };
}

String escape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String unescape(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&');

String response(String service, String action, Map<String, String> out) =>
    '<?xml version="1.0"?>'
    '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
    's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>'
    '<u:${action}Response xmlns:u="$service">'
    '${out.entries.map((e) => '<${e.key}>${escape(e.value)}</${e.key}>').join()}'
    '</u:${action}Response></s:Body></s:Envelope>';

String fault(int code) =>
    '<?xml version="1.0"?>'
    '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
    's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>'
    '<s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError'
    '</faultstring><detail><UPnPError '
    'xmlns="urn:schemas-upnp-org:control-1-0"><errorCode>$code</errorCode>'
    '<errorDescription>Fake error $code</errorDescription></UPnPError>'
    '</detail></s:Fault></s:Body></s:Envelope>';

String clock(int ms) {
  final t = ms ~/ 1000;
  return '${t ~/ 3600}:${(t % 3600 ~/ 60).toString().padLeft(2, '0')}:'
      '${(t % 60).toString().padLeft(2, '0')}';
}
