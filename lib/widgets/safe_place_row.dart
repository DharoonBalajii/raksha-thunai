import 'package:flutter/material.dart';

import '../models/safe_place.dart';
import '../services/launch_service.dart';
import '../theme/home_theme.dart';
import 'ui.dart';

/// When the search worked and there is still nothing to show.
const nothingNearby = 'No police station or hospital found within 10 km, and no shop close by.';

/// What is missing from [places] because looking farther away failed.
String? notFoundYet(List<SafePlace> places) {
  bool has(SafePlaceType type) => places.any((place) => place.type == type);
  final missing = [
    if (!has(SafePlaceType.police)) 'police station',
    if (!has(SafePlaceType.hospital)) 'hospital',
  ];
  return missing.isEmpty ? null : "No ${missing.join(' or ')} found nearby yet. Couldn't search farther away.";
}

/// A nearby place; tapping it opens the way there in the maps app.
class SafePlaceRow extends StatelessWidget {
  final SafePlace place;
  const SafePlaceRow({super.key, required this.place});

  @override
  Widget build(BuildContext context) {
    return InfoRow(
      icon: switch (place.type) {
        SafePlaceType.police => Icons.local_police_outlined,
        SafePlaceType.hospital => Icons.local_hospital_outlined,
        SafePlaceType.publicPlace => Icons.storefront_outlined,
      },
      title: place.title,
      detail: place.detail,
      trailing: Text(place.distanceLabel, style: HomeText.body(color: HomeColors.textPrimary)),
      onTap: () => openInMaps(place.latitude, place.longitude),
    );
  }
}
