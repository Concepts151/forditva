import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart' as ap;
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:forditva/services/gemini_image_service.dart';
import 'package:forditva/widgets/wiu_gate.dart';
import 'package:forditva/services/gemini_translation_service.dart';
import 'package:forditva/services/gemini_tts_service.dart';
import 'package:share_plus/share_plus.dart'; // your Gemini client
import 'package:forditva/utils/utils.dart';
import 'package:forditva/widgets/document_reader.dart';
import 'package:forditva/widgets/cropper.dart';
import 'package:forditva/widgets/error_dialog.dart';
import 'package:forditva/services/document_conversion_service.dart';
import 'package:forditva/widgets/document_question_dialog.dart';
import 'package:forditva/tutor/tutor_page.dart';
import 'package:forditva/widgets/language_mismatch_dialog.dart';
import 'package:forditva/widgets/pdf_page_selector.dart';
import 'package:forditva/widgets/wallet_dialogs.dart' show condensedDialog;
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'flutter_gen/gen_l10n/app_localizations.dart';
import 'services/third_language_pref.dart';
import 'spacing.dart';
import 'widgets/copied_toast.dart';

// Colors and constants
const Color navRed = Color(0xFFCD2A3E);
const Color navGreen = Color(0xFF436F4D);
const Color textGrey = Color(0xFF898888);
const Color gold = Colors.amber;

enum Language { hu, de, en, nl, fr, es, ru, it }

/// This page keeps its own local Language enum (hu/de/en/...) instead of
/// importing models/language_enum.dart, so the shared "third language"
/// preference is looked up by its two-letter code rather than by type.
Language _localThirdLang() {
  switch (ThirdLanguagePref.currentCode) {
    case 'NL':
      return Language.nl;
    case 'FR':
      return Language.fr;
    case 'ES':
      return Language.es;
    case 'RU':
      return Language.ru;
    case 'IT':
      return Language.it;
    case 'EN':
    default:
      return Language.en;
  }
}

/// What the File page keeps while another page (the Tutor) is open. The main
/// screen builds only the current page, so this page's state is thrown away
/// when the user leaves it. Without this, coming back from the Tutor lost the
/// page selection ("pages 4-5") and both results, and the next mode switch
/// read the whole document again at the user's cost (Markus, 2026-11-02).
/// Lives in memory only; the last image and result are also saved to disk.
class _FileSession {
  static bool saved = false;
  static File? imageFile;
  static File? croppedImageFile;
  static String? pdfPageSpec;
  static String? convertedFrom;
  static String resultText = '';
  static String? translateResultCache;
  static String? interpretResultCache;
  static bool interpretMode = false;
  static Language leftLang = Language.de;
  static Language rightLang = Language.hu;
  static List<String> docLanguages = const [];
  static String? docLanguagesKey;
}

class ImagePlaceholderPage extends StatefulWidget {
  const ImagePlaceholderPage({super.key});
  @override
  State<ImagePlaceholderPage> createState() => _ImagePlaceholderPageState();
}

class _ImagePlaceholderPageState extends State<ImagePlaceholderPage> {
  // Image picking
  final ImagePicker _picker = ImagePicker();
  File? _imageFile;
  File? _croppedImageFile; // The cropped image (if any)

  /// True when the picked file is a PDF rather than an image (Markus,
  /// 2026-07-14: the Image page should accept files/PDFs too). PDFs skip the
  /// cropper (nothing to draw a polygon on) and can't render via Image.file,
  /// so the preview shows a document placeholder instead. Gemini accepts the
  /// PDF straight through as inline_data, same as an image.
  bool get _isPdf =>
      _imageFile != null && _imageFile!.path.toLowerCase().endsWith('.pdf');

  /// A plain-text file. Gemini reads it straight through as text/plain
  /// inline_data, same path as a PDF, so no conversion server is needed.
  bool get _isTextFile =>
      _imageFile != null && _imageFile!.path.toLowerCase().endsWith('.txt');

  /// Loaded file has no bitmap to show (PDF or text).
  bool get _isDocumentFile => _isPdf || _isTextFile;

  /// The original type ("DOCX", ...) when the loaded PDF was converted from
  /// an Office file; null for a real PDF or anything else.
  String? _convertedFrom;

  /// The loaded file's name. A converted Office file shows its own name
  /// ("Brief.docx"), not the PDF the server made ("Brief_1761...pdf").
  String get _documentName {
    final name = _imageFile!.path.split(RegExp(r'[/\\]')).last;
    final from = _convertedFrom;
    if (from == null) return name;
    final base = name.replaceFirst(RegExp(r'(_\d+)?\.pdf$'), '');
    return '$base.${from.toLowerCase()}';
  }

  /// Markus's file-type icon for the loaded document (2026-10-29: "the user
  /// will understand that it's not PDF, but some other kind of file").
  String get _documentIcon {
    if (_isTextFile) return 'assets/png24/red/r_txt.png';
    return switch (_convertedFrom) {
      'XLS' || 'XLSX' || 'ODS' => 'assets/png24/red/r_xls.png',
      'DOC' || 'DOCX' || 'ODT' => 'assets/png24/red/r_doc.png',
      _ => 'assets/png24/red/r_pdf.png',
    };
  }

  /// Which pages of the current PDF to process, e.g. "3" or "2-5". Null =
  /// all pages. Asked once when the PDF is picked (Markus, 2026-07-15:
  /// "maybe you can ask which page of a PDF should be opened") and kept so
  /// re-runs (language switch, retranslate) honor the same choice.
  String? _pdfPageSpec;

  // Languages the last analysis found in the document (two-letter codes),
  // and which document/page selection they belong to. Lets a source-language
  // change be refused instantly, without paying to read the document again
  // (Markus, 2026-10-09).
  List<String> _docLanguages = const [];
  String? _docLanguagesKey;

  String _documentKey(File file) => '${file.path}|${_pdfPageSpec ?? ''}';

  /// The known languages of the document currently loaded, or empty.
  List<String> get _knownDocLanguages {
    final file = _croppedImageFile ?? _imageFile;
    if (file == null || _docLanguagesKey != _documentKey(file)) return const [];
    return _docLanguages;
  }

  // AI service & state
  final GeminiImageService _chat = GeminiImageService();
  final _ttsService = GeminiTtsService();
  ap.AudioPlayer? _resultPlayer;

