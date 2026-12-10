import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

enum _PickTarget { start, destination }

class UnsafeZoneRecord {
  final String title;
  final LatLng location;
  final double radiusMeters;
  final int riskLevel; // 1 = Medium (Dark Amber), 2 = High (Dark Crimson)

  const UnsafeZoneRecord({
    required this.title,
    required this.location,
    this.radiusMeters = 250,
    required this.riskLevel,
  });
}

class RouteSafetyMapScreen extends StatefulWidget {
  const RouteSafetyMapScreen({super.key});

  @override
  State<RouteSafetyMapScreen> createState() => _RouteSafetyMapScreenState();
}

class _RouteSafetyMapScreenState extends State<RouteSafetyMapScreen> {
  static const LatLng _fallbackCenter = LatLng(30.2686, 78.0071);

  final MapController _mapController = MapController();

  LatLng? _currentUserPos;
  LatLng? _startPoint;
  LatLng? _endPoint;
  _PickTarget _pickTarget = _PickTarget.destination;

  bool _didInitialMove = false;
  bool _isLoadingRoute = false;
  String? _errorMsg;
  String? _activeAlert;
  String? _aheadWarning;
  String? _routeSummary;

  List<Polyline> _routeSegments = [];
  List<LatLng> _currentRoutePoints = [];
  StreamSubscription<Position>? _positionSub;

  final List<UnsafeZoneRecord> _pastRecords = const [
    UnsafeZoneRecord(
      title: 'High Risk Stretch - Previous Incident Record',
      location: LatLng(30.3015, 78.0265),
      radiusMeters: 300,
      riskLevel: 2,
    ),
    UnsafeZoneRecord(
      title: 'Caution Zone - Low Lighting Record',
      location: LatLng(30.2830, 78.0150),
      radiusMeters: 250,
      riskLevel: 1,
    ),
    UnsafeZoneRecord(
      title: 'Isolated Stretch Alert',
      location: LatLng(30.3120, 78.0340),
      radiusMeters: 220,
      riskLevel: 2,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _initLocationStream();
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    super.dispose();
  }

  Future<void> _initLocationStream() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return;

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return;
    }

    try {
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      final latLng = LatLng(pos.latitude, pos.longitude);
      _handleNewUserLocation(latLng, moveOnce: true);
    } catch (_) {}

