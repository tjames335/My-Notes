import 'dart:io';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:uuid/uuid.dart';

import '../models/enums.dart';
import '../models/note_page.dart';
import '../models/study_models.dart';
import '../utils/page_export_renderer.dart';
import 'storage_service.dart';

class PdfService {
  PdfService(this._storage);

  final StorageService _storage;
  static const _uuid = Uuid();

  Future<Notebook> importPdfAsNotebook({
    required File pdfFile,
    required String title,
    String? folderId,
    void Function(int pageNum)? onPageRendered,
  }) async {
    final notebookId = _uuid.v4();
    final now = DateTime.now().millisecondsSinceEpoch;
    final pages = <NotePage>[];
    final sourceName = pdfFile.uri.pathSegments.isNotEmpty
        ? pdfFile.uri.pathSegments.last
        : 'Document.pdf';

    try {
      void addPage(String name, num width, num height) {
        if (width <= 0 || height <= 0 || !width.isFinite || !height.isFinite) {
          throw const FormatException('Invalid PDF page dimensions');
        }
        const logicalWidth = 794.0;
        pages.add(
          NotePage(
            id: _uuid.v4(),
            width: logicalWidth,
            height: (logicalWidth * height / width).clamp(320.0, 2200.0),
            template: PaperTemplate.blank,
            paperColor: PaperColorPreset.white,
            pdfBackgroundFile: name,
          ),
        );
        onPageRendered?.call(pages.length);
      }

      if (Platform.isAndroid) {
        final name = 'source-${_uuid.v4()}.pdf';
        final source = await _storage.getAssetFile(notebookId, name);
        await pdfFile.copy(source.path);
        final sizes = await StorageService.pdfChannel
            .invokeListMethod<List<dynamic>>('sizes', {'path': source.path});
        for (final (i, size) in (sizes ?? <List<dynamic>>[]).indexed) {
          addPage('$name.$i.png', size[0] as num, size[1] as num);
        }
      } else {
        await for (final raster in Printing.raster(
          await pdfFile.readAsBytes(),
          dpi: 150,
        )) {
          final name = 'pdf_page_${pages.length + 1}_${_uuid.v4()}.png';
          await (await _storage.getAssetFile(
            notebookId,
            name,
          )).writeAsBytes(await raster.toPng(), flush: true);
          addPage(name, raster.width, raster.height);
        }
      }
      if (pages.isEmpty) throw const FormatException('No readable PDF pages');

      final nb = Notebook(
        id: notebookId,
        title: title.trim().isEmpty
            ? sourceName.replaceFirst(
                RegExp(r'\.pdf$', caseSensitive: false),
                '',
              )
            : title.trim(),
        folderId: folderId,
        tags: const ['pdf'],
        isPdfNotebook: true,
        sourcePdfName: sourceName,
        cover: const NotebookCover(
          style: CoverStyle.solid,
          colorValue: 0xFFDC2626,
          accentColorValue: 0xFF991B1B,
          iconName: 'pdf',
        ),
        defaultTemplate: PaperTemplate.blank,
        defaultPaperColor: PaperColorPreset.white,
        pageWidth: pages.first.width,
        pageHeight: pages.first.height,
        pages: pages,
        createdAtMs: now,
        updatedAtMs: now,
      );
      return await _storage.saveWithAvailableTitle(nb);
    } catch (_) {
      // Only this import owns this freshly generated notebook ID.
      try {
        await _storage.permanentlyDeleteNotebook(notebookId);
      } catch (_) {}
      rethrow;
    }
  }

  Future<Uint8List> exportNotebookToPdfBytes(
    Notebook notebook, {
    bool hideRecallTapes = false,
    void Function(int current, int total)? onProgress,
  }) async {
    final doc = pw.Document(title: notebook.title);
    final total = notebook.pages.length;

    for (int i = 0; i < total; i++) {
      final entry = notebook.pages[i];
      final page = entry.deferred
          ? (await _storage.loadPages(notebook.id, [entry.id])).single
          : entry;
      onProgress?.call(i + 1, total);

      final pngBytes = await PageExportRenderer.renderPageToPngBytes(
        page,
        resolveAssetFile: (name) => _storage.getAssetFile(notebook.id, name),
        includeUnrevealedTapes: !hideRecallTapes,
        pixelRatio: 1.8,
      );

      final memImg = pw.MemoryImage(pngBytes);
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(page.width, page.height, marginAll: 0),
          build: (_) =>
              pw.SizedBox.expand(child: pw.Image(memImg, fit: pw.BoxFit.fill)),
        ),
      );
    }

    return doc.save();
  }
}