  /// Extracts plain, speakable text from the result (JSON segments or HTML).
  String _speakableText() {
    final raw = _resultText.trim();
    if (raw.isEmpty) return '';
    try {
      final decoded = json.decode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => (e is Map ? e['t']?.toString() : null) ?? '')
            .where((s) => s.isNotEmpty)
            .join('. ');
      }
    } catch (_) {}
    return raw
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// The result as plain text for Copy and Share. The explanation is stored
  /// as HTML and a translation as JSON segments; neither should reach the
  /// clipboard as markup (Markus, 2026-11-02, pasted `<p>`/`<strong>` tags).
  String _copyableText() {
    final raw = _resultText.trim();
    if (raw.isEmpty) return '';
    final salvaged = _isJsonArray(raw) ? raw : _extractJsonArray(raw);
    if (salvaged != null) {
      try {
        final decoded = json.decode(salvaged);
        if (decoded is List) {
          return decoded
              .map((e) => (e is Map ? e['t']?.toString() : null) ?? '')
              .where((t) => t.isNotEmpty)
              .join('\n');
        }
      } catch (_) {}
    }
    return stripHtmlCodeFence(raw)
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAllMapped(
          RegExp(r'<li[^>]*>', caseSensitive: false),
          (_) => '\n• ',
        )
        .replaceAll(
          RegExp(r'</(p|h[1-6]|ul|ol|div)>', caseSensitive: false),
          '\n',
        )
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll(RegExp(r'[ \t]+\n'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  // Public so the nav bar (main.dart, via a GlobalKey) can reactively enable
  // the Tutor bulb only while Hungarian text is actually present on this page.
  final ValueNotifier<bool> hasHungarianText = ValueNotifier(false);

  void _updateHasHungarianText() {
    final has = _hungarianText().isNotEmpty;
    if (has == hasHungarianText.value) return;
    // Called from build(), and the nav bar rebuilds on this notifier, so
    // setting it mid-build threw "setState() called during build". Apply it
    // right after the frame instead.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) hasHungarianText.value = has;
    });
  }

  /// Extracts the Hungarian segment(s) from the result, whichever side
  /// (original 'o' or translated 't') is currently set to Hungarian.
  /// Explain mode shows an explanation in the target language, not the
  /// document's text, so the Hungarian comes from the translation of the
  /// same document, or there is none (2026-10-29: the Tutor got the German
  /// explanation and Decoding failed on it).
  String _hungarianText() {
    final raw =
        (_interpretMode ? (_translateResultCache ?? '') : _resultText).trim();
    if (raw.isEmpty) return '';
    if (_rightLang != Language.hu && _leftLang != Language.hu) return '';
    final key = _rightLang == Language.hu ? 'o' : 't';
    try {
      final decoded = json.decode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => (e is Map ? e[key]?.toString() : null) ?? '')
            .where((s) => s.isNotEmpty)
            .join('. ');
      }
    } catch (_) {}
    if (_interpretMode) return '';
    return raw
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  // Tutor: called by the nav bar's bulb button (main.dart, via GlobalKey).
  void openTutor() {
    // The new Tutor page (Markus, 2026-10-09) replaces the old popup.
    TutorLauncher.open(
      _hungarianText(),
      otherLangCode: _langCode(
        _leftLang == Language.hu ? _rightLang : _leftLang,
      ),
    );
  }

  /// Read-aloud state for the speaker icon: the app's loader while the
  /// voice is generated (seconds for a long text), then Markus's pause icon
  /// while it plays (tap stops). It had no feedback at all before (Markus,
  /// 2026-10-25).
  bool _isPreparingSpeech = false;
  bool _isSpeaking = false;
  StreamSubscription<ap.PlayerState>? _resultPlayerSub;

  Future<void> _speakResult() async {
    final text = _speakableText();
    if (text.isEmpty || _isPreparingSpeech) return;
    setState(() => _isPreparingSpeech = true);
    try {
      _resultPlayer ??= ap.AudioPlayer();
      _resultPlayerSub ??= _resultPlayer!.onPlayerStateChanged.listen((state) {
        if (!mounted) return;
        setState(() => _isSpeaking = state == ap.PlayerState.playing);
      });
      await _resultPlayer!.stop();
      final file = await _ttsService.synthesizeSpeech(
        text: text,
        langCode: _langCode(_leftLang),
      );
      await _resultPlayer!.play(ap.DeviceFileSource(file.path));
    } catch (e) {
      debugPrint('Image TTS failed: $e');
      if (mounted) showTtsError(context, e);
    } finally {
      if (mounted) setState(() => _isPreparingSpeech = false);
    }
  }

  Future<void> _stopResultSpeech() async {
    await _resultPlayer?.stop();
    if (mounted) setState(() => _isSpeaking = false);
  }

  /// Opens the "ask a question about this document" modal (Markus,
  /// 2026-07-23 voice note: a "?" button next to a translated PDF/image that
  /// opens a field to type a question about it). The dialog's own labels
  /// (title/hint/buttons) are in the app's UI language via AppLocalizations,
  /// but the generated answer itself follows the selected target language
  /// (_leftLang), same as the translation output (Markus, 2026-07-25 voice
  /// note: "the translations need to go to this defined target language, so
  /// here also the explanation for the PDF file" — this used to answer in
  /// the UI language instead).
  Future<void> _askQuestion() async {
    final doc = _croppedImageFile ?? _imageFile;
    if (doc == null || _isProcessing) return;
    if (!await ensureWiuBalance(context)) return;
    if (!mounted) return;
    showDialog(
      context: context,
      builder:
          (_) => DocumentQuestionDialog(
            file: doc,
            pdfPages: _isPdf ? _pdfPageSpec : null,
            answerLangCode: _langCode(_leftLang),
          ),
    );
  }

  bool _isProcessing = false;
  // Shown under the loader while _isProcessing (Markus, 2026-08: separate
  // "Converting document..." / "Analyzing and translating..." states so it's
  // clear why Office/text files take an extra moment before translation
  // starts). Empty = no status text (e.g. a plain image/PDF still shows just
  // the loader).
  String _statusText = '';
  String _resultText = '';

  // Caches the last successful result per mode for the currently loaded
  // document, so flipping the translate/explain toggle back to a mode
  // already computed just redisplays it instead of calling Gemini (and
  // spending WIU) again (Markus, 2026-07-24: "store in the cache when I am
  // switching from explanation to translation mode, that it will not
  // calculate again"). Cleared whenever a new document loads or the
  // language pair changes, since either invalidates both results.
  String? _translateResultCache;
  String? _interpretResultCache;

  // Split/drag state
  double _splitRatio = 0.5;
  static const double _dividerH = 10.0;
  double _zoomLevel = 1.0; // Default zoom factor (1x)

  // Pinch-to-zoom for the result panel text. _zoomLevel already fed into the
  // font-size math everywhere below, but nothing ever moved it away from 1.0
  // (Markus, 2026-07-27 voice note: "I am not able to resize it with a
  // finger gesture"). Tracked via raw Listener/pointer events rather than a
  // GestureDetector's scale recognizer, since the latter would compete with
  // the panel's own vertical ScrollView for single-finger drags; Listener
  // only observes events, so normal one-finger scrolling is untouched and
  // only genuine two-finger pinches move the zoom.
  final Map<int, Offset> _resultPointers = {};
  double? _pinchStartDistance;
  double _pinchStartZoom = 1.0;

  void _onResultPointerDown(PointerDownEvent event) {
    _resultPointers[event.pointer] = event.position;
    if (_resultPointers.length == 2) {
      final points = _resultPointers.values.toList();
      _pinchStartDistance = (points[0] - points[1]).distance;
      _pinchStartZoom = _zoomLevel;
    }
  }

  void _onResultPointerMove(PointerMoveEvent event) {
    if (!_resultPointers.containsKey(event.pointer)) return;
    _resultPointers[event.pointer] = event.position;
    final startDistance = _pinchStartDistance;
    if (_resultPointers.length == 2 &&
        startDistance != null &&
        startDistance > 0) {
      final points = _resultPointers.values.toList();
      final currentDistance = (points[0] - points[1]).distance;
      setState(() {
        _zoomLevel = (_pinchStartZoom * currentDistance / startDistance).clamp(
          0.6,
          2.0,
        );
      });
    }
  }

  void _onResultPointerUp(PointerEvent event) {
    _resultPointers.remove(event.pointer);
    if (_resultPointers.length < 2) _pinchStartDistance = null;
  }

  // Capture resolution for the picker. Was maxWidth 512 / quality 70, which
  // is far too small to read a document photo: the text was destroyed before
  // Gemini ever saw it, so it kept reporting the image wasn't clear enough
  // (Markus, 2026-07-14, after photographing a document). 2048px keeps
  // document text legible; the extra Gemini image tokens cost a fraction of
  // a WIU per call, so it's cheap next to a failed read.
  static const double _pickMaxWidth = 2048;
  static const int _pickQuality = 90;

  final GeminiTranslator _gemini =
      GeminiTranslator(); // Already used in your other pages

  // Language switcher state
  Language _leftLang = Language.de;
  Language _rightLang = Language.hu;

  /// True only when essentially NOTHING could be read.
  ///
  /// This used to return true if the result contained "{unsafe}" or
  /// "illegible" anywhere. But the translate prompt marks each individually
  /// unreadable segment as "{unsafe}", and the interpret prompt is told to
  /// say "illegible" for any unclear part. So a document where 29 of 30
  /// segments read perfectly was thrown away wholesale because of the one
  /// blurry line, and the more text the photo had, the more likely that
  /// became (Markus, 2026-07-15: "I was taking a photo with more text and
  /// it's telling me the quality is not good enough"). Now it only rejects
  /// when every segment failed.
  bool _imageIsUnclear(String result) {
    final clean = result.trim();
    if (clean.isEmpty) return true;

    // Interpret mode returns HTML; only the explicit sentinel means failure.
    if (_interpretMode) {
      return clean.toLowerCase().contains("can't understand the image") ||
          clean.toLowerCase().contains('cant understand the image');
    }

    // Translate mode returns a JSON array of {"o":..,"t":..} segments.
    try {
      final decoded = json.decode(stripHtmlCodeFence(clean));
      if (decoded is List) {
        if (decoded.isEmpty) return true;
        final unreadable =
            decoded.where((e) {
              if (e is! Map) return true;
              final o = (e['o'] ?? '').toString().toLowerCase();
              return o.contains('{unsafe}') || o.trim().isEmpty;
            }).length;
        // Only a total failure counts as "not clear".
        return unreadable == decoded.length;
      }
    } catch (_) {
      // Not parseable as JSON: fall through to the conservative check below.
    }

    return clean.toLowerCase().contains('{unsafe}') &&
        !clean.contains('"t"'); // nothing translated at all
  }

  /// True only when Gemini came back with a well-formed but empty JSON
  /// array, i.e. the prompt's own "if you can't detect any text, return []"
  /// instruction fired. That means it looked at the whole document and
  /// found nothing in the selected source language, which is a language
  /// mismatch, not a blurry photo (Markus, 2026-07-15: a PDF titled
  /// "Hungarian-..." that turned out to be English text about Hungarian
  /// art, so selecting Hungarian as source correctly found nothing). Kept
  /// separate from [_imageIsUnclear], which also covers the case where
  /// Gemini found segments but couldn't read them.
  bool _noMatchingLanguageText(String result) {
    if (_interpretMode) return false;
    try {
      final decoded = json.decode(stripHtmlCodeFence(result.trim()));
      return decoded is List && decoded.isEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> _saveState(File imageFile, String resultText) async {
    final prefs = await SharedPreferences.getInstance();
    prefs.setString('lastImagePath', imageFile.path);
    prefs.setString('lastResultText', resultText);
  }

  // Flag/image and label maps
  final Map<Language, String> _flagPaths = {
    Language.en: 'assets/flags/EN_BW_LS.png',
    Language.de: 'assets/flags/DE_BW_LS.png',
    Language.hu: 'assets/flags/HU_BW_LS.png',
    // No dedicated _BW_LS card flags for these yet — reuse the colored
    // settings-selector flag until Markus sends one.
    Language.nl: 'assets/flags/NL_L.png',
    Language.fr: 'assets/flags/FR_L.png',
    Language.es: 'assets/flags/ES_L.png',
    Language.ru: 'assets/flags/RU_L.png',
    Language.it: 'assets/flags/IT_L.png',
  };
  // Label images exist only for EN/DE/HU. The NL/FR/ES/RU/IT paths pointed
  // at files that were never added, so picking one of those as the third
  // language broke the Image page's language row ("Unable to load asset");
  // they get a text label instead, like on the Document page.
  final Map<Language, String> _labelPaths = {
    Language.en: 'assets/images/EN-EN.png',
    Language.de: 'assets/images/DE-DE.png',
    Language.hu: 'assets/images/HU-HU.png',
  };

  Widget _languageLabel(Language lang) {
    final path = _labelPaths[lang];
    if (path != null) return Image.asset(path, height: 32);
    return Text(
      _langCode(lang),
      style: GoogleFonts.roboto(fontSize: 28, fontWeight: FontWeight.w500),
    );
  }

  String stripHtmlCodeFence(String input) {
    // Remove leading ```html or ```HTML and trailing ```
    final regex = RegExp(
      r'^```html\s*([\s\S]*?)```$',
      multiLine: true,
      caseSensitive: false,
    );
    final match = regex.firstMatch(input.trim());
    if (match != null) {
      return match.group(1)!.trim();
    }
    // If not a code fence but starts with ```html or ends with ```
    if (input.trim().startsWith('```html')) {
      return input
          .trim()
          .substring(7)
          .trim()
          .replaceAll(RegExp(r'```$'), '')
          .trim();
    }
    if (input.trim().startsWith('```')) {
      return input
          .trim()
          .substring(3)
          .trim()
          .replaceAll(RegExp(r'```$'), '')
          .trim();
    }
    return input.trim();
  }

  // Placeholder text for preview
  static const String _placeholderText = '';

  bool _interpretMode = false; // false = translate, true = interpret
  late final ScrollController _scrollController;
  bool _isJsonArray(String str) {
    try {
      final decoded = json.decode(str);
      return decoded is List;
    } catch (_) {
      return false;
    }
  }

  bool _isHtmlDoc(String str) {
    final s = str.trim();
    return s.startsWith('<') && s.endsWith('>');
  }

  /// Salvages a JSON array embedded in extra prose. Gemini sometimes breaks
  /// its own strict-JSON-only instruction and adds commentary (Markus,
  /// 2026-07-10: raw reasoning like `wait, "X" is fully visible` leaked into
  /// the displayed result). Finds the outermost '[' ... ']' and tries to
  /// parse just that; returns null if nothing valid can be recovered.
  String? _extractJsonArray(String str) {
    final start = str.indexOf('[');
    final end = str.lastIndexOf(']');
    if (start == -1 || end == -1 || end <= start) return null;
    final candidate = str.substring(start, end + 1);
    try {
      final decoded = json.decode(candidate);
      if (decoded is List) return candidate;
    } catch (_) {}
    return null;
  }

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    ThirdLanguagePref.notifier.addListener(_onThirdLanguageChanged);
    // The third language can change in Settings while the page is away; the
    // kept results belong to the old one, so start from the saved file then.
    bool known(Language l) =>
        l == Language.hu || l == Language.de || l == _localThirdLang();
    if (_FileSession.saved &&
        known(_FileSession.leftLang) &&
        known(_FileSession.rightLang)) {
      _restoreSession();
    } else {
      _loadState();
    }
  }

  void _restoreSession() {
    _imageFile = _FileSession.imageFile;
    _croppedImageFile = _FileSession.croppedImageFile;
    _pdfPageSpec = _FileSession.pdfPageSpec;
    _convertedFrom = _FileSession.convertedFrom;
    _resultText = _FileSession.resultText;
    _translateResultCache = _FileSession.translateResultCache;
    _interpretResultCache = _FileSession.interpretResultCache;
    _interpretMode = _FileSession.interpretMode;
    _leftLang = _FileSession.leftLang;
    _rightLang = _FileSession.rightLang;
    _docLanguages = _FileSession.docLanguages;
    _docLanguagesKey = _FileSession.docLanguagesKey;
  }

  void _saveSession() {
    _FileSession.saved = true;
    _FileSession.imageFile = _imageFile;
    _FileSession.croppedImageFile = _croppedImageFile;
    _FileSession.pdfPageSpec = _pdfPageSpec;
    _FileSession.convertedFrom = _convertedFrom;
    _FileSession.resultText = _resultText;
    _FileSession.translateResultCache = _translateResultCache;
    _FileSession.interpretResultCache = _interpretResultCache;
    _FileSession.interpretMode = _interpretMode;
    _FileSession.leftLang = _leftLang;
    _FileSession.rightLang = _rightLang;
    _FileSession.docLanguages = _docLanguages;
    _FileSession.docLanguagesKey = _docLanguagesKey;
  }

  /// The third language changed in Settings: switch to it right away. A new
  /// target re-translates the text already read (no new image read).
  Future<void> _onThirdLanguageChanged() async {
    if (!mounted) return;
    Language normalize(Language l) =>
        l == Language.hu || l == Language.de ? l : _localThirdLang();
    final left = normalize(_leftLang);
    final right = normalize(_rightLang);
    if (left == _leftLang && right == _rightLang) return;
    final targetChanged = left != _leftLang;
    final previousResult = _interpretMode ? null : _translateResultCache;
    setState(() {
      _leftLang = left;
      _rightLang = right;
      if (targetChanged) {
        _resultText = '';
        _translateResultCache = null;
        _interpretResultCache = null;
      }
    });
    if (targetChanged &&
        _imageFile != null &&
        !await _retranslateExtractedText(previousResult)) {
      _processImage(imageFile: _imageFile!);
    }
  }

  Future<void> _loadState() async {
    final prefs = await SharedPreferences.getInstance();
    final path = prefs.getString('lastImagePath');
    final result = prefs.getString('lastResultText');

    if (path != null && File(path).existsSync()) {
      setState(() {
        _imageFile = File(path);
        _croppedImageFile = null; // you could cache cropped version too
        _resultText = result ?? '';
      });
    }
  }

  @override
  void dispose() {
    _saveSession();
    ThirdLanguagePref.notifier.removeListener(_onThirdLanguageChanged);
    _scrollController.dispose();
    hasHungarianText.dispose();
    _resultPlayerSub?.cancel();
    _resultPlayer?.dispose();
    super.dispose();
  }

  // Utility for getting language code for ChatGptService
  String _langCode(Language lang) {
    switch (lang) {
      case Language.en:
        return "EN";
      case Language.de:
        return "DE";
      case Language.hu:
        return "HU";
      case Language.nl:
        return "NL";
      case Language.fr:
        return "FR";
      case Language.es:
        return "ES";
      case Language.ru:
        return "RU";
      case Language.it:
        return "IT";
    }
  }

  // Get next language in the enum, skipping the 'other'. The third slot is
  // whatever the user picked in Settings (defaults to English).
  Language _next(Language current, Language other) {
    final list = [Language.hu, Language.de, _localThirdLang()];
    int i = list.indexOf(current);
    Language next = list[(i + 1) % list.length];
    if (next == other) {
      next = list[(i + 2) % list.length];
    }
    return next;
  }

  List<dynamic>? extractFirstJsonArray(String input) {
    final arrayMatch = RegExp(r'(\[[\s\S]*\])').firstMatch(input);
    if (arrayMatch != null) {
      try {
        return json.decode(arrayMatch.group(1)!);
      } catch (e) {
        // still not valid JSON, fallback
        return null;
      }
    }
    return null;
  }

  /// The result as shown in the lower panel: translation pairs, an HTML
  /// explanation, or the fallback text. [panelH] sizes the HTML and fallback
  /// text, [zoom] is the pinch zoom. Shared with the full-screen reader.
  Widget _resultBody(double panelH, double zoom) {
    final res = _resultText.isNotEmpty ? _resultText : _placeholderText;
    final htmlStr = stripHtmlCodeFence(res);
    final salvagedJson = _isJsonArray(res) ? res : _extractJsonArray(res);
    if (salvagedJson != null) {
      return formattedJsonResult(
        salvagedJson,
        panelH,
        onlyTranslated: _laActive, // Hide original if LA is active
        zoom: zoom,
      );
    } else if (_isHtmlDoc(htmlStr)) {
      return Html(
        data: htmlStr,
        style: {
          "body": Style(
            fontSize: FontSize(calculateFontSizes(res, panelH) * zoom),
            // Tighter than the library's 1.2 default, paired with the
            // smaller font above (Markus, 2026-07-27: "spacing between the
            // lines are really big").
            lineHeight: LineHeight.number(0.95),
            fontFamily: GoogleFonts.robotoCondensed().fontFamily,
            // Start at the top edge, no 8 px frame (Markus's video,
            // 2026-10-29: "start here on the top").
            margin: Margins.zero,
          ),
          // The library gives every paragraph and list a full empty line
          // above and below, and lists a 40 px indent. Markus, 2026-10-29:
          // "a bit more, but not too much" between blocks, and the bullet
          // list further left, higher and wider.
          "p": Style(margin: Margins.only(bottom: 0.5, unit: Unit.em)),
          "ul": Style(
            margin: Margins.only(bottom: 0.5, unit: Unit.em),
            padding: HtmlPaddings.only(inlineStart: 1.2, unit: Unit.em),
          ),
          "ol": Style(
            margin: Margins.only(bottom: 0.5, unit: Unit.em),
            padding: HtmlPaddings.only(inlineStart: 1.6, unit: Unit.em),
          ),
          "li": Style(margin: Margins.only(bottom: 0.3, unit: Unit.em)),
          for (final h in ['h1', 'h2', 'h3', 'h4'])
            h: Style(
              margin: Margins.only(top: 0.3, bottom: 0.3, unit: Unit.em),
            ),
        },
      );
    }
    // Non-empty but neither valid JSON nor HTML: Gemini broke its own
    // strict-output format (Markus, 2026-07-10: raw reasoning text leaked
    // into the result). Never show that raw text — fall back to a clean
    // message, same as an unclear image. Empty/placeholder text still
    // renders as before.
    final shown =
        res.isEmpty ? res : AppLocalizations.of(context)!.imageNotClearBody;
    return Text(
      shown,
      style: GoogleFonts.robotoCondensed(
        fontSize: calculateFontSizes(shown, panelH) * zoom,
        letterSpacing: -0.3,
      ),
    );
  }

  Widget formattedJsonResult(
    String jsonStr,
    double panelH, {
    bool onlyTranslated = false,
    double zoom = 1.0,
  }) {
    final items = robustJsonArrayExtractor(jsonStr);

    if (items == null) {
      return Text(
        jsonStr,
        style: GoogleFonts.robotoCondensed(fontSize: 22, color: Colors.black),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children:
          items.map<Widget>((item) {
            final orig = (item['o'] ?? '').toString().trim();
            final trans = (item['t'] ?? '').toString().trim();
            if (orig.isEmpty && trans.isEmpty) return const SizedBox.shrink();
            return Padding(
              // Was 8.0 — combined with the oversized 24px flat font this
              // read as too much space between lines (Markus, 2026-07-27).
              padding: const EdgeInsets.symmetric(vertical: 4.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Text already in the target language comes back
                  // unchanged; show it once, not twice.
                  if (!onlyTranslated && orig.isNotEmpty && orig != trans)
                    Text(
                      orig,
                      style: GoogleFonts.robotoCondensed(
                        // Was a flat 24.0, oversized for body text; also
                        // never actually adjustable, _zoomLevel had no
                        // gesture wired to it. Both fixed here.
                        fontSize: 17.0 * zoom,
                        height: 1.15,
                        fontWeight: FontWeight.w500,
                        color: navRed,
                      ),
                    ),
                  if (trans.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        trans,
                        style: GoogleFonts.robotoCondensed(
                          fontSize: 17.0 * zoom,
                          height: 1.15,
                          fontWeight: FontWeight.w500,
                          color: navGreen,
                        ),
                      ),
                    ),
                ],
              ),
            );
          }).toList(),
    );
  }

  String stripCodeFence(String input) {
    // Removes any kind of triple-backtick code block, including ```json, ```html, etc.
    final fence = RegExp(
      r'^\s*```[\w]*\s*([\s\S]*?)```$',
      multiLine: true,
      caseSensitive: false,
    );
    final match = fence.firstMatch(input.trim());
    if (match != null) return match.group(1)!.trim();
    // Handles just starting with ```
    if (input.trim().startsWith('```')) {
      return input
          .trim()
          .replaceAll(RegExp(r'^```[\w]*'), '')
          .replaceAll('```', '')
          .trim();
    }
    return input.trim();
  }

  /// Gemini takes at most 20 MB per request, and sending a file adds about
  /// a third, so 14 MB is the largest file that still fits. Markus's 15.3 MB
  /// PDF failed after 10 s with "service unavailable" (2026-10-29: "block
  /// too big such files or tell the user").
  static const _maxFileBytes = 14000000;

  /// False (after telling the user) when [file] is too big to send.
  Future<bool> _fileFits(File file) async {
    final bytes = await file.length();
    if (bytes <= _maxFileBytes || !mounted) return bytes <= _maxFileBytes;
    final loc = AppLocalizations.of(context)!;
    var size = (bytes / 1000000).toStringAsFixed(1);
    if (loc.localeName != 'en') size = size.replaceAll('.', ',');
    await showDialog<void>(
      context: context,
      builder:
          (dialogContext) => condensedDialog(
            dialogContext,
            AlertDialog(
              title: Text(loc.fileTooLargeTitle),
              content: Text(
                loc.fileTooLargeBody(size),
                style: const TextStyle(fontSize: 18, height: 1.3),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: Text(loc.ok),
                ),
              ],
            ),
          ),
    );
    return false;
  }

  Future<void> _processImage({required File imageFile}) async {
    if (!await _fileFits(imageFile) || !mounted) return;
    if (!await ensureWiuBalance(context)) return;

    // The request takes 20-60 s. Keep what it was asked for: if the user
    // switches between translate and explain, or loads another picture,
    // meanwhile, the answer must not land in the other mode or on the other
    // picture (Markus, 2026-11-02: an explanation showed up in translate
    // mode and then went to the Tutor as "Hungarian text").
    final interpret = _interpretMode;
    final startImage = _imageFile;
    var stale = false;

    setState(() {
      _isProcessing = true;
      _statusText = AppLocalizations.of(context)!.analyzingAndTranslating;
      _resultText = '';
    });
    await _saveState(_croppedImageFile ?? _imageFile!, _resultText);

    try {
      // A rough look at the language first, so a wrong source language is
      // caught before minutes of analysis (Markus, 2026-11-02). Skipped when
      // an earlier analysis of this document already told its languages.
      if (!interpret && _docLanguagesKey != _documentKey(imageFile)) {
        final sourceCode = _langCode(_rightLang);
        final detected = await _chat.detectDocumentLanguage(
          file: imageFile,
          pdfPages: _isPdf ? _pdfPageSpec : null,
        );
        if (!mounted || !identical(_imageFile, startImage)) {
          stale = true;
          return;
        }
        final offered = [
          Language.hu,
          Language.de,
          _localThirdLang(),
        ].map(_langCode);
        if (detected != null &&
            detected != sourceCode &&
            offered.contains(detected)) {
          setState(() {
            _isProcessing = false;
            _statusText = '';
          });
          final useDetected = await showLanguageMismatchDialog(
            context,
            selectedCode: sourceCode,
            detectedCode: detected,
          );
          if (useDetected && mounted) {
            setState(() {
              _applySource(_langFromCode(detected));
              _translateResultCache = null;
              _interpretResultCache = null;
            });
            _processImage(imageFile: imageFile);
          }
          return;
        }
      }
      final out = await _chat.processImage(
        imageFile: imageFile,
        translate: !interpret,
        interpret: interpret,
        fromLangCode: _langCode(_rightLang),
        toLangCode: _langCode(_leftLang),
        pdfPages: _isPdf ? _pdfPageSpec : null,
      );

      if (!mounted || !identical(_imageFile, startImage)) {
        stale = true; // another picture was loaded meanwhile
        return;
      }
      final sourceCode = _langCode(_rightLang);
      final noMatchingText = _noMatchingLanguageText(out);

      // Remember which languages the document contains. When text WAS found
      // in the chosen source language, trust that over the reported list.
      var docLanguages = _chat.lastDocumentLanguages;
      if (!interpret &&
          !noMatchingText &&
          docLanguages.isNotEmpty &&
          !docLanguages.contains(sourceCode)) {
        docLanguages = [...docLanguages, sourceCode];
      }
      _docLanguages = docLanguages;
      _docLanguagesKey = _documentKey(imageFile);

      // Only translate mode can tell a wrong source language from the
      // result: in interpret mode the output is in the target language.
      if (!interpret) {
        String? suggestion;
        var mismatch = false;
        if (noMatchingText) {
          // Nothing found in the chosen language (Markus's "kein EN-Text").
          mismatch = true;
          suggestion = _suggestSource(docLanguages, excluding: sourceCode);
        } else if (docLanguages.isEmpty) {
          // Older-style reply without a language list: fall back to
          // detecting the language of the extracted original segments.
          final detected = await _detectSegmentsLanguage(out);
          if (detected != null && detected != sourceCode) {
            mismatch = true;
            suggestion = detected;
          }
        }
        if (mismatch) {
          setState(() {
            _isProcessing = false;
            _resultText = '';
          });
          if (!mounted) return;
          final useSuggestion = await showLanguageMismatchDialog(
            context,
            selectedCode: sourceCode,
            detectedCode: suggestion,
          );
          if (useSuggestion && suggestion != null && mounted) {
            setState(() {
              _applySource(_langFromCode(suggestion!));
              _translateResultCache = null;
              _interpretResultCache = null;
            });
            if (_imageFile != null) _processImage(imageFile: _imageFile!);
          }
          return;
        }
      }

      final cleaned = out.trim();
      setState(() {
        // Show it only while the mode it was made for is still the one on
        // screen; it is kept in its own cache either way.
        if (_interpretMode == interpret) _resultText = cleaned;
        if (interpret) {
          _interpretResultCache = cleaned;
        } else {
          _translateResultCache = cleaned;
        }
      });
      await _saveState(_croppedImageFile ?? _imageFile!, cleaned);
      if (cleaned.isNotEmpty && !cleaned.startsWith("Error:")) {
        await _saveState(_croppedImageFile ?? _imageFile!, cleaned);
      }

      if (!mounted) return;
      if (_imageIsUnclear(out)) {
        showDialog(
          context: context,
          builder:
              (_) => AlertDialog(
                title: Text(AppLocalizations.of(context)!.imageNotClear),
                content: Text(AppLocalizations.of(context)!.imageNotClearBody),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(AppLocalizations.of(context)!.ok),
                  ),
                ],
              ),
        );
      }
    } catch (e) {
      debugPrint('Image processing failed: $e');
      // Show errors as a toast, not in the result box.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.serviceUnavailable),
          ),
        );
      }
    } finally {
      if (mounted && !stale) {
        setState(() {
          _isProcessing = false;
          _statusText = '';
        });
      }
    }
  }

  Language _langFromCode(String code) =>
      Language.values.firstWhere((l) => _langCode(l) == code);

  /// A language from [docLanguages] to offer instead of [excluding], or null
  /// when the document's languages are unknown.
  String? _suggestSource(
    List<String> docLanguages, {
    required String excluding,
  }) {
    for (final code in docLanguages) {
      if (code != excluding) return code;
    }
    return null;
  }

  /// Makes [source] the source language; if it equals the target, the target
  /// moves to the next language so the pair stays valid.
  void _applySource(Language source) {
    final previous = _rightLang;
    _rightLang = source;
    if (_leftLang == source) {
      _leftLang = previous != source ? previous : _next(_leftLang, source);
    }
  }

  /// Before re-reading the document for a new source language [candidate]:
  /// if the last analysis already showed the document has no [candidate]
  /// text, shows the shared mismatch panel instead and returns the language
  /// to use (the suggestion), or null to change nothing. Returns [candidate]
  /// when it is fine or the document's languages are unknown. No WIU spent.
  Future<Language?> _checkKnownSource(Language candidate) async {
    final known = _knownDocLanguages;
    final code = _langCode(candidate);
    if (known.isEmpty || known.contains(code)) return candidate;
    final suggestion = _suggestSource(known, excluding: code);
    final useSuggestion = await showLanguageMismatchDialog(
      context,
      selectedCode: code,
      detectedCode: suggestion,
    );
    if (!useSuggestion || suggestion == null) return null;
    return _langFromCode(suggestion);
  }

  /// Fallback detector for analysis replies without a language list: the
  /// language of the extracted original ("o") segments, or null when there
  /// is too little text or the detector is unsure.
  Future<String?> _detectSegmentsLanguage(String out) async {
    // Build the detection sample STRICTLY from the extracted "o" (original)
    // segments, never from Gemini's raw reply: JSON syntax (often in a
    // ```json fence) reliably reads as "EN" (Markus, 2026-07-15: a 100%
    // Hungarian utility bill reported as English).
    String fenceStripped = out.trim();
    final fenceMatch = RegExp(
      r'^```[a-zA-Z]*\s*([\s\S]*?)\s*```$',
    ).firstMatch(fenceStripped);
    if (fenceMatch != null) fenceStripped = fenceMatch.group(1)!.trim();

    String sampleText = '';
    try {
      final maybeJson = json.decode(fenceStripped);
      if (maybeJson is List && maybeJson.isNotEmpty) {
        // Every segment, so short fragments don't dominate (Markus,
        // 2026-07-10: genuine Hungarian misdetected as Portuguese).
        sampleText = maybeJson
            .map((e) => (e is Map && e['o'] != null) ? e['o'].toString() : '')
            .where((s) => s.isNotEmpty && !s.contains('{unsafe}'))
            .join(' ');
      }
    } catch (_) {
      sampleText = RegExp(r'"o"\s*:\s*"((?:[^"\\]|\\.)*)"')
          .allMatches(fenceStripped)
          .map((m) => m.group(1)!)
          .where((s) => !s.contains('{unsafe}'))
          .join(' ');
    }

    // Bills are full of dates, amounts and IDs that say nothing about the
    // language, so the "enough text to judge" guard counts letters only.
    final letterCount =
        RegExp(
          r'[a-zA-ZáéíóöőúüűÁÉÍÓÖŐÚÜŰäöüßÄÖÜàâçèêëîïôùûÀÂÇÈÊËÎÏÔÙÛñÑа-яА-Я]',
        ).allMatches(sampleText).length;
    if (letterCount < 20) return null;
    return detectSupportedLanguageCode(sampleText, _gemini);
  }

  /// After a TARGET-language change in translate mode: re-translates the
  /// segments already read from the image instead of sending the image again
  /// (Markus, video of 2026-09-29: "it is calculating again... the text was
  /// already here"). [previousResult] is the translate result from before the
  /// change. Returns false when that isn't possible (nothing extracted yet,
  /// unexpected format), so the caller can fall back to [_processImage].
  Future<bool> _retranslateExtractedText(String? previousResult) async {
    if (_interpretMode || previousResult == null) return false;
    var raw = previousResult.trim();
    final fence = RegExp(r'^```[a-zA-Z]*\s*([\s\S]*?)\s*```$').firstMatch(raw);
    if (fence != null) raw = fence.group(1)!.trim();

    final List<Map<String, dynamic>> segments;
    try {
      final decoded = json.decode(raw);
      if (decoded is! List) return false;
      segments = [
        for (final e in decoded)
          if (e is Map) Map<String, dynamic>.from(e),
      ];
    } catch (_) {
      return false;
    }
    // Illegible segments stay "{unsafe}"; only real text is re-translated.
    final readable = [
      for (final s in segments)
        if (s['o'] != null && !s['o'].toString().contains('{unsafe}')) s,
    ];
    if (readable.isEmpty) return false;
    if (!await ensureWiuBalance(context)) return true;
    if (!mounted) return true;

    setState(() {
      _isProcessing = true;
      _statusText = AppLocalizations.of(context)!.analyzingAndTranslating;
      _resultText = '';
    });
    try {
      final translations = await _chat.retranslateSegments(
        originals: [for (final s in readable) s['o'].toString()],
        fromLangCode: _langCode(_rightLang),
        toLangCode: _langCode(_leftLang),
      );
      for (var i = 0; i < readable.length; i++) {
        readable[i]['t'] = translations[i];
      }
      final cleaned = json.encode(segments);
      if (!mounted) return true;
      setState(() {
        _resultText = cleaned;
        _translateResultCache = cleaned;
      });
      await _saveState(_croppedImageFile ?? _imageFile!, cleaned);
      return true;
    } catch (e) {
      // Malformed reply or network trouble: fall back to the full re-read
      // so the user still gets a result.
      debugPrint('Re-translating extracted text failed, re-reading: $e');
      return false;
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _statusText = '';
        });
      }
    }
  }

  Future<void> _takePhoto() async {
    final XFile? picked = await _picker.pickImage(
      source: ImageSource.camera,
      maxWidth: _pickMaxWidth,
      imageQuality: _pickQuality,
    );
    if (picked != null) {
      // Same path as a picture from the gallery: it also clears the previous
      // document's results. A photo taken in explain mode kept the old
      // translation, which showed up on the next switch to translate mode
      // (Markus, 2026-11-02).
      await _loadImageWithCropper(File(picked.path));
    }
  }

  /// "Load from device" entry point: asks whether to pick a photo from the
  /// gallery or a document from files. These are separate pickers on both
  /// platforms (Photos vs Files on iOS, gallery vs document picker on
  /// Android), so replacing the gallery with the file picker outright would
  /// have taken the photo library away (Markus, 2026-07-15: "Load From
  /// should give you the option to pick from gallery or files").
  Future<void> _showLoadSourceSheet() async {
    final loc = AppLocalizations.of(context)!;
    final source = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder:
          (ctx) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.photo_library, color: navRed),
                  title: Text(
                    loc.pickFromGallery,
                    style: GoogleFonts.robotoCondensed(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () => Navigator.of(ctx).pop('gallery'),
                ),
                ListTile(
                  leading: const Icon(Icons.folder_open, color: navRed),
                  title: Text(
                    loc.pickFromFiles,
                    style: GoogleFonts.robotoCondensed(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () => Navigator.of(ctx).pop('files'),
                ),
              ],
            ),
          ),
    );
    if (source == 'gallery') {
      await _pickFromGallery();
    } else if (source == 'files') {
      await _pickFromFiles();
    }
  }

  /// Photo library (image_picker). Always an image, so it goes through the
  /// cropper.
  Future<void> _pickFromGallery() async {
    final XFile? picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: _pickMaxWidth,
      imageQuality: _pickQuality,
    );
    if (picked == null) return;
    await _loadImageWithCropper(File(picked.path));
  }

  /// Extensions Gemini can't read directly, so they're converted to PDF via
  /// our own LibreOffice-backed service first, then handled exactly like an
  /// uploaded PDF (Markus, 2026-08 proposal). Only offered in the file picker
  /// once that service is configured: until then every pick failed with the
  /// "conversion failed" dialog. TXT is no longer here, it needs no
  /// conversion (see [_isTextFile]).
  static const _officeExtensions = {'doc', 'docx', 'xls', 'xlsx', 'odt', 'ods'};

  final _conversionService = DocumentConversionService();

  /// Device files: images (which still go through the cropper), PDFs, and
  /// Office/text documents (converted to PDF first) — all three end up
  /// either in the cropper flow or the PDF page-picker flow. Markus,
  /// 2026-07-14 (PDF support), 2026-08 (Office/text via conversion).
  Future<void> _pickFromFiles() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: [
        'jpg',
        'jpeg',
        'png',
        'webp',
        'heic',
        'pdf',
        'txt',
        if (_conversionService.isConfigured) ..._officeExtensions,
      ],
    );
    final path = picked?.path;
    if (path == null) return;

    final extension = path.split('.').last.toLowerCase();
    File file = File(path);

    if (extension == 'txt') {
      // Plain text: no pages to pick and nothing to crop; send it as is.
      setState(() {
        _imageFile = file;
        _croppedImageFile = null;
        _pdfPageSpec = null;
        _convertedFrom = null;
        _resultText = '';
        _translateResultCache = null;
        _interpretResultCache = null;
      });
      await _processImage(imageFile: file);
      return;
    }

    if (_officeExtensions.contains(extension)) {
      final converted = await _convertOfficeDocument(file);
      if (converted == null) return; // failure already shown to the user
      file = converted;
    } else if (extension != 'pdf') {
      _pdfPageSpec = null;
      _convertedFrom = null;
      await _loadImageWithCropper(file);
      return;
    }

    if (!await _fileFits(file)) return;
    final convertedFrom =
        _officeExtensions.contains(extension) ? extension.toUpperCase() : null;

    // PDF (uploaded directly, or converted from an Office/text document):
    // nothing to crop. Let the user tick the pages to process on a visual
    // preview before spending tokens on the whole document (Markus,
    // 2026-07-16: pick the pages instead of typing a page number).
    if (!mounted) return;
    final selected = await showDialog<List<int>?>(
      context: context,
      barrierDismissible: false,
      builder:
          (_) =>
              PdfPageSelectorDialog(file: file, convertedFrom: convertedFrom),
    );
    if (selected == null || selected.isEmpty) return; // cancelled
    // Clear the previous document's result here, not just inside
    // _processImage: if the WIU balance check blocks that call, the old
    // text was otherwise left on screen next to the newly loaded document
    // (Markus, 2026-07-24: after loading a new file "you need to delete
    // the lower panel").
    setState(() {
      _imageFile = file;
      _croppedImageFile = null;
      _pdfPageSpec = _pagesToSpec(selected);
      _convertedFrom = convertedFrom;
      _resultText = '';
      _translateResultCache = null;
      _interpretResultCache = null;
    });
    await _processImage(imageFile: file);
  }

  /// Converts an Office/text file to PDF via [DocumentConversionService],
  /// showing the same status text convention as [_processImage]. Returns
  /// null (having already shown [conversionFailedTitle]) on any failure.
  Future<File?> _convertOfficeDocument(File file) async {
    // The loader shows only while _isProcessing is on; without it the page
    // stayed blank for the whole conversion (user test, 2026-10-29).
    setState(() {
      _isProcessing = true;
      _statusText = AppLocalizations.of(context)!.convertingDocument;
    });
    try {
      return await _conversionService.convertToPdf(file);
    } catch (e) {
      debugPrint('Document conversion failed: $e');
      if (mounted) {
        final loc = AppLocalizations.of(context)!;
        showDialog(
          context: context,
          builder:
              (_) => AlertDialog(
                title: Text(loc.conversionFailedTitle),
                content: Text(loc.conversionFailedBody),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(loc.ok),
                  ),
                ],
              ),
        );
      }
      return null;
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _statusText = '';
        });
      }
    }
  }

  /// Turns a sorted list of page numbers into a compact spec for the Gemini
  /// prompt, collapsing runs into ranges: [1,2,3,5] -> "1-3,5".
  /// The page numbers in a spec from [_pagesToSpec]: "1-3,5" -> {1,2,3,5}.
  Set<int> _specToPages(String? spec) {
    final pages = <int>{};
    for (final part in (spec ?? '').split(',')) {
      final ends = part.split('-').map((e) => int.tryParse(e.trim())).toList();
      if (ends.isEmpty || ends.any((e) => e == null)) continue;
      final first = ends.first!, last = ends.last!;
      for (var p = first; p <= last; p++) {
        pages.add(p);
      }
    }
    return pages;
  }

  /// Reopens the page picker for the PDF that is already loaded, with the
  /// pages translated last time ticked, so other pages can be translated
  /// without loading the file again (Markus, 2026-10-25). The same pages
  /// with a result on screen change nothing; cancel changes nothing.
  Future<void> _reselectPdfPages() async {
    final file = _imageFile;
    if (file == null || !_isPdf || _isProcessing) return;
    final selected = await showDialog<List<int>?>(
      context: context,
      barrierDismissible: false,
      builder:
          (_) => PdfPageSelectorDialog(
            file: file,
            initialSelection: _specToPages(_pdfPageSpec),
            convertedFrom: _convertedFrom,
          ),
    );
    if (!mounted || selected == null || selected.isEmpty) return;
    final spec = _pagesToSpec(selected);
    if (spec == _pdfPageSpec && _resultText.isNotEmpty) return;
    setState(() {
      _pdfPageSpec = spec;
      _resultText = '';
      _translateResultCache = null;
      _interpretResultCache = null;
    });
    await _processImage(imageFile: file);
  }

  String _pagesToSpec(List<int> pages) {
    final parts = <String>[];
    var start = pages.first;
    var prev = pages.first;
    for (final p in pages.skip(1)) {
      if (p == prev + 1) {
        prev = p;
        continue;
      }
      parts.add(start == prev ? '$start' : '$start-$prev');
      start = prev = p;
    }
    parts.add(start == prev ? '$start' : '$start-$prev');
    return parts.join(',');
  }

  Future<void> _loadImageWithCropper(File file) async {
    if (!mounted) return;
    final cropped = await Navigator.push<File?>(
      context,
      MaterialPageRoute(builder: (_) => ImageCropperPage(imageFile: file)),
    );

    setState(() {
      _imageFile = file;
      _croppedImageFile = cropped;
      _pdfPageSpec = null; // images have no page selection
      _convertedFrom = null;
      _resultText = ''; // clear the previous document's result immediately
      _translateResultCache = null;
      _interpretResultCache = null;
    });

    await _processImage(imageFile: cropped ?? file);
  }

  bool _laActive = false;

  @override
  Widget build(BuildContext context) {
    _updateHasHungarianText();
    final double boxW =
        MediaQuery.of(context).size.width.clamp(0, 486).toDouble() - 32;
    final double switcherW =
        (MediaQuery.of(context).size.width * 0.85).clamp(0, 350).toDouble();
    const double switcherH = 55;
    const double flagSize = 50;
    const double switchSize = 50;
    final screenWidth = MediaQuery.of(context).size.width;
    final double iconSize = (screenWidth * 0.085).clamp(24.0, 48.0);
    return Container(
      color: Colors.white,
      // No top or bottom padding of its own: the global body/nav-bar gaps
      // (main.dart) already provide both. A local top: 30 here stacked onto
      // the global 30 and made this the most top-heavy page in the app
      // (spacing audit, 2026-07-13). Left/right stay on the 16 grid.
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          // ─── Top & Bottom panels separated by draggable divider ───
          Expanded(
            child: LayoutBuilder(
              builder: (ctx, constraints) {
                const double minPanel = 80.0;

                final totalH = constraints.maxHeight;
                final usable = (totalH - _dividerH).clamp(
                  minPanel * 2,
                  totalH - _dividerH,
                );

                final topH = (_splitRatio * usable).clamp(
                  minPanel,
                  usable - minPanel,
                );
                final bottomH = usable - topH;

                return Column(
                  children: [
                    // ─── Top panel ──────────────────────────────
                    Center(
                      child: SizedBox(
                        width: boxW,
                        height: topH,
                        child: Stack(
                          children: [
                            // White rounded box with image or placeholder
                            Positioned.fill(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  border: Border.all(
                                    color: Colors.black,
                                    width: 2,
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child:
                                    _isDocumentFile
                                        // A PDF or text file has no bitmap to
                                        // show, so display the filename
                                        // instead of failing an Image.file
                                        // decode.
                                        // Tapping a PDF reopens the page
                                        // picker for the same file (Markus,
                                        // 2026-10-25).
                                        ? GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap:
                                              _isPdf ? _reselectPdfPages : null,
                                          child: Center(
                                            child: Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                Image.asset(
                                                  _documentIcon,
                                                  width: 72,
                                                  height: 72,
                                                ),
                                                const SizedBox(height: 10),
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 16,
                                                      ),
                                                  child: Text(
                                                    _documentName,
                                                    textAlign: TextAlign.center,
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style:
                                                        GoogleFonts.robotoCondensed(
                                                          fontSize: 16,
                                                          fontWeight:
                                                              FontWeight.w500,
                                                        ),
                                                  ),
                                                ),
                                                if (_isPdf &&
                                                    _pdfPageSpec != null) ...[
                                                  const SizedBox(height: 4),
                                                  Text(
                                                    AppLocalizations.of(
                                                      context,
                                                    )!.pdfPagesLabel(
                                                      _specToPages(
                                                        _pdfPageSpec,
                                                      ).length,
                                                      _pdfPageSpec!,
                                                    ),
                                                    style:
                                                        GoogleFonts.robotoCondensed(
                                                          fontSize: 16,
                                                          color: navGreen,
                                                        ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        )
                                        : (_croppedImageFile ?? _imageFile) !=
                                            null
                                        ? ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          child: LayoutBuilder(
                                            builder: (context, constraints) {
                                              return InteractiveViewer(
                                                panEnabled: true,
                                                boundaryMargin:
                                                    const EdgeInsets.all(100),
                                                clipBehavior: Clip.none,
                                                minScale: 0.5,
                                                maxScale: 5.0,
                                                constrained: true,
                                                child: SizedBox(
                                                  width: constraints.maxWidth,
                                                  height: constraints.maxHeight,
                                                  child: Image.file(
                                                    _croppedImageFile ??
                                                        _imageFile!,
                                                    fit:
                                                        BoxFit
                                                            .contain, // this ensures it’s zoomed out by default
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                        )
                                        : /* ... your placeholder content here ... */ Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            // Camera and file/PDF side by
                                            // side, so loading a PDF is a
                                            // visible option and not only a
                                            // text link (Markus, 2026-07-15).
                                            // Icons + wording supplied by
                                            // Markus, 2026-07-24: photo icon
                                            // + line 1 open the camera, PDF
                                            // icon + line 3 open the file
                                            // dialog.
                                            // Markus, 2026-10-09 ("reduce the
                                            // size of the hint", mockup):
                                            // icons, text and gaps all scaled
                                            // to about 75% (72/26 -> 54/20).
                                            Row(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                GestureDetector(
                                                  onTap: _takePhoto,
                                                  child: Image.asset(
                                                    'assets/png24/black/b_photo.png',
                                                    width: 54,
                                                    height: 54,
                                                  ),
                                                ),
                                                const SizedBox(width: 21),
                                                GestureDetector(
                                                  onTap: _showLoadSourceSheet,
                                                  child: Image.asset(
                                                    'assets/png24/black/b_document.png',
                                                    width: 54,
                                                    height: 54,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            // Markus, 2026-07-24: "Bit more
                                            // space between icons and text"
                                            // (was 8); scaled with the rest
                                            // below (was 16).
                                            const SizedBox(height: 12),
                                            Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 2.0,
                                                  ),
                                              child: Column(
                                                children: [
                                                  GestureDetector(
                                                    onTap: _takePhoto,
                                                    child: Text(
                                                      AppLocalizations.of(
                                                        context,
                                                      )!.uploadAreaTakePhoto,
                                                      style:
                                                          GoogleFonts.robotoCondensed(
                                                            fontSize: 20,
                                                            color: Colors.black,
                                                            fontWeight:
                                                                FontWeight.bold,
                                                          ),
                                                      textAlign:
                                                          TextAlign.center,
                                                    ),
                                                  ),
                                                  Text(
                                                    AppLocalizations.of(
                                                      context,
                                                    )!.uploadAreaOr,
                                                    style:
                                                        GoogleFonts.robotoCondensed(
                                                          fontSize: 20,
                                                          color: Colors.black,
                                                        ),
                                                  ),
                                                  GestureDetector(
                                                    onTap: _showLoadSourceSheet,
                                                    child: Text(
                                                      AppLocalizations.of(
                                                        context,
                                                      )!.uploadAreaUploadFile,
                                                      style:
                                                          GoogleFonts.robotoCondensed(
                                                            fontSize: 20,
                                                            color: Colors.black,
                                                            fontWeight:
                                                                FontWeight.bold,
                                                          ),
                                                      textAlign:
                                                          TextAlign.center,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                              ),
                            ),
                            // Trash (discard) + camera (retake) at bottom
                            // left when there's an image, replacing the old
                            // single close(X) button.
                            if ((_croppedImageFile ?? _imageFile) != null)
                              Positioned(
                                bottom: 8,
                                left: 8,
                                child: Row(
                                  children: [
                                    GestureDetector(
                                      onTap: () async {
                                        final prefs =
                                            await SharedPreferences.getInstance();
                                        await prefs.remove('lastImagePath');
                                        await prefs.remove('lastResultText');

                                        setState(() {
                                          _imageFile = null;
                                          _croppedImageFile = null;
                                          _pdfPageSpec = null;
                                          _resultText = '';
                                          _translateResultCache = null;
                                          _interpretResultCache = null;
                                          _isProcessing = false;
                                          _laActive = false;
                                          _interpretMode = false;
                                          _splitRatio = 0.5;
                                        });
                                      },
                                      child: Image.asset(
                                        'assets/png24/black/b_garbage.png',
                                        width: iconSize,
                                        height: iconSize,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    GestureDetector(
                                      onTap: _takePhoto,
                                      child: Image.asset(
                                        'assets/png24/black/b_photo.png',
                                        width: iconSize,
                                        height: iconSize,
                                      ),
                                    ),
                                    // Load a file/PDF. Without this the only
                                    // way in was the "load up from" text link
                                    // on the empty placeholder, so once a
                                    // photo was loaded there was no way to
                                    // reach it (Markus, 2026-07-15: "I can't
                                    // find where I can upload a PDF").
                                    const SizedBox(width: 12),
                                    GestureDetector(
                                      onTap: _showLoadSourceSheet,
                                      child: Image.asset(
                                        // The plain document icon: it opens
                                        // images and Office files too, not
                                        // only PDFs (Markus, 2026-10-29: "the
                                        // PDF symbol there makes no sense").
                                        'assets/png24/black/b_document.png',
                                        width: iconSize,
                                        height: iconSize,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    // ─── Draggable divider ────────────────────
                    GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onPanUpdate:
                          (d) => setState(() {
                            // Compute the *current* top from your state-backed _splitRatio:
                            final currentTop = _splitRatio * usable;
                            final newTop = (currentTop + d.delta.dy).clamp(
                              minPanel,
                              usable - minPanel,
                            );
                            _splitRatio = newTop / usable;
                          }),

                      child: Container(
                        width: boxW,
                        height: _dividerH,
                        color: Colors.transparent,
                        child: Center(
                          child: Container(
                            width: boxW * 0.5,
                            height: 4,
                            color: Colors.black26,
                          ),
                        ),
                      ),
                    ),

                    // ─── Bottom panel with auto-sized AI response ───
                    SizedBox(
                      width: boxW,
                      height: bottomH,
                      child: LayoutBuilder(
                        builder: (ctx2, panelConstraints) {
                          const iconRowH = 48.0;

                          // ...rest of your bottom panel widget...
                          // (keep as in your code, passing chosenSize)
                          return Stack(
                            children: [
                              // white background
                              Container(
                                decoration: BoxDecoration(
                                  border: Border.all(
                                    color: Colors.black,
                                    width: 2,
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                  image: DecorationImage(
                                    image: AssetImage(
                                      'assets/images/bg-bright.jpg',
                                    ),
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              ),
                              // ... keep your other bottom panel widgets ...
                              // just make sure you use chosenSize in the HTML/Text!
                              if (_isProcessing)
                                Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Image.asset(
                                        'assets/images/loader.gif',
                                        width: 100,
                                        height: 100,
                                      ),
                                      if (_statusText.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 8,
                                          ),
                                          child: Text(
                                            _statusText,
                                            style: GoogleFonts.robotoCondensed(
                                              fontSize: 16,
                                              color: navRed,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                )
                              else
                                Positioned(
                                  top: 16,
                                  left: 16,
                                  right: 16,
                                  bottom: iconRowH + 8,
                                  child: Listener(
                                    onPointerDown: _onResultPointerDown,
                                    onPointerMove: _onResultPointerMove,
                                    onPointerUp: _onResultPointerUp,
                                    onPointerCancel: _onResultPointerUp,
                                    child: Scrollbar(
                                      controller: _scrollController,
                                      thumbVisibility: true,
                                      child: SingleChildScrollView(
                                        controller: _scrollController,
                                        child: _resultBody(
                                          panelConstraints.maxHeight,
                                          _zoomLevel,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),

                              // icon row (copy/share/zoom/etc)
                              Positioned(
                                bottom: 8,
                                left: 16,
                                child: Row(
                                  children: [
                                    GestureDetector(
                                      onTap: () {
                                        final textToCopy =
                                            _resultText.isNotEmpty
                                                ? _copyableText()
                                                : _placeholderText;
                                        Clipboard.setData(
                                          ClipboardData(text: textToCopy),
                                        );
                                        showCopiedToast(
                                          context,
                                          AppLocalizations.of(
                                            context,
                                          )!.copiedToClipboard,
                                        );
                                      },
                                      child: Image.asset(
                                        'assets/png24/black/b_copy.png',
                                        width: iconSize,
                                        height: iconSize,
                                      ),
                                    ),
                                    // SizedBox(width: iconSize * 0.5),
                                    // Image.asset(
                                    //   'assets/images/share.png',
                                    //   width: iconSize,
                                    //   height: iconSize,
                                    // ),
                                    // SizedBox(width: iconSize * 0.5),
                                    // Image.asset(
                                    //   'assets/images/zoom.png',
                                    //   width: iconSize,
                                    //   height: iconSize,
                                    // ),
                                    // SizedBox(width: iconSize * 0.5),
                                    // Icon(Icons.volume_up, size: iconSize),
                                    SizedBox(width: iconSize * 0.5),
                                    // Share
                                    GestureDetector(
                                      onTap: () {
                                        if (_resultText.isNotEmpty) {
                                          SharePlus.instance.share(
                                            ShareParams(text: _copyableText()),
                                          );
                                        }
                                      },
                                      child: Image.asset(
                                        'assets/png24/black/b_share.png',
                                        width: iconSize,
                                        height: iconSize,
                                      ),
                                    ),
                                    SizedBox(width: iconSize * 0.5),
                                    // Fullscreen: an upright reader with the
                                    // result laid out as in the panel. The
                                    // landscape zoom view of the
                                    // conversation cards ran a whole
                                    // document together sideways
                                    // (2026-10-25).
                                    GestureDetector(
                                      onTap: () {
                                        if (_resultText.isEmpty) return;
                                        showDialog(
                                          context: context,
                                          builder:
                                              (_) => DocumentReader(
                                                builder:
                                                    (zoom, height) =>
                                                        _resultBody(
                                                          height,
                                                          zoom,
                                                        ),
                                              ),
                                        );
                                      },
                                      child: Image.asset(
                                        'assets/png24/black/b_fullscreen.png',
                                        width: iconSize,
                                        height: iconSize,
                                      ),
                                    ),

                                    SizedBox(width: iconSize * 0.5),
                                    GestureDetector(
                                      onTap: () {
                                        final cached =
                                            !_interpretMode
                                                ? _interpretResultCache
                                                : _translateResultCache;
                                        setState(() {
                                          _interpretMode = !_interpretMode;
                                          if (cached != null) {
                                            _resultText = cached;
                                          } else if (_imageFile != null) {
                                            _processImage(
                                              imageFile: _imageFile!,
                                            );
                                          }
                                        });
                                      },
                                      // Distinct glyph per mode: the asset for
                                      // explanation mode (b_explain_image.png)
                                      // was supplied but never wired up, so
                                      // the button showed the translate icon
                                      // even while explaining. No background
                                      // highlight, the glyph itself is the
                                      // only signal now (Markus, 2026-07-25:
                                      // "nearly correct. But NO grey
                                      // background behind explain button").
                                      child: Container(
                                        padding: EdgeInsets.all(
                                          iconSize * 0.12,
                                        ),
                                        child: Image.asset(
                                          _interpretMode
                                              ? 'assets/png24/black/b_explain_image.png'
                                              : 'assets/png24/black/b_translate.png',
                                          width: iconSize,
                                          height: iconSize,
                                        ),
                                      ),
                                    ),
                                    SizedBox(width: iconSize * 0.5),
                                    // Right beside the mode button: the
                                    // ask-question icon only in explanation
                                    // mode, the one/both-language toggle only
                                    // in translate mode — mutually exclusive,
                                    // so the slot is never empty (Markus,
                                    // 2026-07-25: "This question icon must
                                    // only be shown, when explanation mode is
                                    // active").
                                    _interpretMode
                                        ? GestureDetector(
                                          onTap: _askQuestion,
                                          child: Image.asset(
                                            'assets/png24/black/b_ask_question.png',
                                            width: iconSize,
                                            height: iconSize,
                                          ),
                                        )
                                        : GestureDetector(
                                          onTap: () {
                                            setState(() {
                                              _laActive = !_laActive;
                                            });
                                          },
                                          child: Image.asset(
                                            _laActive
                                                ? 'assets/png24/black/b_one_language.png'
                                                : 'assets/png24/black/b_both_languages.png',
                                            width: iconSize,
                                            height: iconSize,
                                          ),
                                        ),
                                    SizedBox(width: iconSize * 0.5),
                                    // Speaker — read the translated result
                                    // aloud. Last icon in the row.
                                    GestureDetector(
                                      onTap:
                                          _isPreparingSpeech
                                              ? null
                                              : _isSpeaking
                                              ? _stopResultSpeech
                                              : _speakResult,
                                      child:
                                          _isPreparingSpeech
                                              ? GifLoader(size: iconSize)
                                              : Image.asset(
                                                _isSpeaking
                                                    ? 'assets/png24/black/b_pause.png'
                                                    : 'assets/png24/black/b_speaker.png',
                                                width: iconSize,
                                                height: iconSize,
                                              ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),

          // Was 33 (two flag stripes), then 16 (md) — still read as too
          // much combined with the nav-bar's own gap below the switcher
          // (Markus, 2026-07-14, after testing +39). Down to sm.
          const SizedBox(height: Spacing.sm),

          // ─── Language switcher (BOTTOM, just like Document page) ──────────
          SizedBox(
            width: switcherW,
            height: switcherH,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Right (input language, flag at bottom right, tap cycles)
                GestureDetector(
                  onTap: () async {
                    // If the last analysis showed the document has no text in
                    // the new source language, say so right away instead of
                    // paying to read it again (Markus, 2026-10-09).
                    final candidate = _next(_rightLang, _leftLang);
                    final source =
                        _imageFile == null
                            ? candidate
                            : await _checkKnownSource(candidate);
                    if (source == null || !mounted) return;
                    // Suggestion was the current source: nothing to redo.
                    if (source == _rightLang) return;
                    setState(() {
                      _applySource(source);

                      // clear old output
                      _resultText = '';
                      _translateResultCache = null;
                      _interpretResultCache = null;
                      _isProcessing = false;
                      _laActive = false;
                      _zoomLevel = 1.0;
                    });
                    if (_imageFile != null) {
                      _processImage(imageFile: _imageFile!);
                    }
                  },
                  child: Row(
                    children: [
                      _languageLabel(_rightLang),
                      const SizedBox(width: 8),
                      Image.asset(
                        _flagPaths[_rightLang]!,
                        width: flagSize,
                        height: flagSize,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 25),
                // Swap button
                GestureDetector(
                  onTap: () async {
                    // Same free check as the source flag: after a swap the
                    // old target becomes the source.
                    if (_imageFile != null) {
                      final source = await _checkKnownSource(_leftLang);
                      if (source == null || !mounted) return;
                      if (source != _leftLang) {
                        // Took the suggestion instead of swapping.
                        if (source == _rightLang) return;
                        setState(() {
                          _applySource(source);
                          _resultText = '';
                          _translateResultCache = null;
                          _interpretResultCache = null;
                          _isProcessing = false;
                          _laActive = false;
                          _zoomLevel = 1.0;
                        });
                        _processImage(imageFile: _imageFile!);
                        return;
                      }
                    }
                    setState(() {
                      // swap
                      final tmp = _leftLang;
                      _leftLang = _rightLang;
                      _rightLang = tmp;

                      // clear old output
                      _resultText = '';
                      _translateResultCache = null;
                      _interpretResultCache = null;
                      _isProcessing = false;
                      _laActive = false;
                      _zoomLevel = 1.0;
                    });

                    // re-run if we have an image
                    if (_imageFile != null) {
                      _processImage(imageFile: _imageFile!);
                    }
                  },
                  child: Image.asset(
                    'assets/png24/black/b_change_flat.png',
                    width: switchSize,
                  ),
                ),
                const SizedBox(width: 25),
                // Left (output language, flag at top left, tap cycles)
                GestureDetector(
                  onTap: () async {
                    // Only the target changes, so the text already read from
                    // the image can be re-translated without re-reading it.
                    final previousResult =
                        _interpretMode ? null : _translateResultCache;
                    setState(() {
                      _leftLang = _next(_leftLang, _rightLang);

                      // clear old output
                      _resultText = '';
                      _translateResultCache = null;
                      _interpretResultCache = null;
                      _isProcessing = false;
                      _laActive = false;
                      _zoomLevel = 1.0;
                    });
                    if (_imageFile != null &&
                        !await _retranslateExtractedText(previousResult)) {
                      _processImage(imageFile: _imageFile!);
                    }
                  },

                  child: Row(
                    children: [
                      Image.asset(
                        _flagPaths[_leftLang]!,
                        width: flagSize,
                        height: flagSize,
                      ),
                      const SizedBox(width: 8),
                      _languageLabel(_leftLang),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
