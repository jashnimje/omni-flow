import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// The server a speed test uses unless the user picks another: Cloudflare's
/// public speed test, which needs no key. Any server with the same two
/// endpoints works (its worker is open source): `GET /__down?bytes=N`
/// sends N bytes, and `POST /__up` takes a body and answers.
const defaultSpeedServer = 'https://speed.cloudflare.com';

/// One timed transfer.
typedef SpeedSample = ({int bytes, Duration took});

/// The server side of a speed test. [HttpSpeedServer] is the real one.
abstract interface class SpeedServer {
  /// The wait for the first byte of an empty download: the latency.
  Future<Duration> ping();

  /// Downloads [bytes], timed from the first byte to the last, so the
  /// latency is not counted as transfer time.
  Future<SpeedSample> download(int bytes);

  /// Uploads [bytes], timed from the first byte sent to the reply.
  Future<SpeedSample> upload(int bytes);

  Future<void> close();
}

/// A speed test server reached over HTTP.
class HttpSpeedServer implements SpeedServer {
  HttpSpeedServer(String base, {HttpClient? client})
    : _base = Uri.parse(base.endsWith('/') ? base : '$base/'),
      _client = client ?? (HttpClient()..userAgent = 'OmniFlow speed test');

  final Uri _base;
  final HttpClient _client;
  static const _timeout = Duration(seconds: 30);

  Uri _down(int bytes) => _base.resolve('__down?bytes=$bytes');

  @override
  Future<Duration> ping() async {
    final watch = Stopwatch()..start();
    final request = await _client.getUrl(_down(0)).timeout(_timeout);
    final response = await request.close().timeout(_timeout);
    final first = watch.elapsed;
    await response.drain<void>().timeout(_timeout);
    _check(response);
    return first;
  }

  @override
  Future<SpeedSample> download(int bytes) async {
    final request = await _client.getUrl(_down(bytes)).timeout(_timeout);
    final response = await request.close().timeout(_timeout);
    _check(response);
    var got = 0;
    Stopwatch? watch;
    await response
        .forEach((chunk) {
          watch ??= Stopwatch()..start();
          got += chunk.length;
        })
        .timeout(_timeout);
    return (bytes: got, took: watch?.elapsed ?? Duration.zero);
  }

  @override
  Future<SpeedSample> upload(int bytes) async {
    final body = Uint8List(bytes);
    final watch = Stopwatch()..start();
    final request = await _client
        .postUrl(_base.resolve('__up'))
        .timeout(_timeout);
    request.headers.contentType = ContentType.binary;
    request.contentLength = bytes;
    request.add(body);
    final response = await request.close().timeout(_timeout);
    await response.drain<void>().timeout(_timeout);
    _check(response);
    return (bytes: bytes, took: watch.elapsed);
  }

  static void _check(HttpClientResponse r) {
    if (r.statusCode >= 400) {
      throw HttpException('the speed test server answered ${r.statusCode}');
    }
  }

  @override
  Future<void> close() async => _client.close(force: true);
}

/// The [p] quantile (0 to 1) of [values], interpolated.
double percentile(List<double> values, double p) {
  if (values.isEmpty) return 0;
  final sorted = [...values]..sort();
  final at = (sorted.length - 1) * p;
  final lo = at.floor();
  final hi = at.ceil();
  return sorted[lo] + (sorted[hi] - sorted[lo]) * (at - lo);
}

double median(List<double> values) => percentile(values, 0.5);

/// The mean change between one latency and the next.
double jitterOf(List<double> values) {
  if (values.length < 2) return 0;
  var sum = 0.0;
  for (var i = 1; i < values.length; i++) {
    sum += (values[i] - values[i - 1]).abs();
  }
  return sum / (values.length - 1);
}

/// [bytes] over [took] in megabits a second.
double mbpsOf(int bytes, Duration took) {
  final seconds = math.max(took.inMicroseconds, 1) / 1e6;
  return bytes * 8 / seconds / 1e6;
}

/// One finished test.
class SpeedResult {
  const SpeedResult({
    required this.at,
    required this.server,
    required this.latencyMs,
    required this.jitterMs,
    required this.downloadMbps,
    required this.uploadMbps,
    required this.bytesDown,
    required this.bytesUp,
  });

