import 'dart:async';

import 'package:flutter/material.dart';

import 'filter_sheet.dart';

import '../models/property.dart';
import '../models/nearby_place.dart';
import '../services/app_store.dart';
import '../widgets/location_map.dart';
import '../widgets/property_card.dart';

class PropertyMapPage extends StatefulWidget {
  final Map<String, String> query;
  final bool recommendations;
  final Property? initialProperty;
  final List<String> nearbyCategories;
  final int? maxNearbyDistance;
  final Widget Function(String url)? tileBuilder;
  const PropertyMapPage({
    super.key,
    required this.query,
    this.recommendations = false,
    this.initialProperty,
    this.nearbyCategories = const [],
    this.maxNearbyDistance,
    this.tileBuilder,
  });
  @override
  State<PropertyMapPage> createState() => _PropertyMapPageState();
}

class _PropertyMapPageState extends State<PropertyMapPage> {
  String? bounds, error;
  late Map<String, String> query = Map.of(widget.query);
  final searchController = TextEditingController();
  Timer? debounce;
  bool autoSearch = true, showResults = false;
  Property? selected;
  bool showNearby = false, nearbyLoading = false;
  NearbyResult? nearby;
  String? nearbyError;
  int? nearbyFor;

  static const _nearbyColors = {
    'school': Color(0xFF6366F1),
    'kindergarten': Color(0xFFF59E0B),
    'pharmacy': Color(0xFFEF4444),
    'bus_stop': Color(0xFF14B8A6),
    'shop': Color(0xFFA855F7),
  };

  List<NearbyCategory> get visibleNearbyCategories => (nearby?.categories ?? [])
      .where(
        (category) =>
            widget.nearbyCategories.isEmpty ||
            widget.nearbyCategories.contains(category.key),
      )
      .map((category) {
        final places = category.places
            .where(
              (place) =>
                  widget.maxNearbyDistance == null ||
                  place.distance <= widget.maxNearbyDistance!,
            )
            .toList();
        return NearbyCategory(
          key: category.key,
          label: category.label,
          places: places,
        );
      })
      .where((category) => category.places.isNotEmpty)
      .toList();

