import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' as ll;

import '../services/launch_service.dart';
import '../theme/home_theme.dart';
import 'ui.dart';

/// A position as text first. The map downloads tiles, so it only loads when
/// someone asks for it.
class LocationBlock extends StatefulWidget {
  final double latitude;
  final double longitude;
  final String detail;

  const LocationBlock({super.key, required this.latitude, required this.longitude, required this.detail});

  @override
  State<LocationBlock> createState() => _LocationBlockState();
}

class _LocationBlockState extends State<LocationBlock> {
  bool _showMap = false;

  @override
  Widget build(BuildContext context) {
    final point = ll.LatLng(widget.latitude, widget.longitude);
    return Column(
      children: [
        InfoRow(
          icon: Icons.location_on_outlined,
          iconColor: HomeColors.statusGreen,
          title: '${widget.latitude.toStringAsFixed(5)}, ${widget.longitude.toStringAsFixed(5)}',
          detail: widget.detail,
          onTap: () => openInMaps(widget.latitude, widget.longitude),
          trailing: TextButton(
            onPressed: () => setState(() => _showMap = !_showMap),
            child: Text(_showMap ? 'Hide map' : 'Show map'),
          ),
        ),
        if (_showMap)
          SizedBox(
            height: 220,
            child: FlutterMap(
              // Re-centers when the position changes.
              key: ValueKey(point),
              options: MapOptions(
                initialCenter: point,
                initialZoom: 16,
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.pinchZoom | InteractiveFlag.doubleTapZoom,
                ),
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.dharoonbalajii.ai_women_safety',
                  tileDisplay: const TileDisplay.instantaneous(),
                ),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: point,
                      width: 32,
                      height: 32,
                      child: const Icon(Icons.my_location, color: HomeColors.sosCrimson, size: 28),
                    ),
                  ],
                ),
                const SimpleAttributionWidget(source: Text('OpenStreetMap contributors')),
              ],
            ),
          ),
      ],
    );
  }
}
