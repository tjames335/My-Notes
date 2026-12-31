import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_notes/models/note_page.dart';
import 'package:my_notes/widgets/editor/page_manager_sheet.dart';

void main() {
  testWidgets('cancel, literal title and empty bookmark are distinct', (
    tester,
  ) async {
    final changes = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageManagerSheet(
            pages: [NotePage(id: 'page', bookmarkTitle: 'Original')],
            currentPageIndex: 0,
            onSelectPage: (_) {},
            onAddPage: (_) {},
            onDuplicatePage: (_) {},
            onDeletePage: (_) {},
            onMovePage: (_, _) {},
            onUpdatePageStyle: (_, _, _) {},
            onUpdateBookmark: (_, title) => changes.add(title),
          ),
        ),
      ),
    );
    Future<void> edit(String action, String title) async {
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set / Clear Bookmark'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), title);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    await edit('Cancel', 'ignored');
    expect(changes, isEmpty);
    await edit('Save', '__CANCEL__');
    await edit('Save', ' ');
    expect(changes, ['__CANCEL__', null]);
  });
}
