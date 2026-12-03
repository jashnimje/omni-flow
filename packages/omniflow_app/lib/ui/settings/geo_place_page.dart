import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/geo_place_calls.dart';
import '../../state/device_features.dart';
import '../../state/providers.dart';
import '../design/design.dart';
import 'cities.dart';
import 'home_location_page.dart'
    show homeLocationProvider, phoneLocationProvider;
import 'phone_access.dart';

/// Whether this device can tell where it is: a phone. A desktop has no
/// location, so its places go by Wi-Fi.
final geoPlacesHereProvider = Provider<bool>(
  (ref) =>
      ref.watch(deviceFeaturesProvider).backgroundService || Platform.isIOS,
);

/// The radii the slider steps through, in metres: fine steps near the
/// house, coarse ones for a whole neighbourhood.
const geoRadiusStops = <double>[
  50,
  75,
  100,
  150,
  200,
  300,
  500,
  750,
  1000,
  1500,
  2000,
  3000,
  5000,
];

/// "150 m" or "1.5 km".
String radiusWords(double metres) {
  if (metres < 1000) return '${metres.round()} m';
  final km = metres / 1000;
  return '${km == km.roundToDouble() ? km.round() : km.toStringAsFixed(1)} km';
}

/// The nearest stop of [geoRadiusStops] to [metres].
int radiusStop(double metres) {
  var best = 0;
  for (var i = 1; i < geoRadiusStops.length; i++) {
    if ((geoRadiusStops[i] - metres).abs() <
        (geoRadiusStops[best] - metres).abs()) {
      best = i;
    }
  }
  return best;
}

/// Where a circle is, in words: "near Amsterdam", or "where you chose".
String areaPlaceWords(GeoArea area) {
  final near = nearestCity(area.latitude, area.longitude);
  return near == null ? 'where you chose' : 'near ${near.name}';
}

/// The one-line summary of a place's area: "150 m around it, near
/// Amsterdam".
String areaSummary(GeoArea area) =>
    '${radiusWords(area.radiusM)} around it, ${areaPlaceWords(area)}';

/// A place's area on the map, without a map: its centre from this phone's
/// location, home's location or a city, and how wide the circle is. The
/// phone then says when it goes in or out, so arriving counts from the
/// street, before the Wi-Fi joins. [zone] is the place as `zone.list`
/// gives it.
class GeoPlacePage extends ConsumerStatefulWidget {
  const GeoPlacePage({super.key, required this.zone});

  final Json zone;

  static const title = 'Area on the map';

  @override
  ConsumerState<GeoPlacePage> createState() => _GeoPlacePageState();
}

class _GeoPlacePageState extends ConsumerState<GeoPlacePage> {
  final _city = TextEditingController();
  late final GeoArea? _saved = GeoPlaceCalls.areaOf(widget.zone);
  late double? _lat = _saved?.latitude;
  late double? _lon = _saved?.longitude;
  late int _stop = radiusStop(_saved?.radiusM ?? GeoArea.defaultRadiusM);

  /// Where the centre came from, in words, once one is picked here.
  String? _from;
  var _busy = false;
  String? _problem;
  String? _saveError;

  double get _radius => geoRadiusStops[_stop];

  bool get _dirty =>
      _lat != _saved?.latitude ||
      _lon != _saved?.longitude ||
      (_saved != null && _radius != geoRadiusStops[radiusStop(_saved.radiusM)]);

  @override
  void dispose() {
    _city.dispose();
    super.dispose();
  }

  void _centre(double lat, double lon, String from) => setState(() {
    _lat = lat;
    _lon = lon;
    _from = from;
    _problem = null;
  });

  Future<void> _useThisPhone() async {
    final phone = ref.read(phoneLocationProvider);
    setState(() => _problem = null);
    if (!await phone.ask()) {
      if (mounted) {
        setState(
          () => _problem =
              'OmniFlow needs location access to read where this phone is. '
              'Allow it, or pick a city below.',
        );
      }
      return;
    }
    final here = await phone.here();
    if (!mounted) return;
    if (here == null) {
      setState(
        () => _problem =
            'This phone has no location yet. Turn on location, open a map '
            'once, then try again. Or pick a city below.',
      );
      return;
    }
    _centre(here.latitude, here.longitude, 'where this phone is now');
  }

  /// The place as `zone.save` takes it: its own inputs, and [geo].
  Json _zoneWith(Json? geo) => {
    'id': widget.zone['id'],
    'name': widget.zone['name'] ?? widget.zone['id'],
    'wifi': ?widget.zone['wifi'],
    'ble': ?widget.zone['ble'],
    'geo': ?geo,
  };

