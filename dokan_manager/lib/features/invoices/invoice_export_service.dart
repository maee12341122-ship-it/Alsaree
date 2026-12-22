
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

class InvoiceLine {
  const InvoiceLine({
    required this.name,
    required this.quantity,
    required this.unitPrice,
    required this.total,
  });

  final String name;
  final num quantity;
  final num unitPrice;
  final num total;
}

class InvoiceDocument {
  const InvoiceDocument({
    required this.shopName,
    required this.invoiceNumber,
    required this.date,
    required this.currency,
    required this.subtotal,
    required this.discount,
    required this.total,
    required this.paid,
    required this.balance,
    required this.customerName,
    required this.lines,
  });

  final String shopName;
  final String invoiceNumber;
  final DateTime date;
  final String currency;
  final num subtotal;
  final num discount;
  final num total;
  final num paid;
  final num balance;
  final String customerName;
  final List<InvoiceLine> lines;

  String amount(num value) => '${value.toStringAsFixed(2)} $currency';

  String get dateText =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}

class InvoiceExportService {
  static Future<Uint8List> buildPdf(
    InvoiceDocument invoice, {
    double? thermalWidthMm,
  }) async {
    final thermal = thermalWidthMm != null;

    final regular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'),
    );

    final document = pw.Document(
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
    );

    final format = thermal
        ? PdfPageFormat(
            thermalWidthMm * PdfPageFormat.mm,
            300 * PdfPageFormat.mm,
            marginAll: 4 * PdfPageFormat.mm,
          )
        : PdfPageFormat.a4;

