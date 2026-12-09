import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';

class DistrictCoordinate {
  final double latitude;
  final double longitude;
  const DistrictCoordinate(this.latitude, this.longitude);
}

class DistrictBoundary {
  final String name;
  // Each polygon contains an exterior ring followed by any interior holes.
  final List<List<List<DistrictCoordinate>>> polygons;

  const DistrictBoundary({required this.name, required this.polygons});

  static Future<Map<String, DistrictBoundary>>? _cached;

  static Future<Map<String, DistrictBoundary>> loadAll() =>
      _cached ??= _loadAll();

  static Future<Map<String, DistrictBoundary>> _loadAll() async {
    final data = jsonDecode(
      await rootBundle.loadString('assets/ulaanbaatar_districts.geojson'),
    ) as Map<String, dynamic>;
    final boundaries = <String, DistrictBoundary>{};
    for (final rawFeature in data['features'] as List) {
      final feature = rawFeature as Map<String, dynamic>;
      final properties = feature['properties'] as Map<String, dynamic>;
      final geometry = feature['geometry'] as Map<String, dynamic>;
      final rawCoordinates = geometry['coordinates'] as List;
      final rawPolygons = geometry['type'] == 'MultiPolygon'
          ? rawCoordinates
          : [rawCoordinates];
      final polygons = rawPolygons.map((rawPolygon) {
        return (rawPolygon as List).map((rawRing) {
          return (rawRing as List).map((rawPoint) {
            final point = rawPoint as List;
            return DistrictCoordinate(
              (point[1] as num).toDouble(),
              (point[0] as num).toDouble(),
            );
          }).toList();
        }).toList();
      }).toList();
      final boundary = DistrictBoundary(
        name: properties['name_mn'] as String,
        polygons: polygons,
      );
      boundaries[boundary.name] = boundary;
    }
    return boundaries;
  }

  List<List<DistrictCoordinate>> get outerRings =>
      polygons.map((polygon) => polygon.first).toList();

  DistrictCoordinate get center {
    final points = outerRings.expand((ring) => ring).toList();
    final minLat = points
        .map((p) => p.latitude)
        .reduce((a, b) => a < b ? a : b);
    final maxLat = points
        .map((p) => p.latitude)
        .reduce((a, b) => a > b ? a : b);
    final minLon = points
        .map((p) => p.longitude)
        .reduce((a, b) => a < b ? a : b);
    final maxLon = points
        .map((p) => p.longitude)
        .reduce((a, b) => a > b ? a : b);
    return DistrictCoordinate((minLat + maxLat) / 2, (minLon + maxLon) / 2);
  }

  int get suggestedZoom {
    final points = outerRings.expand((ring) => ring).toList();
    final latitudes = points.map((p) => p.latitude);
    final longitudes = points.map((p) => p.longitude);
    final latSpan =
        latitudes.reduce((a, b) => a > b ? a : b) -
        latitudes.reduce((a, b) => a < b ? a : b);
    final lonSpan =
        longitudes.reduce((a, b) => a > b ? a : b) -
        longitudes.reduce((a, b) => a < b ? a : b);
    final mercatorLatSpan =
        latSpan / math.cos(center.latitude * math.pi / 180).abs();
    final span = math.max(lonSpan, mercatorLatSpan);
    return (math.log(340 * 360 / (256 * span)) / math.ln2)
        .floor()
        .clamp(8, 12)
        .toInt();
  }

  bool contains(double latitude, double longitude) => polygons.any((polygon) {
    if (!_insideRing(polygon.first, latitude, longitude)) return false;
    return !polygon
        .skip(1)
        .any((hole) => _insideRing(hole, latitude, longitude));
  });

  bool _insideRing(
    List<DistrictCoordinate> ring,
    double latitude,
    double longitude,
  ) {
    var inside = false;
    for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final a = ring[i], b = ring[j];
      final cross =
          (longitude - a.longitude) * (b.latitude - a.latitude) -
          (latitude - a.latitude) * (b.longitude - a.longitude);
      if (cross.abs() < 1e-9 &&
          longitude >= math.min(a.longitude, b.longitude) - 1e-9 &&
          longitude <= math.max(a.longitude, b.longitude) + 1e-9 &&
          latitude >= math.min(a.latitude, b.latitude) - 1e-9 &&
          latitude <= math.max(a.latitude, b.latitude) + 1e-9) {
        return true;
      }
      final crosses = (a.latitude > latitude) != (b.latitude > latitude);
      if (crosses &&
          longitude <
              (b.longitude - a.longitude) *
                      (latitude - a.latitude) /
                      (b.latitude - a.latitude) +
                  a.longitude) {
        inside = !inside;
      }
    }
    return inside;
  }
}