  static SpeedResult? fromJson(Object? j) {
    if (j is! Map) return null;
    final at = DateTime.tryParse('${j['at']}');
    if (at == null) return null;
    double n(String k) => (j[k] as num?)?.toDouble() ?? 0;
    return SpeedResult(
      at: at,
      server: '${j['server'] ?? ''}',
      latencyMs: n('latencyMs'),
      jitterMs: n('jitterMs'),
      downloadMbps: n('downloadMbps'),
      uploadMbps: n('uploadMbps'),
      bytesDown: (j['bytesDown'] as num?)?.toInt() ?? 0,
      bytesUp: (j['bytesUp'] as num?)?.toInt() ?? 0,
    );
  }

  final DateTime at;
  final String server;
  final double latencyMs;
  final double jitterMs;
  final double downloadMbps;
  final double uploadMbps;
  final int bytesDown;
  final int bytesUp;

  static double _round(double v) => double.parse(v.toStringAsFixed(1));

  Map<String, Object?> toJson() => {
    'at': at.toUtc().toIso8601String(),
    'server': server,
    'latencyMs': _round(latencyMs),
    'jitterMs': _round(jitterMs),
    'downloadMbps': _round(downloadMbps),
    'uploadMbps': _round(uploadMbps),
    'bytesDown': bytesDown,
    'bytesUp': bytesUp,
  };
}

/// A test as the public speed test runs one: latency from a run of empty
/// requests (the median, with jitter as the mean change between them),
/// then downloads and uploads of growing size, the speed being the 90th
/// percentile of the transfers. A size is not tried once one transfer has
/// taken longer than [slowTransfer], so a slow link is not kept busy.
class SpeedTest {
  SpeedTest(this.server, {this.label = defaultSpeedServer});

  final SpeedServer server;
  final String label;

  static const pings = 10;
  static const downloads = [
    (100000, 3),
    (1000000, 3),
    (10000000, 2),
    (25000000, 1),
  ];
  static const uploads = [(100000, 3), (1000000, 3), (10000000, 2)];
  static const slowTransfer = Duration(seconds: 4);

  /// Transfers shorter than this say more about the latency than the
  /// speed, so they count only when nothing longer was measured.
  static const _tooShort = Duration(milliseconds: 10);

  Future<SpeedResult> run({void Function(String stage)? onStage}) async {
    onStage?.call('latency');
    final latencies = <double>[];
    for (var i = 0; i < pings; i++) {
      latencies.add((await server.ping()).inMicroseconds / 1000);
    }
    onStage?.call('download');
    final down = await _ladder(downloads, server.download);
    onStage?.call('upload');
    final up = await _ladder(uploads, server.upload);
    return SpeedResult(
      at: DateTime.now().toUtc(),
      server: label,
      latencyMs: median(latencies),
      jitterMs: jitterOf(latencies),
      downloadMbps: speedOf(down.samples),
      uploadMbps: speedOf(up.samples),
      bytesDown: down.bytes,
      bytesUp: up.bytes,
    );
  }

  Future<({List<SpeedSample> samples, int bytes})> _ladder(
    List<(int, int)> steps,
    Future<SpeedSample> Function(int bytes) send,
  ) async {
    final samples = <SpeedSample>[];
    var total = 0;
    for (final (size, count) in steps) {
      var slow = false;
      for (var i = 0; i < count; i++) {
        final s = await send(size);
        samples.add(s);
        total += s.bytes;
        if (s.took > slowTransfer) slow = true;
      }
      if (slow) break;
    }
    return (samples: samples, bytes: total);
  }

  /// The 90th percentile of [samples] in megabits a second.
  static double speedOf(List<SpeedSample> samples) {
    final timed = [
      for (final s in samples)
        if (s.took >= _tooShort) mbpsOf(s.bytes, s.took),
    ];
    if (timed.isNotEmpty) return percentile(timed, 0.9);
    return percentile([for (final s in samples) mbpsOf(s.bytes, s.took)], 0.9);
  }
}
