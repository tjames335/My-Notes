import 'package:flutter/material.dart';

Future<String?> showCapitalizationDialog(BuildContext context, String text) {
  final letters = text.characters.toList();
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) => AlertDialog(
        scrollable: true,
        title: const Text('Correct capitalization'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Tap letters to change case. Corrections help recognize your handwriting on this device.',
            ),
            const SizedBox(height: 12),
            Text(letters.join(), style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 8),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final (i, ch) in letters.indexed)
                  if (RegExp('[A-Za-z]').hasMatch(ch))
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(42, 44),
                        padding: EdgeInsets.zero,
                      ),
                      onPressed: () => refresh(() {
                        letters[i] = ch == ch.toLowerCase()
                            ? ch.toUpperCase()
                            : ch.toLowerCase();
                      }),
                      child: Text(ch),
                    )
                  else
                    Text(ch),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, letters.join()),
            child: const Text('Apply'),
          ),
        ],
      ),
    ),
  );
}
