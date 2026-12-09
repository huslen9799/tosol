import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:url_launcher/url_launcher.dart';

import 'map_tile.dart';
import 'district_boundary.dart';

class MapPoint {
  final double latitude, longitude;
  const MapPoint(this.latitude, this.longitude);
}

class MapPin {
  final MapPoint point;
  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final Color? color;
  const MapPin(
    this.point,
    this.label, {
    this.onTap,
    this.selected = false,
    this.color,
  });
}

/// Web Mercator map. Coordinates are stored separately from the written address.
class LocationMap extends StatefulWidget {
  final MapPoint initialCenter;
  final List<MapPin> pins;
  final ValueChanged<MapPoint>? onSelect;
  final ValueChanged<String>? onBoundsChanged;
  final Widget Function(String url)? tileBuilder;
  final DistrictBoundary? districtBoundary;
  final int initialZoom;
  const LocationMap({
    super.key,
    this.initialCenter = const MapPoint(47.9185, 106.9177),
    this.pins = const [],
    this.onSelect,
    this.onBoundsChanged,
    this.tileBuilder,
    this.districtBoundary,
    this.initialZoom = 13,
  });
  @override
  State<LocationMap> createState() => _LocationMapState();
}

class _LocationMapState extends State<LocationMap> {
  late MapPoint center;
  int zoom = 13;
  Size size = Size.zero;
  bool tileError = false;
  int tileRevision = 0;
  int gestureZoom = 13;

