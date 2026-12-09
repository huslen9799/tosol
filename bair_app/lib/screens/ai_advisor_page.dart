import 'dart:async';

import 'package:flutter/material.dart';

import '../models/property.dart';
import '../models/nearby_place.dart';
import '../services/app_store.dart';
import '../widgets/property_card.dart';

class _AdvisorReply {
  final String question;
  final String text;
  final List<Property> properties;
  final bool showNearby;
  final List<String> nearbyCategories;
  final int? maxNearbyDistance;
  const _AdvisorReply(
    this.text, {
    this.properties = const [],
    this.question = '',
    this.showNearby = false,
    this.nearbyCategories = const [],
    this.maxNearbyDistance,
  });
}

class AiAdvisorPage extends StatefulWidget {
  const AiAdvisorPage({super.key});

  @override
  State<AiAdvisorPage> createState() => _AiAdvisorPageState();
}

class _AiAdvisorPageState extends State<AiAdvisorPage> {
  final input = TextEditingController();
  final scroll = ScrollController();
  final replies = <_AdvisorReply>[
    const _AdvisorReply(
      'Сайн байна уу! Төсөв, дүүрэг, өрөөний тоо эсвэл хүсэж буй байрны төрлөө бичээрэй. Тохирох заруудыг хайж өгье.',
    ),
  ];
  final Map<int, NearbyResult> nearbyResults = {};
  final Set<int> nearbyLoading = {};
  final Set<int> nearbyFailed = {};
  bool loading = false;

