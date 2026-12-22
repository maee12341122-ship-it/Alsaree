
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

class ReportExportService {
  static Future<void> export({
    required String title,
    required List<String> columns,
    required List<List<Object?>> rows,
    required String format,
  }) async {
    final allRows = <List<Object?>>[columns, ...rows];
    final safeName = title.replaceAll(RegExp(r'[/\\:*?"<>|]+'), '_');

    if (format == 'xlsx') {
      await Share.shareXFiles([
        XFile.fromData(
          Uint8List.fromList(_xlsx(allRows)),
          name: '$safeName.xlsx',
          mimeType:
              'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        ),
      ]);
    } else if (format == 'docx') {
      await Share.shareXFiles([
        XFile.fromData(
          Uint8List.fromList(_docx(title, allRows)),
          name: '$safeName.docx',
          mimeType:
              'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        ),
      ]);
    } else {
      final pdf = await _pdf(title, allRows);
      await Printing.layoutPdf(
        name: '$safeName.pdf',
        onLayout: (_) async => pdf,
      );
    }
  }

  static Future<Uint8List> _pdf(
    String title,
    List<List<Object?>> rows,
  ) async {
    final regular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'),
    );

    final doc = pw.Document(
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
    );

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => [
          pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Text(
                  title,
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(font: bold, fontSize: 20),
                ),
                pw.SizedBox(height: 12),
                pw.Table(
                  border: pw.TableBorder.all(
                    color: PdfColors.grey500,
                    width: .5,
                  ),
                  children: rows.asMap().entries.map((entry) {
                    return pw.TableRow(
                      decoration: entry.key == 0
                          ? const pw.BoxDecoration(
                              color: PdfColors.grey300,
                            )
                          : null,
                      children: entry.value.map((cell) {
                        return pw.Padding(
                          padding: const pw.EdgeInsets.all(5),
                          child: pw.Text(
                            '$cell',
                            textDirection: pw.TextDirection.rtl,
                            textAlign: pw.TextAlign.center,
                            style: pw.TextStyle(
                              font: entry.key == 0 ? bold : regular,
                              fontSize: 9,
                            ),
                          ),
                        );
                      }).toList(),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return Uint8List.fromList(await doc.save());
  }

  static List<int> _xlsx(List<List<Object?>> rows) {
    String columnName(int index) {
      var value = index + 1;
      var name = '';

      while (value > 0) {
        final remainder = (value - 1) % 26;
        name = String.fromCharCode(65 + remainder) + name;
        value = (value - 1) ~/ 26;
      }

      return name;
    }

    final sheetRows = <String>[];

    for (var r = 0; r < rows.length; r++) {
      final cells = <String>[];

      for (var c = 0; c < rows[r].length; c++) {
        final cell = rows[r][c] ?? '';
        final address = '${columnName(c)}${r + 1}';

        if (cell is num) {
          cells.add('<c r="$address"><v>$cell</v></c>');
        } else {
          cells.add(
            '<c r="$address" t="inlineStr"><is><t xml:space="preserve">${_xml('$cell')}</t></is></c>',
          );
        }
      }

      sheetRows.add('<row r="${r + 1}">${cells.join()}</row>');
    }

    return _zip({
      '[Content_Types].xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>',
      '_rels/.rels':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>',
      'xl/workbook.xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><bookViews><workbookView/></bookViews><sheets><sheet name="التقرير" sheetId="1" r:id="rId1"/></sheets></workbook>',
      'xl/_rels/workbook.xml.rels':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>',
      'xl/worksheets/sheet1.xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView rightToLeft="1" workbookViewId="0"/></sheetViews><sheetData>${sheetRows.join()}</sheetData></worksheet>',
    });
  }

  static List<int> _docx(
    String title,
    List<List<Object?>> rows,
  ) {
    final bodyRows = rows.map((row) {
      return '<w:tr>${row.map((cell) {
        return '<w:tc><w:p><w:pPr><w:bidi/><w:jc w:val="right"/></w:pPr><w:r><w:rPr><w:rFonts w:ascii="Noto Naskh Arabic" w:hAnsi="Noto Naskh Arabic" w:cs="Noto Naskh Arabic"/><w:rtl/></w:rPr><w:t xml:space="preserve">${_xml('$cell')}</w:t></w:r></w:p></w:tc>';
      }).join()}</w:tr>';
    }).join();

    final document =
        '<w:p><w:pPr><w:bidi/><w:jc w:val="center"/></w:pPr><w:r><w:rPr><w:b/><w:rtl/></w:rPr><w:t>${_xml(title)}</w:t></w:r></w:p><w:tbl><w:tblPr><w:bidiVisual/></w:tblPr>$bodyRows</w:tbl>';

    return _zip({
      '[Content_Types].xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>',
      '_rels/.rels':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>',
      'word/document.xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>$document<w:sectPr/></w:body></w:document>',
    });
  }

  static List<int> _zip(Map<String, String> files) {
    final archive = Archive();

    for (final entry in files.entries) {
      final bytes = utf8.encode(entry.value);
      archive.addFile(
        ArchiveFile(entry.key, bytes.length, bytes),
      );
    }

    return ZipEncoder().encode(archive, level: 6);
  }

  static String _xml(String value) {
    return value
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }
}