  @override
  void didUpdateWidget(LocationMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialCenter.latitude != widget.initialCenter.latitude ||
        oldWidget.initialCenter.longitude != widget.initialCenter.longitude) {
      center = widget.initialCenter;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) notifyBounds();
      });
    }
  }

  void reportTileError() {
    if (!tileError) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !tileError) setState(() => tileError = true);
      });
    }
  }

  double get world => 256.0 * math.pow(2, zoom);
  @override
  void initState() {
    super.initState();
    center = widget.initialCenter;
    zoom = widget.initialZoom;
    gestureZoom = widget.initialZoom;
  }

  Offset project(MapPoint p) {
    final latitude =
        p.latitude.clamp(-85.05112878, 85.05112878) * math.pi / 180;
    return Offset(
      (p.longitude + 180) / 360 * world,
      (1 - math.log(math.tan(latitude) + 1 / math.cos(latitude)) / math.pi) /
          2 *
          world,
    );
  }

  MapPoint unproject(Offset p) {
    final y = (math.pi * (1 - 2 * p.dy.clamp(0, world) / world));
    return MapPoint(
      math.atan((math.exp(y) - math.exp(-y)) / 2) * 180 / math.pi,
      (p.dx / world * 360 - 180).clamp(-180, 180).toDouble(),
    );
  }

  void notifyBounds() {
    final c = project(center);
    final nw = unproject(c - Offset(size.width / 2, size.height / 2));
    final se = unproject(c + Offset(size.width / 2, size.height / 2));
    widget.onBoundsChanged?.call(
      '${nw.longitude},${se.latitude},${se.longitude},${nw.latitude}',
    );
  }

  void changeZoom(int delta) {
    setState(() {
      zoom = (zoom + delta).clamp(2, 18);
      tileError = false;
    });
    notifyBounds();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final nextSize = Size(constraints.maxWidth, constraints.maxHeight);
      if (size != nextSize) {
        size = nextSize;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) notifyBounds();
        });
      }
      final origin = project(center) - Offset(size.width / 2, size.height / 2);
      final tiles = <Widget>[];
      final count = math.pow(2, zoom).toInt();
      for (
        var x = (origin.dx / 256).floor();
        x <= ((origin.dx + size.width) / 256).floor();
        x++
      ) {
        for (
          var y = (origin.dy / 256).floor();
          y <= ((origin.dy + size.height) / 256).floor();
          y++
        ) {
          if (x < 0 || y < 0 || x >= count || y >= count) {
            continue;
          }
          tiles.add(
            Positioned(
              key: ValueKey('$zoom/$x/$y/$tileRevision'),
              left: x * 256 - origin.dx,
              top: y * 256 - origin.dy,
              width: 256,
              height: 256,
              child:
                  widget.tileBuilder?.call(
                    'https://tile.openstreetmap.org/$zoom/$x/$y.png',
                  ) ??
                  mapTile(
                    'https://tile.openstreetmap.org/$zoom/$x/$y.png',
                    reportTileError,
                  ),
            ),
          );
        }
      }
      return ClipRect(
        child: Stack(
          children: [
            Positioned.fill(
              child: Listener(
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent) {
                    GestureBinding.instance.pointerSignalResolver.register(
                      event,
                      (event) {
                        final scroll = event as PointerScrollEvent;
                        if (scroll.scrollDelta.dy != 0) {
                          changeZoom(scroll.scrollDelta.dy > 0 ? -1 : 1);
                        }
                      },
                    );
                  }
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onScaleStart: (_) => gestureZoom = zoom,
                  onScaleUpdate: (details) => setState(() {
                    center = unproject(
                      project(center) - details.focalPointDelta,
                    );
                    zoom =
                        (gestureZoom +
                                (math.log(details.scale) / math.ln2).round())
                            .clamp(2, 18);
                  }),
                  onScaleEnd: (_) => notifyBounds(),
                  onTapUp: widget.onSelect == null
                      ? null
                      : (details) => widget.onSelect!(
                          unproject(origin + details.localPosition),
                        ),
                  child: ColoredBox(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    child: Stack(
                      children: [
                        ...tiles,
                        if (widget.districtBoundary != null)
                          CustomPaint(
                            size: size,
                            painter: _DistrictBoundaryPainter(
                              widget.districtBoundary!.outerRings
                                  .map(
                                    (ring) => ring
                                        .map(
                                          (point) =>
                                              project(
                                                MapPoint(
                                                  point.latitude,
                                                  point.longitude,
                                                ),
                                              ) -
                                              origin,
                                        )
                                        .toList(),
                                  )
                                  .toList(),
                              Theme.of(context).colorScheme.primary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            for (final pin in widget.pins)
              Positioned(
                left: project(pin.point).dx - origin.dx - 22,
                top: project(pin.point).dy - origin.dy - 44,
                width: 44,
                height: 44,
                child: Tooltip(
                  message: pin.label,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: pin.onTap,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Icon(
                        Icons.location_on_rounded,
                        size: pin.selected ? 40 : 32,
                        color: pin.color ?? Color(0xFF8394E6),
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              right: 8,
              top: 8,
              child: Column(
                children: [
                  FloatingActionButton.small(
                    heroTag: null,
                    tooltip: 'Томруулах',
                    onPressed: zoom < 18 ? () => changeZoom(1) : null,
                    child: Icon(Icons.add),
                  ),
                  SizedBox(height: 8),
                  FloatingActionButton.small(
                    heroTag: null,
                    tooltip: 'Жижигрүүлэх',
                    onPressed: zoom > 2 ? () => changeZoom(-1) : null,
                    child: Icon(Icons.remove),
                  ),
                ],
              ),
            ),
            if (tileError)
              Positioned(
                left: 8,
                right: 64,
                top: 8,
                child: Material(
                  color: Theme.of(context).colorScheme.surface,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: EdgeInsets.all(8),
                    child: Column(
                      children: [
                        Text(
                          'Газрын зураг ачаалж чадсангүй. Интернэтээ шалгана уу.',
                        ),
                        TextButton(
                          onPressed: () => setState(() {
                            tileError = false;
                            tileRevision++;
                          }),
                          child: Text('Дахин ачаалах'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            Positioned(
              right: 0,
              bottom: 0,
              child: Material(
                color: Theme.of(context).colorScheme.surface,
                child: InkWell(
                  onTap: () => launchUrl(
                    Uri.parse('https://www.openstreetmap.org/copyright'),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(5),
                    child: Text(
                      '© OpenStreetMap contributors',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _DistrictBoundaryPainter extends CustomPainter {
  final List<List<Offset>> rings;
  final Color color;
  const _DistrictBoundaryPainter(this.rings, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()
      ..color = color.withAlpha(32)
      ..style = PaintingStyle.fill;
    final outline = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    for (final ring in rings) {
      if (ring.length < 3) continue;
      final path = Path()..moveTo(ring.first.dx, ring.first.dy);
      for (final point in ring.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      path.close();
      canvas.drawPath(path, fill);
      canvas.drawPath(path, outline);
    }
  }

  @override
  bool shouldRepaint(_DistrictBoundaryPainter oldDelegate) =>
      oldDelegate.rings != rings || oldDelegate.color != color;
}

class LocationPickerPage extends StatefulWidget {
  final MapPoint? initialPoint;
  final String district;
  const LocationPickerPage({
    super.key,
    this.initialPoint,
    required this.district,
  });
  @override
  State<LocationPickerPage> createState() => _LocationPickerPageState();
}

class _LocationPickerPageState extends State<LocationPickerPage> {
  MapPoint? point;
  DistrictBoundary? boundary;
  bool boundaryLoading = true;
  String? boundaryError;

  @override
  void initState() {
    super.initState();
    point = widget.initialPoint;
    loadBoundary();
  }

  Future<void> loadBoundary() async {
    setState(() {
      boundaryLoading = true;
      boundaryError = null;
    });
    try {
      final boundaries = await DistrictBoundary.loadAll();
      final result = boundaries[widget.district];
      if (!mounted) return;
      setState(() {
        boundary = result;
        if (point != null &&
            (result == null ||
                !result.contains(point!.latitude, point!.longitude))) {
          point = null;
        }
      });
    } catch (_) {
      if (mounted) setState(() => boundaryError = 'Дүүргийн хил ачаалсангүй.');
    } finally {
      if (mounted) setState(() => boundaryLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Байршил сонгох • ${widget.district}')),
    body: Column(
      children: [
        Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'Газрын зураг дээр сонгосон дүүргийн хүрээн доторх цэгийг сонгоно уу.',
          ),
        ),
        Expanded(
          child: boundaryLoading
              ? Center(child: CircularProgressIndicator())
              : boundary == null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(boundaryError ?? 'Энэ дүүргийн хил олдсонгүй.'),
                      TextButton(
                        onPressed: loadBoundary,
                        child: Text('Дахин оролдох'),
                      ),
                    ],
                  ),
                )
              : LocationMap(
                  key: ValueKey(widget.district),
                  initialCenter:
                      point ??
                      MapPoint(
                        boundary!.center.latitude,
                        boundary!.center.longitude,
                      ),
                  initialZoom: boundary!.suggestedZoom,
                  districtBoundary: boundary,
                  onSelect: (p) {
                    if (!boundary!.contains(p.latitude, p.longitude)) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            '${widget.district} дүүргийн хил дотор цэг сонгоно уу.',
                          ),
                        ),
                      );
                      return;
                    }
                    setState(() => point = p);
                  },
                  pins: [if (point != null) MapPin(point!, 'Сонгосон цэг')],
                ),
        ),
        Padding(
          padding: EdgeInsets.only(bottom: 4),
          child: Text(
            'Дүүргийн хил: eBarilga Geoportal',
            style: TextStyle(fontSize: 11),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.all(16),
            child: FilledButton(
              onPressed: point == null || boundaryLoading || boundary == null
                  ? null
                  : () => Navigator.pop(context, point),
              child: Text('Энэ байршлыг сонгох'),
            ),
          ),
        ),
      ],
    ),
  );
}
