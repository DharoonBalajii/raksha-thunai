import 'package:flutter/material.dart';

import '../models/safe_place.dart';
import '../services/location_service.dart';
import '../services/safe_zone_service.dart';
import '../theme/home_theme.dart';
import '../widgets/safe_place_row.dart';
import '../widgets/ui.dart';

/// Standalone "what's near me right now" lookup — no incident required.
class NearbyHelpScreen extends StatefulWidget {
  const NearbyHelpScreen({super.key});

  @override
  State<NearbyHelpScreen> createState() => _NearbyHelpScreenState();
}

class _NearbyHelpScreenState extends State<NearbyHelpScreen> {
  final _locationService = LocationService();
  final _safeZoneService = SafeZoneService();

  bool _loading = true;
  bool _noLocation = false;

  /// Null if the search failed.
  List<SafePlace>? _places;
  String? _missing;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final location = await _locationService.getRecentLocation() ?? await _locationService.getCurrentLocation();
    final found = location == null
        ? null
        : await _safeZoneService.findNearbySafePlaces(
            latitude: location.latitude,
            longitude: location.longitude,
          );
    if (!mounted) return;
    setState(() {
      _places = found == null ? null : SafePlace.mix(found.places, 10);
      _missing = found == null || found.complete ? null : notFoundYet(found.places);
      _loading = false;
      _noLocation = location == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final places = _places;
    final missing = _missing;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: const Text('Nearby help'),
        actions: [
          TextButton(onPressed: _loading ? null : _load, child: const Text('Refresh')),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              children: [
                if (_loading)
                  const Notice('Looking for places near you.')
                else if (_noLocation)
                  const Notice(
                    'Your location is not available. Turn on location, then refresh.',
                    color: HomeColors.sosCrimson,
                  )
                else if (places == null)
                  const Notice(
                    "Couldn't search the map. Check your connection, then refresh.",
                    color: HomeColors.sosCrimson,
                  )
                else if (places.isEmpty)
                  const Notice(nothingNearby)
                else ...[
                  for (final place in places) SafePlaceRow(place: place),
                  if (missing != null) Notice(missing),
                ],
              ],
            ),
          ),
          const SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 12),
              child: SizedBox(width: double.infinity, child: CallEmergencyButton()),
            ),
          ),
        ],
      ),
    );
  }
}
