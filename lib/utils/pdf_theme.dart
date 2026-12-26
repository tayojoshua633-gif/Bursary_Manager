import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/widgets.dart' as pw;

/// Shared font theme for every generated PDF.
///
/// The pdf package's built-in Helvetica cannot draw ₦ (it prints a box),
/// so all documents use the bundled Roboto instead. [init] runs once in
/// main(); pass [theme] to `pw.Document(theme: PdfAppTheme.theme)`.
class PdfAppTheme {
  PdfAppTheme._();

  static pw.ThemeData? _theme;

  /// Null only if the fonts failed to load, in which case pdf falls back to
  /// its default font.
  static pw.ThemeData? get theme => _theme;

  static Future<void> init() async {
    if (_theme != null) return;
    try {
      Future<pw.Font> font(String name) async =>
          pw.Font.ttf(await rootBundle.load('assets/fonts/$name'));
      final bold = await font('Roboto-Bold.ttf');
      _theme = pw.ThemeData.withFont(
        base: await font('Roboto-Regular.ttf'),
        bold: bold,
        italic: await font('Roboto-Italic.ttf'),
        boldItalic: bold,
      );
    } catch (e) {
      debugPrint('⚠️ Could not load PDF fonts: $e');
    }
  }
}
