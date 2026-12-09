import 'package:flutter/material.dart';

import '../models/property.dart';
import '../services/app_store.dart';
import '../widgets/property_card.dart';

class _AdvisorReply {
  final String question;
  final String text;
  final List<Property> properties;
  const _AdvisorReply(this.text, [this.properties = const [], this.question = '']);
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
  bool loading = false;

  Future<void> ask([String? suggestion]) async {
    final question = (suggestion ?? input.text).trim();
    if (question.isEmpty || loading) return;
    setState(() {
      input.clear();
      loading = true;
    });
    try {
      final data = await AppScope.read(context).api.askPropertyAdvisor(question);
      final properties = (data['results'] as List? ?? [])
          .map((item) => Property.fromJson(item as Map<String, dynamic>))
          .toList();
      if (!mounted) return;
      setState(() => replies.add(_AdvisorReply('${data['answer']}', properties, question)));
    } catch (error) {
      if (mounted) setState(() => replies.add(_AdvisorReply('$error', const [], question)));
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
                                    color: Theme.of(context).colorScheme.onPrimary,
                                  ),
                                ),
                              ),
                            ),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(reply.text),
                            ),
                          ),
                          if (reply.properties.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            ...reply.properties.map(
                              (property) => Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: PropertyCard(property: property, compact: true),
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
                            : () => ask('Хан-Уулд 2 өрөө, 200 сая хүртэл байр авна'),
                      ),
                      ActionChip(
                        label: const Text('3 өрөө байр түрээслүүлнэ'),
                        onPressed: loading
                            ? null
                            : () => ask('3 өрөө байр түрээслүүлнэ'),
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