  Future<void> _save(Json? geo) async {
    setState(() {
      _busy = true;
      _saveError = null;
    });
    final saved = await ref.read(engineApiProvider).saveZone(_zoneWith(geo));
    if (!mounted) return;
    setState(() => _busy = false);
    if (!saved.ok) {
      setState(() => _saveError = 'The area did not save. Try again.');
      return;
    }
    await ref.read(devicesProvider.notifier).refresh();
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  Future<void> _remove() async {
    final yes = await confirm(
      context,
      title: 'Remove the area?',
      body:
          'The phone stops watching this circle. Wi-Fi and a beacon keep '
          'working as before.',
      action: 'Remove',
      destructive: true,
    );
    if (yes) await _save(null);
  }

  @override
  Widget build(BuildContext context) {
    final here = ref.watch(geoPlacesHereProvider);
    final access = ref.watch(phoneAccessStateProvider).value;
    final home = ref.watch(homeLocationProvider).value;
    final query = _city.text.trim();
    final found = searchCities(query);
    final lat = _lat;
    final lon = _lon;
    final area = lat == null || lon == null ? null : GeoArea(lat, lon, _radius);
    final name = '${widget.zone['name'] ?? 'this place'}';
    return FormPage(
      key: const ValueKey('geo-place-page'),
      title: GeoPlacePage.title,
      dirty: _dirty,
      discardWhat: 'this area',
      onCommit: area == null || _busy ? null : () => _save(area.toJson()),
      commitKey: const ValueKey('geo-save'),
      missing: area == null ? 'Pick where the circle goes first.' : null,
      saveError: _saveError,
      secondaryLabel: _saved == null ? null : 'Remove the area',
      onSecondary: _saved == null || _busy ? null : _remove,
      banners: [
        if (!here)
          OmniBanner.info(
            key: const ValueKey('geo-not-here'),
            'Areas on the map are for phones, which know where they are. '
            'This device has no location, so it tells $name by Wi-Fi. A '
            'phone in your home uses the area you set here.',
          ),
        if (here && access?.locationAlways == false)
          OmniBanner.warning(
            key: const ValueKey('geo-needs-always'),
            'With the screen off, Android tells OmniFlow about this area only '
            'when it may use location all the time.',
            actionLabel: 'Allow',
            onAction: () async {
              await ref.read(phoneAccessProvider).askLocationAlways();
              ref.invalidate(phoneAccessStateProvider);
            },
          ),
        if (_problem case final p?)
          OmniBanner.warning(p, key: const ValueKey('geo-problem')),
      ],
      children: (context) => [
        Text(
          'A circle around $name. When this phone goes inside it, you count '
          'as here, even before it joins the Wi-Fi.',
          style: OmniText.captionOf(context),
        ),
        const OmniSectionHeader('Where'),
        OmniListRow(
          key: const ValueKey('geo-centre'),
          icon: OmniIcons.place,
          title: area == null
              ? 'Not picked yet'
              : 'Circle ${areaPlaceWords(area)}',
          subtitle: area == null
              ? 'Use this phone\'s location, home\'s, or a city'
              : _from ?? 'The centre you saved',
        ),
        if (here)
          OmniButton(
            key: const ValueKey('geo-use-phone'),
            label: 'Use my current location',
            icon: OmniIcons.place,
            onPressed: _busy ? null : _useThisPhone,
          ),
        if (home != null && home.isSet)
          OmniListRow(
            key: const ValueKey('geo-use-home'),
            icon: OmniIcons.home,
            title: 'Use home\'s location',
            subtitle: 'The place set in Home location',
            onTap: () =>
                _centre(home.latitude!, home.longitude!, 'home\'s location'),
          ),
        const OmniSectionHeader('Or pick a city'),
        TextField(
          key: const ValueKey('geo-city-search'),
          controller: _city,
          textInputAction: TextInputAction.search,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            prefixIcon: Icon(OmniIcons.search),
            hintText: 'Search for a city',
          ),
          onChanged: (_) => setState(() {}),
        ),
        if (query.isNotEmpty && found.isEmpty)
          Padding(
            key: const ValueKey('geo-no-city'),
            padding: const EdgeInsets.only(top: OmniSpace.sm),
            child: Text(
              'No city by that name in the list. Try the nearest big city.',
              style: OmniText.captionOf(context),
            ),
          ),
        for (final c in found)
          OmniListRow(
            key: ValueKey('geo-city-${c.name}'),
            icon: OmniIcons.place,
            title: c.name,
            subtitle: c.country,
            onTap: () {
              _city.clear();
              _centre(c.latitude, c.longitude, 'the middle of ${c.label}');
              FocusScope.of(context).unfocus();
            },
          ),
        const OmniSectionHeader('How wide'),
        OmniLabelledSlider(
          key: const ValueKey('geo-radius'),
          label: 'Circle',
          value: _stop.toDouble(),
          min: 0,
          max: (geoRadiusStops.length - 1).toDouble(),
          step: 1,
          format: (v) => radiusWords(geoRadiusStops[v.round()]),
          onChanged: (v) => setState(() => _stop = v.round()),
          onChangeEnd: (v) => setState(() => _stop = v.round()),
        ),
        Padding(
          padding: const EdgeInsets.only(top: OmniSpace.xs),
          child: Text(
            'Wider notices you sooner, and a neighbour\'s house may count '
            'too. Around a city, pick 2 km or more.',
            style: OmniText.captionOf(context),
          ),
        ),
      ],
    );
  }
}
