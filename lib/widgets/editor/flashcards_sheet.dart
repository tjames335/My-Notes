import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../models/study_models.dart';

class FlashcardsSheet extends StatefulWidget {
  const FlashcardsSheet({
    super.key,
    required this.flashcards,
    required this.currentPageIndex,
    required this.onSaveFlashcards,
    required this.onJumpToPage,
  });

  final List<Flashcard> flashcards;
  final int currentPageIndex;
  final void Function(List<Flashcard> updated) onSaveFlashcards;
  final void Function(int pageIndex) onJumpToPage;

  @override
  State<FlashcardsSheet> createState() => _FlashcardsSheetState();
}

class _FlashcardsSheetState extends State<FlashcardsSheet> {
  static const _uuid = Uuid();

  late List<Flashcard> _cards;
  bool _studyMode = false;
  int _studyIndex = 0;
  bool _flipped = false;

  @override
  void initState() {
    super.initState();
    _cards = List<Flashcard>.from(widget.flashcards);
  }

  void _updateCards(List<Flashcard> next) {
    if (!mounted) return;
    setState(() {
      _cards = next;
      if (_studyIndex >= next.length) {
        _studyIndex = 0;
        _flipped = false;
      }
    });
    widget.onSaveFlashcards(next);
  }

  Future<void> _showCardDialog({Flashcard? existing}) async {
    final frontCtrl = TextEditingController(text: existing?.front ?? '');
    final backCtrl = TextEditingController(text: existing?.back ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'New Flashcard' : 'Edit Flashcard'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: frontCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Front (Question / Prompt)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: backCtrl,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Back (Answer / Explanation)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (mounted &&
        saved == true &&
        frontCtrl.text.trim().isNotEmpty &&
        backCtrl.text.trim().isNotEmpty) {
      if (existing == null) {
        _updateCards([
          ..._cards,
          Flashcard(
            id: _uuid.v4(),
            front: frontCtrl.text.trim(),
            back: backCtrl.text.trim(),
            pageIndex: widget.currentPageIndex,
          ),
        ]);
      } else {
        _updateCards(
          _cards
              .map(
                (c) => c.id == existing.id
                    ? c.copyWith(
                        front: frontCtrl.text.trim(),
                        back: backCtrl.text.trim(),
                      )
                    : c,
              )
              .toList(),
        );
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      frontCtrl.dispose();
      backCtrl.dispose();
    });
  }

  void _gradeCurrent(bool gotIt) {
    if (_cards.isEmpty) return;
    final card = _cards[_studyIndex];
    final nextEase = gotIt ? (card.easeLevel + 1).clamp(0, 5) : 0;
    final days = gotIt ? (1 << nextEase) : 0;
    final nextReview = DateTime.now()
        .add(Duration(days: days))
        .millisecondsSinceEpoch;

    final updated = _cards
        .map(
          (c) => c.id == card.id
              ? c.copyWith(
                  easeLevel: nextEase,
                  correctCount: gotIt ? c.correctCount + 1 : c.correctCount,
                  nextReviewAtMs: nextReview,
                )
              : c,
        )
        .toList();
    _updateCards(updated);
    setState(() {
      _flipped = false;
      _studyIndex = (_studyIndex + 1) % _cards.length;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: 640,
        height: 540,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 8, 8),
              child: Row(
                children: [
                  const Icon(Icons.style_rounded),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Study Flashcards (${_cards.length})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (_cards.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('Deck')),
                        ButtonSegment(value: true, label: Text('Review')),
                      ],
                      selected: {_studyMode},
                      onSelectionChanged: (v) {
                        setState(() {
                          _studyMode = v.first;
                          _studyIndex = 0;
                          _flipped = false;
                        });
                      },
                    ),
                  ],
                  const SizedBox(width: 6),
                  FilledButton.icon(
                    onPressed: () => _showCardDialog(),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add Card'),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _cards.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.style_outlined,
                            size: 56,
                            color: theme.colorScheme.outline,
                          ),
                          const SizedBox(height: 12),
                          const Text('No flashcards in this notebook yet.'),
                          const SizedBox(height: 8),
                          FilledButton.tonalIcon(
                            onPressed: () => _showCardDialog(),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Create First Flashcard'),
                          ),
                        ],
                      ),
                    )
                  : _studyMode
                  ? _buildReviewMode(theme)
                  : _buildDeckList(theme),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReviewMode(ThemeData theme) {
    final card = _cards[_studyIndex.clamp(0, _cards.length - 1)];
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          LinearProgressIndicator(
            value: (_studyIndex + 1) / _cards.length,
            borderRadius: BorderRadius.circular(8),
          ),
          const SizedBox(height: 8),
          Text(
            'Card ${_studyIndex + 1} of ${_cards.length} • Page ${card.pageIndex + 1}',
            style: theme.textTheme.labelMedium,
          ),
          const SizedBox(height: 16),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => setState(() => _flipped = !_flipped),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: double.infinity,
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: _flipped
                      ? theme.colorScheme.secondaryContainer
                      : theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      _flipped ? 'ANSWER' : 'QUESTION',
                      style: theme.textTheme.labelLarge?.copyWith(
                        letterSpacing: 1.4,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Expanded(
                      child: Center(
                        child: SingleChildScrollView(
                          child: Text(
                            _flipped ? card.back : card.front,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              height: 1.35,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Text(
                      _flipped ? 'Tap to show question' : 'Tap card to flip',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: () => _gradeCurrent(false),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Practice Again'),
              ),
              const SizedBox(width: 16),
              FilledButton.icon(
                onPressed: () => _gradeCurrent(true),
                icon: const Icon(Icons.check_rounded),
                label: const Text('Got It!'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDeckList(ThemeData theme) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _cards.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, idx) {
        final c = _cards[idx];
        return Card(
          elevation: 0,
          color: theme.colorScheme.surfaceContainerLow,
          child: ListTile(
            title: Text(
              c.front,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(c.back, maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  label: Text('P.${c.pageIndex + 1}'),
                  onPressed: () {
                    Navigator.pop(context);
                    widget.onJumpToPage(c.pageIndex);
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  onPressed: () => _showCardDialog(existing: c),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, size: 20),
                  onPressed: () {
                    _updateCards(_cards.where((e) => e.id != c.id).toList());
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