  Future<void> loadNearby(Property property) async {
    if (property.latitude == null || property.longitude == null) return;
    if (nearbyFor == property.id && nearbyLoading) return;
    final store = AppScope.read(context);
    final cached = store.cachedNearby(property.id);
    if (cached != null) {
      if (mounted) {
        setState(() {
          nearbyFor = property.id;
          nearby = cached;
          nearbyLoading = false;
          nearbyError = null;
        });
      }
      return;
    }
    setState(() {
      nearbyLoading = true;
      nearbyError = null;
      nearby = null;
      nearbyFor = property.id;
    });
    try {
      var retryCount = 0;
      var retryNext = false;
      for (var attempt = 0; attempt < 18; attempt++) {
        final result = await store.api.nearby(
          property.id,
          asynchronous: true,
          retry: retryNext,
        );
        retryNext = false;
        if (result.available || result.reason != 'loading') {
          if (result.reason == 'unavailable' && retryCount < 3) {
            retryCount++;
            retryNext = true;
            await Future<void>.delayed(const Duration(seconds: 1));
            continue;
          }
          store.cacheNearby(property.id, result);
          if (!mounted || nearbyFor != property.id) return;
          setState(() => nearby = result);
          return;
        }
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      if (mounted && nearbyFor == property.id) {
        setState(() => nearbyError = 'Хайлт хугацаа хэтэрлээ.');
      }
    } catch (e) {
      if (mounted && nearbyFor == property.id) {
        setState(() => nearbyError = '$e');
      }
    } finally {
      if (mounted && nearbyFor == property.id) {
        setState(() => nearbyLoading = false);
      }
    }
  }

  void toggleNearby() {
    if (!showNearby && (selected == null || selected!.latitude == null)) {
      showMessage(
        context,
        'Эхлээд газрын зурагт байрны тэмдэглэгээ сонгоорой.',
      );
      return;
    }
    setState(() => showNearby = !showNearby);
    if (showNearby && selected != null) loadNearby(selected!);
  }

  @override
  void initState() {
    super.initState();
    searchController.text = query['search'] ?? '';
    final initial = widget.initialProperty;
    if (initial != null &&
        initial.latitude != null &&
        initial.longitude != null) {
      selected = initial;
      showNearby = true;
      items = [initial];
      count = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) loadNearby(initial);
      });
    }
  }

  @override
  void dispose() {
    debounce?.cancel();
    searchController.dispose();
    super.dispose();
  }

  void boundsChanged(String value) {
    final first = bounds == null;
    if (bounds == value) return;
    bounds = value;
    debounce?.cancel();
    if (first) {
      search();
    } else if (autoSearch) {
      debounce = Timer(Duration(milliseconds: 550), search);
    }
  }

  Future<void> filters() async {
    final result = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) =>
          FilterSheet(query: query, recommendations: widget.recommendations),
    );
    if (result == null || !mounted) return;
    setState(() {
      query = result;
      searchController.text = query['search'] ?? '';
    });
    search();
  }

  List<Property> items = [];
  bool loading = false;
  int count = 0, requestId = 0;
  Future<void> search() async {
    if (bounds == null) return;
    final id = ++requestId;
    final bbox = bounds!;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = await AppScope.read(context).api.properties({
        ...query,
        'located': 'true',
        'bbox': bbox,
        'page_size': '100',
        'page': '1',
      }, recommendations: widget.recommendations);
      if (!mounted || id != requestId) return;
      setState(() {
        items = result.items;
        count = result.count;
      });
    } catch (e) {
      if (mounted && id == requestId) setState(() => error = '$e');
    } finally {
      if (mounted && id == requestId) setState(() => loading = false);
    }
  }

  void select(Property p) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: PropertyCard(property: p),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Газрын зураг дээр хайх')),
    body: Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: searchController,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (value) {
                    query['search'] = value.trim();
                    search();
                  },
                  decoration: InputDecoration(
                    hintText: 'Дүүрэг, хотхон, байршил...',
                    prefixIcon: Icon(Icons.search),
                    suffixIcon: IconButton(
                      tooltip: 'Хайх',
                      onPressed: () {
                        query['search'] = searchController.text.trim();
                        search();
                      },
                      icon: Icon(Icons.arrow_forward),
                    ),
                  ),
                ),
              ),
              SizedBox(width: 10),
              IconButton.filledTonal(
                onPressed: filters,
                tooltip: 'Шүүлтүүр',
                icon: Icon(Icons.tune),
              ),
              SizedBox(width: 10),
              IconButton.filledTonal(
                onPressed: toggleNearby,
                tooltip: 'Ойр байр',
                isSelected: showNearby,
                icon: Icon(
                  showNearby ? Icons.near_me_rounded : Icons.near_me_outlined,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 900;
              final map = Stack(
                children: [
                  Positioned.fill(
                    child: LocationMap(
                      initialCenter: selected == null
                          ? MapPoint(47.9185, 106.9177)
                          : MapPoint(selected!.latitude!, selected!.longitude!),
                      tileBuilder: widget.tileBuilder,
                      onBoundsChanged: boundsChanged,
                      pins: [
                        ...items
                            .where(
                              (p) => p.latitude != null && p.longitude != null,
                            )
                            .map(
                              (p) => MapPin(
                                MapPoint(p.latitude!, p.longitude!),
                                p.priceLabel,
                                selected: selected?.id == p.id,
                                onTap: () {
                                  if (wide) {
                                    setState(() => selected = p);
                                    if (showNearby) loadNearby(p);
                                  } else {
                                    setState(() => selected = p);
                                    if (showNearby) loadNearby(p);
                                    select(p);
                                  }
                                },
                              ),
                            ),
                        if (showNearby && nearby != null)
                          for (final category in visibleNearbyCategories)
                            for (final place in category.places)
                              MapPin(
                                MapPoint(place.latitude, place.longitude),
                                '${place.name} • ${place.distanceLabel}',
                                color:
                                    _nearbyColors[category.key] ??
                                    Color(0xFF8394E6),
                                onTap: () => showMessage(
                                  context,
                                  '${category.label} — ${place.name} (${place.distanceLabel})',
                                ),
                              ),
                      ],
                    ),
                  ),
                  Positioned(
                    top: 12,
                    left: 12,
                    right: 70,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Material(
                        color: Theme.of(context).colorScheme.surface,
                        elevation: 2,
                        borderRadius: BorderRadius.circular(14),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 32,
                                child: Checkbox(
                                  value: autoSearch,
                                  onChanged: (value) {
                                    setState(() => autoSearch = value!);
                                    if (autoSearch) search();
                                  },
                                ),
                              ),
                              Flexible(
                                child: Text(
                                  'Зөөхөд автоматаар хайх',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (showNearby &&
                      selected != null &&
                      (nearbyLoading || nearbyError != null || nearby != null))
                    Positioned(
                      top: 58,
                      left: 12,
                      right: 70,
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: nearbyLoading
                              ? const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                    SizedBox(width: 8),
                                    Text('Ойр газруудыг хайж байна…'),
                                  ],
                                )
                              : nearbyError != null
                              ? Row(
                                  children: [
                                    const Expanded(
                                      child: Text(
                                        'Ойр газрын хайлт амжилтгүй.',
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: () => loadNearby(selected!),
                                      child: const Text('Дахин хайх'),
                                    ),
                                  ],
                                )
                              : visibleNearbyCategories.isEmpty
                              ? const Text(
                                  'Энэ хайлтын нөхцөлд ойр газар олдсонгүй.',
                                )
                              : Wrap(
                                  spacing: 4,
                                  runSpacing: 0,
                                  children: [
                                    for (final category
                                        in visibleNearbyCategories)
                                      for (final place in category.places.take(
                                        1,
                                      ))
                                        Chip(
                                          visualDensity: VisualDensity.compact,
                                          label: Text(
                                            '${category.label}: ${place.name} • ${place.distanceLabel}',
                                          ),
                                        ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  Positioned(
                    bottom: 34,
                    left: 12,
                    right: 12,
                    child: Center(
                      child: FilledButton.icon(
                        onPressed: loading ? null : search,
                        icon: Icon(Icons.search, size: 18),
                        label: Text('Энэ орчимд хайх'),
                      ),
                    ),
                  ),
                  if (loading)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: LinearProgressIndicator(),
                    ),
                ],
              );
              return Row(
                children: [
                  if (wide) SizedBox(width: 360, child: _results()),
                  Expanded(child: !wide && showResults ? _results() : map),
                ],
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (error != null) Text(error!, style: TextStyle()),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        loading
                            ? 'Зар хайж байна…'
                            : count == 0
                            ? 'Энэ хүрээнд тохирох зар алга.'
                            : '$count зар • ${items.length} тэмдэглэгээ',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    if (MediaQuery.sizeOf(context).width < 900)
                      TextButton.icon(
                        onPressed: () =>
                            setState(() => showResults = !showResults),
                        icon: Icon(
                          showResults
                              ? Icons.map_outlined
                              : Icons.view_list_outlined,
                          size: 18,
                        ),
                        label: Text(showResults ? 'Газрын зураг' : 'Зарууд'),
                      ),
                  ],
                ),
                if (count > items.length)
                  Text(
                    'Эхний 100 зар харагдаж байна. Зургийг томруулж хүрээгээ багасгаарай.',
                    style: TextStyle(fontSize: 11),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _results() {
    final ordered = [...items];
    if (selected != null) {
      ordered.sort(
        (a, b) => a.id == selected!.id
            ? -1
            : b.id == selected!.id
            ? 1
            : 0,
      );
    }
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: ListView(
        padding: EdgeInsets.all(16),
        children: [
          Text(
            'Байршлаар нь харьцуулаарай',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          SizedBox(height: 8),
          Text(
            'Газрын зураг дээр үнэ дээр дарж байраа сонгоорой.',
            style: TextStyle(height: 1.5),
          ),
          SizedBox(height: 18),
          if (!loading && items.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Text(
                'Газрын зургийг зөөх эсвэл шүүлтүүрээ өөрчилж хайгаарай.',
              ),
            ),
          for (final p in ordered)
            Padding(
              padding: EdgeInsets.only(bottom: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (selected?.id == p.id)
                    Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: Text(
                        'СОНГОСОН БАЙР',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1,
                        ),
                      ),
                    ),
                  PropertyCard(
                    property: p,
                    nearbyCategories: widget.nearbyCategories,
                    maxNearbyDistance: widget.maxNearbyDistance,
                  ),
                  TextButton.icon(
                    onPressed: () {
                      setState(() {
                        selected = p;
                        showResults = false;
                      });
                      if (showNearby) loadNearby(p);
                    },
                    icon: Icon(Icons.place_outlined, size: 17),
                    label: Text('Газрын зурагт харах'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