  Future<void> ask([String? suggestion]) async {
    final question = (suggestion ?? input.text).trim();
    if (question.isEmpty || loading) return;
    setState(() {
      input.clear();
      loading = true;
    });
    try {
      final data = await AppScope.read(context).api
          .askPropertyAdvisor(question);
      final properties = (data['results'] as List? ?? [])
          .map((item) => Property.fromJson(item as Map<String, dynamic>))
          .toList();
      final nearbyRequest = data['nearby_request'] as Map<String, dynamic>?;
      final nearbyCategories = (nearbyRequest?['categories'] as List? ?? [])
          .cast<String>();
      final maxNearbyDistance = (nearbyRequest?['max_distance'] as num?)
          ?.toInt();
      if (!mounted) return;
      setState(() {
        replies.add(
          _AdvisorReply(
            '${data['answer']}',
            properties: properties,
            question: question,
            showNearby: nearbyRequest != null,
            nearbyCategories: nearbyCategories,
            maxNearbyDistance: maxNearbyDistance,
          ),
        );
      });
      if (nearbyRequest != null) {
        for (final property in properties) {
          unawaited(loadNearby(property));
        }
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => replies.add(_AdvisorReply('$error', question: question)),
        );
      }
    } finally {
      if (mounted) {
        setState(() => loading = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (scroll.hasClients) {
            scroll.animateTo(
              scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
            );
          }
        });
      }
    }
  }

  Future<void> loadNearby(Property property) async {
    final store = AppScope.read(context);
    final cached = store.cachedNearby(property.id);
    if (cached != null && cached.available) {
      if (mounted) setState(() => nearbyResults[property.id] = cached);
      return;
    }
    if (!nearbyLoading.add(property.id)) return;
    setState(() => nearbyFailed.remove(property.id));
    try {
      var retryCount = 0;
      var retryNext = false;
      for (var attempt = 0; attempt < 18; attempt++) {
        NearbyResult result;
        try {
          result = await store.api.nearby(
            property.id,
            asynchronous: true,
            retry: retryNext,
          );
          retryNext = false;
        } catch (_) {
          if (retryCount >= 3) rethrow;
          retryCount++;
          retryNext = true;
          await Future<void>.delayed(const Duration(seconds: 1));
          continue;
        }
        if (result.available) {
          store.cacheNearby(property.id, result);
          if (mounted) setState(() => nearbyResults[property.id] = result);
          return;
        }
        if (result.reason != 'loading') {
          if (result.reason == 'unavailable' && retryCount < 3) {
            retryCount++;
            retryNext = true;
            await Future<void>.delayed(const Duration(seconds: 1));
            continue;
          }
          store.cacheNearby(property.id, result);
          if (mounted) setState(() => nearbyResults[property.id] = result);
          break;
        }
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      if (mounted) setState(() => nearbyFailed.add(property.id));
    } catch (_) {
      if (mounted) setState(() => nearbyFailed.add(property.id));
    } finally {
      nearbyLoading.remove(property.id);
      if (mounted) setState(() {});
    }
  }

  NearbyResult? nearbyFor(Property property) =>
      nearbyResults[property.id] ??
      AppScope.read(context).cachedNearby(property.id);

  bool matchesNearbyDistance(Property property, _AdvisorReply reply) {
    final radius = reply.maxNearbyDistance;
    if (radius == null) return true;
    final result = nearbyFor(property);
    if (result == null ||
        nearbyLoading.contains(property.id) ||
        !result.available) {
      return true;
    }
    final categories = result.categories.where(
      (category) =>
          reply.nearbyCategories.isEmpty ||
          reply.nearbyCategories.contains(category.key),
    );
    return categories.any(
      (category) =>
          category.nearest != null && category.nearest!.distance <= radius,
    );
  }

  Widget nearbyInfo(Property property, _AdvisorReply reply) {
    if (nearbyLoading.contains(property.id)) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(14, 0, 14, 10),
        child: Row(
          children: [
            SizedBox(
              width: 15,
              height: 15,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 8),
            Text('Хамгийн ойр үйлчилгээг хайж байна…'),
          ],
        ),
      );
    }
    final result = nearbyFor(property);
    if (nearbyFailed.contains(property.id) ||
        result == null ||
        !result.available) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
        child: TextButton.icon(
          onPressed: () => unawaited(loadNearby(property)),
          icon: const Icon(Icons.refresh, size: 17),
          label: Text(
            result?.reason == 'no_coordinates'
                ? 'Байршлын координатгүй тул ойр газрыг тогтоож чадсангүй.'
                : 'Ойр үйлчилгээ түр олдсонгүй. Дахин хайх',
          ),
        ),
      );
    }
    final categories = result.categories.where((category) {
      final requested =
          reply.nearbyCategories.isEmpty ||
          reply.nearbyCategories.contains(category.key);
      final inRange =
          reply.maxNearbyDistance == null ||
          (category.nearest != null &&
              category.nearest!.distance <= reply.maxNearbyDistance!);
      return requested && inRange && category.nearest != null;
    });
    final lines = categories.map((category) {
      final place = category.nearest!;
      return '${category.label}: ${place.name} • ${place.distanceLabel}';
    }).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: Text(
        lines.isEmpty
            ? 'Ойр үйлчилгээ энэ радиуст олдсонгүй.'
            : lines.join('\n'),
        style: TextStyle(
          fontSize: 12,
          height: 1.4,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  @override
  void dispose() {
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    return Scaffold(
      appBar: AppBar(title: const Text('AI байрны зөвлөх')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: Column(
            children: [
              Expanded(
                child: ListView.builder(
                  controller: scroll,
                  padding: EdgeInsets.all(wide ? 24 : 16),
                  itemCount: replies.length + (loading ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index == replies.length) {
                      return const Padding(
                        padding: EdgeInsets.all(16),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: CircularProgressIndicator(),
                        ),
                      );
                    }
                    final reply = replies[index];
                    final visibleProperties = reply.properties
                        .where(
                          (property) => matchesNearbyDistance(property, reply),
                        )
                        .toList();
                    final pendingNearby = reply.properties.any(
                      (property) => nearbyLoading.contains(property.id),
                    );
                    final confirmedNearby = reply.maxNearbyDistance == null
                        ? visibleProperties.length
                        : visibleProperties.where((property) {
                            final result = nearbyFor(property);
                            if (result == null || !result.available) {
                              return false;
                            }
                            return result.categories.any(
                              (category) =>
                                  (reply.nearbyCategories.isEmpty ||
                                      reply.nearbyCategories.contains(
                                        category.key,
                                      )) &&
                                  category.nearest != null &&
                                  category.nearest!.distance <=
                                      reply.maxNearbyDistance!,
                            );
                          }).length;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (reply.question.isNotEmpty)
                            Align(
                              alignment: Alignment.centerRight,
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: Theme.of(context).colorScheme.primary,
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Text(
                                  reply.question,
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onPrimary,
                                  ),
                                ),
                              ),
                            ),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .secondaryContainer,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(reply.text),
                            ),
                          ),
                          if (reply.showNearby &&
                              reply.maxNearbyDistance != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                pendingNearby
                                    ? '${reply.maxNearbyDistance} м доторх үйлчилгээг шалгаж байна…'
                                    : '${reply.maxNearbyDistance} м дотор баталгаажсан $confirmedNearby байр',
                              ),
                            ),
                          if (reply.showNearby &&
                              reply.properties.isNotEmpty &&
                              pendingNearby)
                            const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: LinearProgressIndicator(),
                            ),
                          if (reply.properties.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            if (visibleProperties.isEmpty && !pendingNearby)
                              const Padding(
                                padding: EdgeInsets.all(12),
                                child: Text('Энэ зайд тохирох байр олдсонгүй.'),
                              )
                            else
                              ...visibleProperties.map(
                                (property) => Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: Column(
                                    children: [
                                      PropertyCard(
                                        property: property,
                                        compact: true,
                                        nearbyCategories:
                                            reply.nearbyCategories,
                                        maxNearbyDistance:
                                            reply.maxNearbyDistance,
                                      ),
                                      if (reply.showNearby)
                                        nearbyInfo(property, reply),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
              if (replies.length == 1)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      ActionChip(
                        label: const Text('Хан-Уулд 2 өрөө, 200 сая хүртэл'),
                        onPressed: loading
                            ? null
                            : () => ask(
                                'Хан-Уулд 2 өрөө, 200 сая хүртэл байр авна',
                              ),
                      ),
                      ActionChip(
                        label: const Text('3 өрөө байр түрээслүүлнэ'),
                        onPressed: loading
                            ? null
                            : () => ask('3 өрөө байр түрээслүүлнэ'),
                      ),
                      ActionChip(
                        label: const Text('SHD 2 өрөө • эмийн сан 100м'),
                        onPressed: loading
                            ? null
                            : () => ask('SHD 2 өрөө, ойрхон эмийн сан 100м'),
                      ),
                    ],
                  ),
                ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: input,
                          minLines: 1,
                          maxLines: 4,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => ask(),
                          decoration: const InputDecoration(
                            hintText: 'Ямар байр хайж байгаагаа бичээрэй',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        onPressed: loading ? null : ask,
                        icon: const Icon(Icons.send_rounded),
                        tooltip: 'Хайх',
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