    _positionSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 10,
      ),
    ).listen((pos) {
      final latLng = LatLng(pos.latitude, pos.longitude);
      _handleNewUserLocation(latLng, moveOnce: false);
    });
  }

  void _handleNewUserLocation(LatLng latLng, {required bool moveOnce}) {
    if (!mounted) return;
    setState(() {
      _currentUserPos = latLng;
      // Agar user ne start khud set nahi kiya hai toh live location start ban sakti hai
      _startPoint ??= latLng;
    });

    if (moveOnce && !_didInitialMove) {
      _didInitialMove = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _mapController.move(latLng, 14.5);
        }
      });
    }

    _evaluateProximityAndAheadRisk(latLng);
  }

  Future<void> _recenterToUser() async {
    LatLng? target = _currentUserPos;
    if (target == null) {
      try {
        final pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
        );
        target = LatLng(pos.latitude, pos.longitude);
        if (mounted) setState(() => _currentUserPos = target);
      } catch (_) {
        target = _fallbackCenter;
      }
    }
    _mapController.move(target, 15.0);
  }

  Future<void> _onMapTap(LatLng point) async {
    setState(() {
      _errorMsg = null;
      if (_pickTarget == _PickTarget.start) {
        _startPoint = point;
        if (_endPoint == null) {
          _pickTarget = _PickTarget.destination;
        }
      } else {
        _endPoint = point;
      }
    });

    if (_startPoint != null && _endPoint != null) {
      await _fetchAndColorRoute(start: _startPoint!, end: _endPoint!);
    }
  }

  void _resetPoints() {
    setState(() {
      _startPoint = _currentUserPos;
      _endPoint = null;
      _routeSegments = [];
      _currentRoutePoints = [];
      _routeSummary = null;
      _aheadWarning = null;
      _errorMsg = null;
      _pickTarget = _PickTarget.destination;
    });
  }

  Future<void> _fetchAndColorRoute({
    required LatLng start,
    required LatLng end,
  }) async {
    setState(() {
      _isLoadingRoute = true;
      _errorMsg = null;
    });

    final uri = Uri.parse(
      'https://router.project-osrm.org/route/v1/driving/'
      '${start.longitude},${start.latitude};'
      '${end.longitude},${end.latitude}'
      '?overview=full&geometries=geojson',
    );

    try {
      final res = await http.get(uri);
      if (res.statusCode != 200) {
        if (mounted) {
          setState(() {
            _errorMsg = 'Route fetch failed (${res.statusCode})';
            _isLoadingRoute = false;
          });
        }
        return;
      }

      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      final routes = decoded['routes'] as List<dynamic>?;
      if (routes == null || routes.isEmpty) {
        if (mounted) {
          setState(() {
            _errorMsg = 'Route nahi mila, doosri location tap karein.';
            _isLoadingRoute = false;
          });
        }
        return;
      }

      final routeObj = routes[0] as Map<String, dynamic>;
      final distanceKm = ((routeObj['distance'] as num?) ?? 0) / 1000.0;
      final durationMin = (((routeObj['duration'] as num?) ?? 0) / 60.0).round();

      final coords = routeObj['geometry']['coordinates'] as List<dynamic>;
      final points = coords
          .map(
            (c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
          )
          .toList();

      final segments = <Polyline>[];
      for (int i = 0; i < points.length - 1; i++) {
        final p1 = points[i];
        final p2 = points[i + 1];
        segments.add(
          Polyline(
            points: [p1, p2],
            strokeWidth: 6.5,
            color: _darkColorForSegment(p1, p2),
          ),
        );
      }

      if (mounted) {
        setState(() {
          _currentRoutePoints = points;
          _routeSegments = segments;
          _routeSummary = '${distanceKm.toStringAsFixed(1)} km • ~$durationMin min';
          _isLoadingRoute = false;
        });
        if (_currentUserPos != null) {
          _evaluateProximityAndAheadRisk(_currentUserPos!);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMsg = 'Error loading route: $e';
          _isLoadingRoute = false;
        });
      }
    }
  }

  Color _darkColorForSegment(LatLng p1, LatLng p2) {
    final midLat = (p1.latitude + p2.latitude) / 2;
    final midLng = (p1.longitude + p2.longitude) / 2;

    int maxRisk = 0;
    for (final zone in _pastRecords) {
      final distance = Geolocator.distanceBetween(
        midLat,
        midLng,
        zone.location.latitude,
        zone.location.longitude,
      );
      if (distance <= zone.radiusMeters && zone.riskLevel > maxRisk) {
        maxRisk = zone.riskLevel;
      }
    }

    if (maxRisk == 2) return const Color(0xFF7F1D1D); // Dark Crimson
    if (maxRisk == 1) return const Color(0xFF92400E); // Dark Amber
    return const Color(0xFF065F46); // Dark Forest Green
  }

  void _evaluateProximityAndAheadRisk(LatLng current) {
    String? immediateAlert;
    String? upcomingWarning;

    for (final zone in _pastRecords) {
      final dist = Geolocator.distanceBetween(
        current.latitude,
        current.longitude,
        zone.location.latitude,
        zone.location.longitude,
      );
      if (dist <= zone.radiusMeters) {
        immediateAlert = '${zone.title} (${dist.round()}m door)';
        break;
      }
    }

    if (_currentRoutePoints.isNotEmpty) {
      int nearestIdx = 0;
      double minDist = double.infinity;

      for (int i = 0; i < _currentRoutePoints.length; i++) {
        final d = Geolocator.distanceBetween(
          current.latitude,
          current.longitude,
          _currentRoutePoints[i].latitude,
          _currentRoutePoints[i].longitude,
        );
        if (d < minDist) {
          minDist = d;
          nearestIdx = i;
        }
      }

      double aheadDistance = 0;
      for (int i = nearestIdx; i < _currentRoutePoints.length - 1; i++) {
        final a = _currentRoutePoints[i];
        final b = _currentRoutePoints[i + 1];
        aheadDistance += Geolocator.distanceBetween(
          a.latitude,
          a.longitude,
          b.latitude,
          b.longitude,
        );
        if (aheadDistance > 600) break;

        for (final zone in _pastRecords) {
          final zDist = Geolocator.distanceBetween(
            b.latitude,
            b.longitude,
            zone.location.latitude,
            zone.location.longitude,
          );
          if (zDist <= zone.radiusMeters) {
            final levelLabel =
                zone.riskLevel == 2 ? 'High Risk' : 'Caution Zone';
            upcomingWarning =
                'Aage ~${aheadDistance.round()}m par $levelLabel: ${zone.title}';
            break;
          }
        }
        if (upcomingWarning != null) break;
      }
    }

    if (mounted) {
      setState(() {
        _activeAlert = immediateAlert;
        _aheadWarning = upcomingWarning;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D0F14),
      appBar: AppBar(
        title: const Text('SHE-LD Route Map'),
        backgroundColor: const Color(0xFF161922),
        actions: [
          IconButton(
            tooltip: 'Reset Route',
            icon: const Icon(Icons.close, color: Colors.white70),
            onPressed: _resetPoints,
          ),
        ],
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _currentUserPos ?? _fallbackCenter,
              initialZoom: 14.0,
              minZoom: 4.0,
              maxZoom: 18.5,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all,
              ),
              onTap: (tapPosition, point) => _onMapTap(point),
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.example.she_ld',
              ),
              CircleLayer(
                circles: _pastRecords.map<CircleMarker<Object>>((zone) {
                  final baseColor = zone.riskLevel == 2
                      ? const Color(0xFF7F1D1D)
                      : const Color(0xFF92400E);
                  return CircleMarker(
                    point: zone.location,
                    radius: zone.radiusMeters,
                    useRadiusInMeter: true,
                    color: baseColor.withValues(alpha: 0.24),
                    borderColor: baseColor,
                  );
                }).toList(),
              ),
              PolylineLayer(polylines: _routeSegments),
              MarkerLayer(
                markers: [
                  if (_startPoint != null)
                    Marker(
                      point: _startPoint!,
                      child: const Icon(
                        Icons.radio_button_checked,
                        color: Color(0xFF1E3A8A),
                        size: 26,
                      ),
                    ),
                  if (_endPoint != null)
                    Marker(
                      point: _endPoint!,
                      child: const Icon(
                        Icons.location_on,
                        color: Color(0xFF7F1D1D),
                        size: 34,
                      ),
                    ),
                  if (_currentUserPos != null)
                    Marker(
                      point: _currentUserPos!,
                      child: const Icon(
                        Icons.navigation,
                        color: Color(0xFF0F766E),
                        size: 28,
                      ),
                    ),
                ],
              ),
            ],
          ),

          // Top Floating Selector Pill (Google Maps search/pin style)
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF161922).withValues(alpha: 0.96),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black45,
                        blurRadius: 8,
                        offset: Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: Text(
                            _startPoint == null ? 'Start' : 'Start ✓',
                            style: const TextStyle(fontSize: 12),
                          ),
                          selected: _pickTarget == _PickTarget.start,
                          selectedColor: const Color(0xFF1E3A8A),
                          backgroundColor: const Color(0xFF232836),
                          labelStyle: const TextStyle(color: Colors.white),
                          onSelected: (_) =>
                              setState(() => _pickTarget = _PickTarget.start),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: Text(
                            _endPoint == null ? 'Destination' : 'Destination ✓',
                            style: const TextStyle(fontSize: 12),
                          ),
                          selected: _pickTarget == _PickTarget.destination,
                          selectedColor: const Color(0xFF7F1D1D),
                          backgroundColor: const Color(0xFF232836),
                          labelStyle: const TextStyle(color: Colors.white),
                          onSelected: (_) => setState(
                            () => _pickTarget = _PickTarget.destination,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_errorMsg != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF78350F),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _errorMsg!,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ],
                if (_activeAlert != null || _aheadWarning != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _activeAlert != null
                          ? const Color(0xFF7F1D1D)
                          : const Color(0xFF78350F),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _activeAlert != null
                          ? 'Alert: $_activeAlert'
                          : _aheadWarning!,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Google Maps style Re-center FAB
          Positioned(
            right: 16,
            bottom: 112,
            child: FloatingActionButton(
              mini: true,
              backgroundColor: const Color(0xFF161922),
              foregroundColor: Colors.tealAccent,
              onPressed: _recenterToUser,
              child: const Icon(Icons.my_location),
            ),
          ),

          if (_isLoadingRoute)
            const Center(child: CircularProgressIndicator()),

          // Bottom Route & Dark Risk Legend Sheet
          Positioned(
            bottom: 14,
            left: 14,
            right: 14,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
              decoration: BoxDecoration(
                color: const Color(0xFF161922).withValues(alpha: 0.96),
                borderRadius: BorderRadius.circular(16),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black45,
                    blurRadius: 10,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _routeSummary ??
                        'Map par tap karke Start / Destination set karein',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      Text(
                        '🟢 Safe',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      Text(
                        '🟠 Caution',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      Text(
                        '🔴 High Risk',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}