    document.addPage(
      pw.MultiPage(
        pageFormat: format,
        margin: thermal
            ? const pw.EdgeInsets.all(8)
            : const pw.EdgeInsets.all(28),
        build: (_) => [
          pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Text(
                  invoice.shopName,
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(
                    font: bold,
                    fontSize: thermal ? 17 : 23,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  'فاتورة بيع',
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(
                    font: bold,
                    fontSize: thermal ? 14 : 18,
                  ),
                ),
                pw.Divider(),
                _pdfPair('رقم الفاتورة', invoice.invoiceNumber, thermal),
                _pdfPair('التاريخ', invoice.dateText, thermal),
                _pdfPair('العميل', invoice.customerName, thermal),
                pw.SizedBox(height: 8),
                pw.Table(
                  border: pw.TableBorder.all(
                    color: PdfColors.grey400,
                    width: .5,
                  ),
                  columnWidths: thermal
                      ? {
                          0: const pw.FlexColumnWidth(4),
                          1: const pw.FlexColumnWidth(1),
                          2: const pw.FlexColumnWidth(2),
                        }
                      : null,
                  children: [
                    _pdfRow(
                      ['الصنف', 'الكمية', 'الإجمالي'],
                      header: true,
                      font: bold,
                    ),
                    ...invoice.lines.map(
                      (line) => _pdfRow(
                        [
                          line.name,
                          '${line.quantity}',
                          invoice.amount(line.total),
                        ],
                        font: regular,
                      ),
                    ),
                  ],
                ),
                pw.SizedBox(height: 10),
                _pdfPair(
                  'الإجمالي قبل الخصم',
                  invoice.amount(invoice.subtotal),
                  thermal,
                ),
                _pdfPair(
                  'الخصم',
                  invoice.amount(invoice.discount),
                  thermal,
                ),
                _pdfPair(
                  'الإجمالي',
                  invoice.amount(invoice.total),
                  thermal,
                  bold: bold,
                ),
                _pdfPair(
                  'المدفوع',
                  invoice.amount(invoice.paid),
                  thermal,
                ),
                _pdfPair(
                  'المتبقي',
                  invoice.amount(invoice.balance),
                  thermal,
                  bold: bold,
                ),
                pw.SizedBox(height: 18),
                pw.Text(
                  'شكراً لتعاملكم معنا',
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(
                    font: regular,
                    fontSize: thermal ? 10 : 13,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return Uint8List.fromList(await document.save());
  }

  static pw.TableRow _pdfRow(
    List<String> values, {
    bool header = false,
    required pw.Font font,
  }) {
    return pw.TableRow(
      children: values.map((value) {
        return pw.Padding(
          padding: const pw.EdgeInsets.all(4),
          child: pw.Text(
            value,
            textDirection: pw.TextDirection.rtl,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              font: font,
              fontSize: 9,
              fontWeight:
                  header ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
        );
      }).toList(),
    );
  }

  static pw.Widget _pdfPair(
    String label,
    String value,
    bool compact, {
    pw.Font? bold,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Expanded(
            child: pw.Text(
              label,
              textDirection: pw.TextDirection.rtl,
              style: pw.TextStyle(
                fontSize: compact ? 9 : 11,
                font: bold,
              ),
            ),
          ),
          pw.SizedBox(width: 8),
          pw.Text(
            value,
            textDirection: pw.TextDirection.ltr,
            style: pw.TextStyle(
              fontSize: compact ? 9 : 11,
              font: bold,
            ),
          ),
        ],
      ),
    );
  }

  static Future<void> printInvoice(
    InvoiceDocument invoice, {
    double? thermalWidthMm,
  }) async {
    final bytes = await buildPdf(
      invoice,
      thermalWidthMm: thermalWidthMm,
    );

    await Printing.layoutPdf(
      name: '${invoice.invoiceNumber}.pdf',
      format: thermalWidthMm == null
          ? PdfPageFormat.a4
          : PdfPageFormat(
              thermalWidthMm * PdfPageFormat.mm,
              300 * PdfPageFormat.mm,
              marginAll: 4 * PdfPageFormat.mm,
            ),
      onLayout: (_) async => bytes,
    );
  }

  static Future<void> sharePdf(
    InvoiceDocument invoice, {
    double? thermalWidthMm,
  }) async {
    final bytes = await buildPdf(
      invoice,
      thermalWidthMm: thermalWidthMm,
    );

    await Printing.sharePdf(
      bytes: bytes,
      filename: '${invoice.invoiceNumber}.pdf',
    );
  }

  static Future<void> shareExcel(InvoiceDocument invoice) async {
    final rows = <List<Object?>>[
      ['المحل', invoice.shopName],
      ['رقم الفاتورة', invoice.invoiceNumber],
      ['التاريخ', invoice.dateText],
      ['العميل', invoice.customerName],
      [],
      ['الصنف', 'الكمية', 'سعر الوحدة', 'الإجمالي'],
      ...invoice.lines.map(
        (line) => [
          line.name,
          line.quantity,
          line.unitPrice,
          line.total,
        ],
      ),
      [],
      ['الإجمالي قبل الخصم', invoice.subtotal, invoice.currency],
      ['الخصم', invoice.discount, invoice.currency],
      ['الإجمالي', invoice.total, invoice.currency],
      ['المدفوع', invoice.paid, invoice.currency],
      ['المتبقي', invoice.balance, invoice.currency],
    ];

    final bytes = _buildXlsx(rows);

    await _shareFile(
      bytes,
      '${invoice.invoiceNumber}.xlsx',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
  }

  static Future<void> shareWord(InvoiceDocument invoice) async {
    final rows = <List<String>>[
      ['الصنف', 'الكمية', 'سعر الوحدة', 'الإجمالي'],
      ...invoice.lines.map(
        (line) => [
          line.name,
          '${line.quantity}',
          '${line.unitPrice}',
          '${line.total}',
        ],
      ),
    ];

    final bytes = _buildDocx(invoice, rows);

    await _shareFile(
      bytes,
      '${invoice.invoiceNumber}.docx',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    );
  }

  static Future<void> _shareFile(
    List<int> bytes,
    String name,
    String mimeType,
  ) async {
    await Share.shareXFiles(
      [
        XFile.fromData(
          Uint8List.fromList(bytes),
          name: name,
          mimeType: mimeType,
        ),
      ],
      text: 'فاتورة ${name.split('.').first}',
    );
  }

  static List<int> _zip(Map<String, String> files) {
    final archive = Archive();

    for (final entry in files.entries) {
      final data = utf8.encode(entry.value);
      archive.addFile(
        ArchiveFile(entry.key, data.length, data),
      );
    }

    return ZipEncoder().encode(archive, level: 6);
  }

  static List<int> _buildXlsx(List<List<Object?>> rows) {
    String col(int index) {
      var value = index + 1;
      var result = '';

      while (value > 0) {
        final remainder = (value - 1) % 26;
        result = String.fromCharCode(65 + remainder) + result;
        value = (value - 1) ~/ 26;
      }

      return result;
    }

    final sheetRows = <String>[];

    for (var r = 0; r < rows.length; r++) {
      final cells = <String>[];

      for (var c = 0; c < rows[r].length; c++) {
        final value = rows[r][c] ?? '';
        final address = '${col(c)}${r + 1}';

        if (value is num) {
          cells.add('<c r="$address"><v>$value</v></c>');
        } else {
          final escaped = _xml('$value');
          cells.add(
            '<c r="$address" t="inlineStr"><is><t xml:space="preserve">$escaped</t></is></c>',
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
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><bookViews><workbookView/></bookViews><sheets><sheet name="الفاتورة" sheetId="1" r:id="rId1"/></sheets></workbook>',
      'xl/_rels/workbook.xml.rels':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>',
      'xl/worksheets/sheet1.xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView rightToLeft="1" workbookViewId="0"/></sheetViews><sheetData>${sheetRows.join()}</sheetData></worksheet>',
    });
  }

  static List<int> _buildDocx(
    InvoiceDocument invoice,
    List<List<String>> rows,
  ) {
    final tableRows = rows.map((row) {
      final cells = row.map((cell) {
        return '<w:tc><w:tcPr/><w:p><w:pPr><w:bidi/><w:jc w:val="right"/></w:pPr><w:r><w:rPr><w:rFonts w:ascii="Noto Naskh Arabic" w:hAnsi="Noto Naskh Arabic" w:cs="Noto Naskh Arabic"/><w:rtl/></w:rPr><w:t xml:space="preserve">${_xml(cell)}</w:t></w:r></w:p></w:tc>';
      }).join();

      return '<w:tr>$cells</w:tr>';
    }).join();

    final body = '''
      <w:p><w:pPr><w:bidi/><w:jc w:val="center"/></w:pPr><w:r><w:rPr><w:b/><w:rtl/><w:rFonts w:ascii="Noto Naskh Arabic" w:hAnsi="Noto Naskh Arabic" w:cs="Noto Naskh Arabic"/></w:rPr><w:t>${_xml(invoice.shopName)}</w:t></w:r></w:p>
      <w:p><w:pPr><w:bidi/><w:jc w:val="center"/></w:pPr><w:r><w:rPr><w:b/><w:rtl/></w:rPr><w:t>فاتورة بيع</w:t></w:r></w:p>
      <w:p><w:pPr><w:bidi/><w:jc w:val="right"/></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t>رقم الفاتورة: ${_xml(invoice.invoiceNumber)}    التاريخ: ${_xml(invoice.dateText)}</w:t></w:r></w:p>
      <w:p><w:pPr><w:bidi/><w:jc w:val="right"/></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t>العميل: ${_xml(invoice.customerName)}</w:t></w:r></w:p>
      <w:tbl><w:tblPr><w:bidiVisual/><w:tblBorders><w:top w:val="single" w:sz="4"/><w:left w:val="single" w:sz="4"/><w:bottom w:val="single" w:sz="4"/><w:right w:val="single" w:sz="4"/><w:insideH w:val="single" w:sz="4"/><w:insideV w:val="single" w:sz="4"/></w:tblBorders></w:tblPr><w:tblGrid><w:gridCol w:w="2600"/><w:gridCol w:w="1800"/><w:gridCol w:w="2200"/><w:gridCol w:w="2200"/></w:tblGrid>$tableRows</w:tbl>
      <w:p><w:pPr><w:bidi/><w:jc w:val="right"/></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t>الإجمالي قبل الخصم: ${_xml(invoice.amount(invoice.subtotal))}</w:t></w:r></w:p>
      <w:p><w:pPr><w:bidi/><w:jc w:val="right"/></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t>الخصم: ${_xml(invoice.amount(invoice.discount))}</w:t></w:r></w:p>
      <w:p><w:pPr><w:bidi/><w:jc w:val="right"/></w:pPr><w:r><w:rPr><w:b/><w:rtl/></w:rPr><w:t>الإجمالي: ${_xml(invoice.amount(invoice.total))}</w:t></w:r></w:p>
      <w:p><w:pPr><w:bidi/><w:jc w:val="right"/></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t>المدفوع: ${_xml(invoice.amount(invoice.paid))}</w:t></w:r></w:p>
      <w:p><w:pPr><w:bidi/><w:jc w:val="right"/></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t>المتبقي: ${_xml(invoice.amount(invoice.balance))}</w:t></w:r></w:p>
    ''';

    return _zip({
      '[Content_Types].xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>',
      '_rels/.rels':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>',
      'word/document.xml':
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>$body<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="900" w:right="900" w:bottom="900" w:left="900"/></w:sectPr></w:body></w:document>',
    });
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
