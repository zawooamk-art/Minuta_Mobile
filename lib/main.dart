import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'api_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
  ));
  runApp(const MinutaApp());
}

class MinutaColors {
  static const bg = Color(0xFFF6F8FC);
  static const surface = Color(0xFFFFFFFF);
  static const navy = Color(0xFF0B1120);
  static const navySoft = Color(0xFF1E1B4B);
  static const indigo = Color(0xFF4F46E5);
  static const indigoSoft = Color(0xFFEEF2FF);
  static const cyan = Color(0xFF22D3EE);
  static const emerald = Color(0xFF059669);
  static const emeraldSoft = Color(0xFFECFDF5);
  static const coral = Color(0xFFF43F5E);
  static const textPrimary = Color(0xFF0F172A);
  static const textSecondary = Color(0xFF64748B);
  static const border = Color(0xFFE2E8F0);
}

TextStyle brandText({
  double size = 14,
  FontWeight weight = FontWeight.w500,
  Color color = MinutaColors.textPrimary,
  double? height,
  double? letterSpacing,
  bool tabular = false,
}) {
  return GoogleFonts.plusJakartaSans(
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: height,
    letterSpacing: letterSpacing,
    fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
  ).copyWith(
    fontFamilyFallback: [
      GoogleFonts.notoSansMyanmar().fontFamily ?? 'NotoSansMyanmar',
    ],
  );
}

TextStyle myanmarBody({
  double size = 14,
  FontWeight weight = FontWeight.w400,
  Color color = MinutaColors.textPrimary,
  double height = 1.72,
}) {
  return GoogleFonts.notoSansMyanmar(
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: height,
  );
}

class MinutaApp extends StatelessWidget {
  const MinutaApp({super.key});

  @override
  Widget build(BuildContext context) {
    final baseTheme = ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: MinutaColors.bg,
      colorScheme: ColorScheme.fromSeed(
        seedColor: MinutaColors.indigo,
        surface: MinutaColors.surface,
      ),
    );
    return MaterialApp(
      title: 'Minuta',
      debugShowCheckedModeBanner: false,
      theme: baseTheme.copyWith(
        textTheme: GoogleFonts.plusJakartaSansTextTheme(baseTheme.textTheme),
        appBarTheme: const AppBarTheme(
          backgroundColor: MinutaColors.bg,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with SingleTickerProviderStateMixin {
  final AudioRecorder _recorder = AudioRecorder();
  late final AnimationController _waveCtrl;

  bool _isMy = false;
  List<Map<String, dynamic>> _history = [];
  String _backendUrl = 'https://minuta-mobile-backend.onrender.com';
  String _passcode = '';
  String _apiKey = '';

  String _mode = 'meeting'; // meeting | lecture | summary
  String _outputLang = 'bilingual'; // bilingual | my | en

  bool _isRecording = false;
  int _recordSec = 0;
  Timer? _recordTimer;
  File? _selectedFile;
  int _selectedFileBytes = 0;
  String? _selectedUrl;

  bool _isProcessing = false;
  String _statusText = '';
  String _statusSub = '';

  String _resultTitle = '';
  Map<String, dynamic>? _resultOutput;
  List<Map<String, dynamic>> _transcript = [];
  int _resultDurationSec = 0;

  String tr(String en, String my) => _isMy ? my : en;

  @override
  void initState() {
    super.initState();
    _waveCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat();
    _loadPrefs();
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    _waveCtrl.dispose();
    _recorder.dispose();
    super.dispose();
  }

  String _cleanUrl(String raw) {
    final s = raw.trim();
    final md = RegExp(r'^\[[^\]]+\]\((https?://[^)]+)\)$').firstMatch(s);
    if (md != null) return md.group(1)!.trim();
    return s;
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _backendUrl = _cleanUrl(p.getString('backend_url') ?? _backendUrl);
      _passcode = p.getString('passcode') ?? '';
      _apiKey = p.getString('api_key') ?? '';
      _isMy = p.getBool('ui_is_my') ?? false;
      final rawHist = p.getString('saved_notes_v1');
      if (rawHist != null && rawHist.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawHist) as List;
          _history = decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        } catch (_) {
          _history = [];
        }
      }
    });
    _checkForUpdates(silent: true);
  }

  Future<void> _saveToHistory({
    required String mode,
    required String title,
    required String durationText,
    required Map<String, dynamic> output,
    required List<Map<String, dynamic>> transcript,
  }) async {
    final entry = <String, dynamic>{
      'id': DateTime.now().millisecondsSinceEpoch.toString(),
      'createdAt': DateTime.now().toIso8601String(),
      'mode': mode,
      'title': title,
      'durationText': durationText,
      'output': output,
      'transcript': transcript,
    };
    setState(() {
      _history.insert(0, entry);
      if (_history.length > 50) _history = _history.sublist(0, 50);
    });
    final p = await SharedPreferences.getInstance();
    await p.setString('saved_notes_v1', jsonEncode(_history));
  }

  Future<void> _deleteHistoryAt(int index) async {
    setState(() => _history.removeAt(index));
    final p = await SharedPreferences.getInstance();
    await p.setString('saved_notes_v1', jsonEncode(_history));
  }

  void _openHistory() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => HistoryScreen(
          isMy: _isMy,
          history: _history,
          onDelete: _deleteHistoryAt,
        ),
      ),
    );
  }

  Future<void> _toggleUiLang() async {
    setState(() => _isMy = !_isMy);
    final p = await SharedPreferences.getInstance();
    await p.setBool('ui_is_my', _isMy);
  }

  String _fmtTime(int sec) {
    final h = (sec ~/ 3600).toString().padLeft(2, '0');
    final m = ((sec % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  String _fmtSize(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _toggleRecord() async {
    if (_isRecording) {
      final path = await _recorder.stop();
      _recordTimer?.cancel();
      File? saved;
      int size = 0;
      if (path != null) {
        saved = File(path);
        if (await saved.exists()) size = await saved.length();
      }
      setState(() {
        _isRecording = false;
        _selectedFile = saved;
        _selectedFileBytes = size;
        _selectedUrl = null;
      });
      return;
    }

    if (!await _recorder.hasPermission()) {
      _showSnack(tr('Microphone permission denied.', 'မိုက်ခရိုဖုန်း ခွင့်ပြုချက် မရပါ။'));
      return;
    }
    final dir = await getApplicationDocumentsDirectory();
    final path = '${dir.path}/minuta_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 16000),
      path: path,
    );
    _recordSec = 0;
    _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _recordSec++);
    });
    setState(() {
      _isRecording = true;
      _selectedFile = null;
      _selectedFileBytes = 0;
    });
  }

  Future<void> _pickAudio() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.audio);
    if (res != null && res.files.single.path != null) {
      final f = File(res.files.single.path!);
      final sz = await f.exists() ? await f.length() : 0;
      setState(() {
        _selectedFile = f;
        _selectedFileBytes = sz;
        _selectedUrl = null;
      });
    }
  }

  String _friendlyError(Object e) {
    final msg = e.toString().replaceFirst('Exception: ', '');
    final lower = msg.toLowerCase();
    if (lower.contains('errno = 103') || lower.contains('connection abort') || lower.contains('broken pipe')) {
      return tr(
        'Connection interrupted (keep screen on while uploading and check 4G/VPN).',
        'Upload လုပ်နေစဉ် အင်တာနက် ပြတ်တောက်သွားပါသည်။ Screen မပိတ်ဘဲ 4G/VPN စစ်ပြီး ပြန်စမ်းပါ။',
      );
    }
    if (lower.contains('socketexception') || lower.contains('failed host lookup') || lower.contains('network is unreachable')) {
      return tr(
        'Network error. Please check your internet connection and try again.',
        'အင်တာနက် ချိတ်ဆက်မှု မရပါ။ လိုင်းစစ်ပြီး ပြန်စမ်းပါ။',
      );
    }
    if (lower.contains('timeout') || lower.contains('timed out')) {
      return tr(
        'Request timed out. For slow internet, try a smaller audio file or check VPN.',
        'အချိန်ကျော်သွားပါသည်။ လိုင်းနှေးနေလျှင် ဖိုင်အသေးဖြင့် စမ်းပါ သို့မဟုတ် VPN စစ်ပါ။',
      );
    }
    return msg;
  }

  Future<void> _promptForUrl() async {
    final controller = TextEditingController(text: _selectedUrl ?? '');
    String? errorText;
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            16,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: MinutaColors.border,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Icon(Icons.link_rounded, color: MinutaColors.indigo, size: 22),
                  const SizedBox(width: 8),
                  Text(
                    tr('Paste Video / Audio Link', 'Social Media / Audio Link ထည့်ပါ'),
                    style: brandText(size: 16, weight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                tr(
                  'YouTube, TikTok, Facebook or public audio links. If a platform blocks download, import the .mp4/.m4a file instead.',
                  'YouTube, TikTok, Facebook သို့မဟုတ် public audio link ထည့်ပါ။ Platform က block ထားရင် .mp4/.m4a ဖိုင်ကို Import တင်ပါ။',
                ),
                style: brandText(size: 11.5, color: MinutaColors.textSecondary, height: 1.4),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  hintText: 'https://...',
                  errorText: errorText,
                  filled: true,
                  fillColor: MinutaColors.bg,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: MinutaColors.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: MinutaColors.border),
                  ),
                  suffixIcon: IconButton(
                    tooltip: tr('Paste', 'Paste လုပ်မည်'),
                    icon: const Icon(Icons.content_paste_rounded, color: MinutaColors.indigo),
                    onPressed: () async {
                      final data = await Clipboard.getData(Clipboard.kTextPlain);
                      if (data?.text != null && data!.text!.trim().isNotEmpty) {
                        controller.text = data.text!.trim();
                        setSheet(() => errorText = null);
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () {
                    final v = controller.text.trim();
                    if (!v.startsWith('http://') && !v.startsWith('https://')) {
                      setSheet(() => errorText = tr('Enter a valid http:// or https:// URL', 'http:// သို့မဟုတ် https:// ပါတဲ့ link ထည့်ပါ'));
                      return;
                    }
                    Navigator.of(ctx).pop(v);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: MinutaColors.indigo,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  child: Text(
                    tr('Use This Link', 'ဒီ Link သုံးမည်'),
                    style: brandText(size: 14, weight: FontWeight.w700, color: Colors.white),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    controller.dispose();
    if (picked != null && picked.isNotEmpty) {
      setState(() {
        _selectedUrl = picked;
        _selectedFile = null;
        _selectedFileBytes = 0;
      });
    }
  }

  Future<String> _createUrlJob(String url) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (_passcode.trim().isNotEmpty) 'X-Passcode': _passcode.trim(),
      if (_apiKey.trim().isNotEmpty) 'X-Gemini-Key': _apiKey.trim(),
    };
    final resp = await http
        .post(
          Uri.parse('${_cleanUrl(_backendUrl)}/api/jobs/from-url'),
          headers: headers,
          body: jsonEncode({
            'url': url,
            'mode': _mode,
            'language': _outputLang,
          }),
        )
        .timeout(const Duration(seconds: 30));
    if (resp.statusCode >= 400) {
      String detail = 'URL import failed (${resp.statusCode})';
      try {
        final j = jsonDecode(resp.body);
        if (j is Map && j['detail'] != null) detail = j['detail'].toString();
      } catch (_) {}
      throw Exception(detail);
    }
    final data = jsonDecode(resp.body);
    return (data['job_id'] ?? '').toString();
  }

  Future<void> _processAudio() async {
    if (_selectedFile == null && (_selectedUrl == null || _selectedUrl!.isEmpty)) {
      _showSnack(tr('Record, pick an audio file, or paste a link first.', 'အသံဖမ်းပါ၊ ဖိုင်ရွေးပါ သို့မဟုတ် link ထည့်ပါ။'));
      return;
    }
    final api = MinutaApiService(
      baseUrl: _backendUrl,
      passcode: _passcode,
      apiKey: _apiKey,
    );
    final isUrlJob = _selectedUrl != null && _selectedUrl!.isNotEmpty;
    setState(() {
      _isProcessing = true;
      _statusText = isUrlJob
          ? tr('Fetching audio from link...', 'Link မှ အသံဖိုင် ဆွဲနေပါသည်...')
          : tr('Uploading audio...', 'အသံဖိုင် ပို့နေပါသည်...');
      _statusSub = tr('Please keep this screen open', 'ခဏစောင့်ပေးပါ');
    });

    try {
      try {
        await WakelockPlus.enable();
      } catch (_) {}
      final jobId = isUrlJob
          ? await _createUrlJob(_selectedUrl!)
          : await api.createJob(
              audioFile: _selectedFile!,
              mode: _mode,
              language: _outputLang,
            );
      var transientRetries = 0;
      while (true) {
        await Future.delayed(const Duration(seconds: 2));
        Map<String, dynamic> job;
        try {
          job = await api.pollJob(jobId);
          transientRetries = 0;
        } catch (pollErr) {
          final low = pollErr.toString().toLowerCase();
          final isTransient = low.contains('socket') ||
              low.contains('clientexception') ||
              low.contains('connection abort') ||
              low.contains('errno = 103') ||
              low.contains('timeout') ||
              low.contains('handshake');
          if (isTransient && transientRetries < 3) {
            transientRetries++;
            setState(() {
              _statusSub = tr(
                'Reconnecting ($transientRetries/3)...',
                'ပြန်ချိတ်နေပါသည် ($transientRetries/3)...',
              );
            });
            await Future.delayed(Duration(seconds: 2 * transientRetries));
            continue;
          }
          rethrow;
        }
        final stage = job['stage'] as String? ?? '';
        if (stage == 'failed' || stage == 'error') {
          throw Exception(job['error'] ?? 'Job failed');
        }
        if (stage == 'downloading') {
          setState(() {
            _statusText = tr('Downloading audio from link...', 'Link မှ အသံဖိုင် ဒေါင်းလုဒ်ဆွဲနေပါသည်...');
            _statusSub = tr('Preparing media for transcription', 'စာသားပြောင်းရန် ပြင်ဆင်နေပါသည်');
          });
        } else if (stage == 'splitting') {
          setState(() {
            _statusText = tr('Preparing audio chunks...', 'အသံဖိုင် အပိုင်းခွဲနေပါသည်...');
            _statusSub = tr('Optimizing for accuracy', 'တိကျမှုအတွက် ပြင်ဆင်နေပါသည်');
          });
        } else if (stage == 'transcribing') {
          final done = job['completed_chunks'] ?? 0;
          final total = job['total_chunks'] ?? '?';
          setState(() {
            _statusText = tr('Transcribing ($done/$total)...', 'စာသားပြောင်းနေပါသည် ($done/$total)...');
            _statusSub = tr('Capturing bilingual speech', 'မြန်မာ-အင်္ဂလိပ် စာသားထုတ်နေပါသည်');
          });
        } else if (stage == 'summarizing') {
          setState(() {
            _statusText = tr('Crafting your notes...', 'မှတ်တမ်း သပ်ရပ်စွာ ထုတ်နေပါသည်...');
            _statusSub = tr('Structuring insights & takeaways', 'အဓိကအချက်များ စီစဉ်နေပါသည်');
          });
        } else if (stage == 'completed') {
          setState(() {
            _resultTitle = (job['title'] ?? 'Minuta Note').toString();
            _resultOutput = Map<String, dynamic>.from(job['output'] ?? {});
            _transcript = List<Map<String, dynamic>>.from(
              (job['transcript'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)),
            );
            _resultDurationSec = (job['duration_sec'] ?? 0) as int;
            _isProcessing = false;
          });
          await _saveToHistory(
            mode: _mode,
            title: _resultTitle,
            durationText: _fmtTime(_resultDurationSec),
            output: _resultOutput!,
            transcript: _transcript,
          );
          if (mounted) {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ResultScreen(
                  isMy: _isMy,
                  mode: _mode,
                  title: _resultTitle,
                  durationText: _fmtTime(_resultDurationSec),
                  output: _resultOutput!,
                  transcript: _transcript,
                ),
              ),
            );
          }
          break;
        }
      }
    } catch (e) {
      setState(() => _isProcessing = false);
      _showSnack(_friendlyError(e));
    } finally {
      try {
        await WakelockPlus.disable();
      } catch (_) {}
    }
  }

  static const String _appVersion = '1.0.4';

  Future<void> _openExternalUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) {
      _showSnack(tr('Invalid link.', 'Link မှားနေပါသည်။'), isError: true);
      return;
    }
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) {
        await Clipboard.setData(ClipboardData(text: rawUrl.trim()));
        _showSnack(tr('Could not open app — link copied!', 'တိုက်ရိုက်ဖွင့်မရပါ — link copy ကူးပေးထားပါသည်'));
      }
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: rawUrl.trim()));
      _showSnack(tr('Could not open app — link copied!', 'တိုက်ရိုက်ဖွင့်မရပါ — link copy ကူးပေးထားပါသည်'));
    }
  }

  bool _isNewerVersion(String latest, String current) {
    List<int> parse(String v) => v
        .trim()
        .replaceAll(RegExp(r'[^0-9.]'), '')
        .split('.')
        .where((e) => e.isNotEmpty)
        .map((e) => int.tryParse(e) ?? 0)
        .toList();
    final l = parse(latest);
    final c = parse(current);
    final n = l.length > c.length ? l.length : c.length;
    for (int i = 0; i < n; i++) {
      final lv = i < l.length ? l[i] : 0;
      final cv = i < c.length ? c[i] : 0;
      if (lv > cv) return true;
      if (lv < cv) return false;
    }
    return false;
  }

  Future<void> _checkForUpdates({bool silent = true}) async {
    final base = _cleanUrl(_backendUrl);
    if (base.isEmpty) {
      if (!silent) {
        _showSnack(tr('Please set Backend URL first.', 'Backend URL အရင်ထည့်ပါ။'), isError: true);
      }
      return;
    }
    try {
      final resp = await http
          .get(Uri.parse('$base/api/app-version'))
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) {
        if (!silent) {
          _showSnack(tr('Could not check updates right now.', 'Update စစ်၍မရသေးပါ။'), isError: true);
        }
        return;
      }
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final latest = (data['latest_version'] ?? _appVersion).toString().trim();
      final minSupported = (data['min_supported_version'] ?? _appVersion).toString().trim();
      final url = (data['download_url'] ?? 'https://github.com/zawooamk-art/Minuta_Mobile/releases/latest').toString().trim();
      final notes = (data['release_notes'] ?? '').toString().trim();
      final force = _isNewerVersion(minSupported, _appVersion);

      if (!_isNewerVersion(latest, _appVersion)) {
        if (!silent && mounted) {
          _showSnack(tr('You are up to date (v$_appVersion)', 'နောက်ဆုံးဗားရှင်း (v$_appVersion) ဖြစ်နေပါပြီ'));
        }
        return;
      }
      if (!mounted) return;
      showDialog(
        context: context,
        barrierDismissible: !force,
        builder: (dCtx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              const Icon(Icons.system_update_rounded, color: MinutaColors.indigo),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('Update Available (v$latest)', 'ဗားရှင်းအသစ် ထွက်ပါပြီ (v$latest)'),
                  style: brandText(size: 16, weight: FontWeight.w700),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  'Current version: v$_appVersion. Tap Download to get the latest APK.',
                  'လက်ရှိဗားရှင်း: v$_appVersion။ ဒေါင်းမည် ကိုနှိပ်ပြီး APK အသစ်ဒေါင်းလုဒ်ဆွဲပါ။',
                ),
                style: brandText(size: 13, color: MinutaColors.textSecondary, height: 1.45),
              ),
              if (notes.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: MinutaColors.indigoSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(notes, style: brandText(size: 12, color: MinutaColors.textPrimary)),
                ),
              ],
            ],
          ),
          actions: [
            if (!force)
              TextButton(
                onPressed: () => Navigator.pop(dCtx),
                child: Text(tr('Later', 'နောက်မှ'), style: brandText(color: MinutaColors.textSecondary)),
              ),
            TextButton(
              onPressed: () => Share.share(url),
              child: Text(tr('Share', 'Share'), style: brandText(color: MinutaColors.indigo, weight: FontWeight.w600)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: MinutaColors.indigo),
              onPressed: () {
                Navigator.pop(dCtx);
                _openExternalUrl(url);
              },
              child: Text(tr('Download', 'ဒေါင်းမည်'), style: brandText(color: Colors.white, weight: FontWeight.w600)),
            ),
          ],
        ),
      );
    } catch (_) {
      if (!silent && mounted) {
        _showSnack(tr('Network error while checking updates.', 'Update စစ်ရာတွင် အင်တာနက် error ရှိပါသည်။'), isError: true);
      }
    }
  }

  Future<void> _openSupportSheet() async {
    String supportUrl = '';
    try {
      final base = _cleanUrl(_backendUrl);
      if (base.isNotEmpty) {
        final resp = await http.get(Uri.parse('$base/api/app-version')).timeout(const Duration(seconds: 6));
        if (resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          supportUrl = (data['support_url'] ?? '').toString().trim();
        }
      }
    } catch (_) {}

    if (!mounted) return;
    final debugInfo = 'Minuta v$_appVersion | Mode: ${_mode.toUpperCase()} | Lang: $_outputLang | Backend: ${_cleanUrl(_backendUrl)}';
    showDialog(
      context: context,
      builder: (dCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.support_agent_rounded, color: MinutaColors.indigo),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                tr('Help & Bug Report', 'အကူအညီနှင့် Bug တင်ပြရန်'),
                style: brandText(size: 16, weight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr(
                'When reporting a bug, please send:\n1. Screenshot\n2. Audio length & mode\n3. Phone model (Wi-Fi / 4G)',
                'Error တင်ပြတဲ့အခါ အောက်က ၃ ခု ပို့ပေးပါ:\n၁။ Screenshot\n၂။ အသံဖိုင်အရှည်နှင့် mode\n၃။ ဖုန်းအမျိုးအစား (Wi-Fi / 4G)',
              ),
              style: brandText(size: 13, color: MinutaColors.textSecondary, height: 1.5),
            ),
            if (supportUrl.isNotEmpty) ...[
              const SizedBox(height: 12),
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () {
                  Navigator.pop(dCtx);
                  _openExternalUrl(supportUrl);
                },
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: MinutaColors.indigoSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.open_in_new_rounded, size: 16, color: MinutaColors.indigo),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr('Tap to join Telegram Group', 'Telegram Group သို့ ဝင်ရန်နှိပ်ပါ'),
                          style: brandText(size: 12.5, color: MinutaColors.indigo, weight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(debugInfo, style: brandText(size: 10.5, color: MinutaColors.textSecondary)),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: debugInfo));
              Navigator.pop(dCtx);
              _showSnack(tr('Debug info copied!', 'Debug info copy ကူးပြီးပါပြီ'));
            },
            child: Text(tr('Copy Info', 'Info ကူးမည်'), style: brandText(color: MinutaColors.indigo, weight: FontWeight.w600)),
          ),
          if (supportUrl.isNotEmpty)
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: MinutaColors.indigo),
              onPressed: () {
                Navigator.pop(dCtx);
                _openExternalUrl(supportUrl);
              },
              icon: const Icon(Icons.send_rounded, size: 16, color: Colors.white),
              label: Text(tr('Open Telegram', 'Telegram ဖွင့်မည်'), style: brandText(color: Colors.white, weight: FontWeight.w600)),
            )
          else
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: MinutaColors.indigo),
              onPressed: () => Navigator.pop(dCtx),
              child: Text(tr('OK', 'အိုကေ'), style: brandText(color: Colors.white, weight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }

  void _openSettings() {
    final urlCtrl = TextEditingController(text: _backendUrl);
    final passCtrl = TextEditingController(text: _passcode);
    final keyCtrl = TextEditingController(text: _apiKey);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + MediaQuery.of(ctx).padding.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              tr('Server & API Settings', 'Server နှင့် API ဆက်တင်များ'),
              style: brandText(size: 18, weight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              tr('Connect to your Minuta cloud server.', 'Minuta cloud server နှင့် ချိတ်ဆက်ပါ။'),
              style: brandText(size: 12, color: MinutaColors.textSecondary),
            ),
            const SizedBox(height: 16),
            _settingsField(urlCtrl, tr('Backend URL', 'Backend URL'), Icons.cloud_outlined),
            const SizedBox(height: 12),
            _settingsField(passCtrl, tr('Access Passcode', 'Access Passcode'), Icons.lock_outline, obscure: true),
            const SizedBox(height: 12),
            _settingsField(keyCtrl, tr('Gemini API Key (Optional)', 'Gemini API Key (Optional)'), Icons.key_outlined, obscure: true),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _checkForUpdates(silent: false),
                    icon: const Icon(Icons.system_update_outlined, size: 17, color: MinutaColors.indigo),
                    label: Text(tr('Check Update', 'Update စစ်'), style: brandText(size: 12, weight: FontWeight.w600, color: MinutaColors.indigo)),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      side: const BorderSide(color: MinutaColors.border),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _openSupportSheet,
                    icon: const Icon(Icons.support_agent_outlined, size: 17, color: MinutaColors.indigo),
                    label: Text(tr('Support', 'အကူအညီ'), style: brandText(size: 12, weight: FontWeight.w600, color: MinutaColors.indigo)),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      side: const BorderSide(color: MinutaColors.border),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Center(
              child: Text(
                'Minuta v$_appVersion',
                style: brandText(size: 11, color: MinutaColors.textSecondary),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: const BorderSide(color: MinutaColors.border),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    child: Text(tr('Cancel', 'ပယ်ဖျက်'), style: brandText(weight: FontWeight.w600, color: MinutaColors.textSecondary)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: () async {
                      final cleanedUrl = _cleanUrl(urlCtrl.text);
                      final p = await SharedPreferences.getInstance();
                      await p.setString('backend_url', cleanedUrl);
                      await p.setString('passcode', passCtrl.text.trim());
                      await p.setString('api_key', keyCtrl.text.trim());
                      setState(() {
                        _backendUrl = cleanedUrl;
                        _passcode = passCtrl.text.trim();
                        _apiKey = keyCtrl.text.trim();
                      });
                      if (ctx.mounted) Navigator.pop(ctx);
                      _showSnack(tr('Settings saved', 'သိမ်းဆည်းပြီးပါပြီ'));
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: MinutaColors.indigo,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    child: Text(tr('Save Settings', 'သိမ်းမည်'), style: brandText(weight: FontWeight.w600, color: Colors.white)),
                  ),
                ),
              ],
            ),
          ],
        ),
        ),
      ),
    );
  }

  Widget _settingsField(TextEditingController ctrl, String label, IconData icon, {bool obscure = false}) {
    return TextField(
      controller: ctrl,
      obscureText: obscure,
      style: brandText(size: 13),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: brandText(size: 12, color: MinutaColors.textSecondary),
        prefixIcon: Icon(icon, size: 18, color: MinutaColors.indigo),
        filled: true,
        fillColor: MinutaColors.bg,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: MinutaColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: MinutaColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: MinutaColors.indigo, width: 1.6),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
    );
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: brandText(size: 13, color: Colors.white)),
        behavior: SnackBarBehavior.floating,
        backgroundColor: isError ? MinutaColors.coral : MinutaColors.navy,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  Widget _buildModeTile({
    required String value,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final selected = _mode == value;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _mode = value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(
            color: selected ? MinutaColors.indigoSoft : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? MinutaColors.indigo : MinutaColors.border,
              width: selected ? 1.6 : 1,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: MinutaColors.indigo.withValues(alpha: 0.12),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    )
                  ]
                : null,
          ),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: selected ? MinutaColors.indigo : MinutaColors.bg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  icon,
                  size: 19,
                  color: selected ? Colors.white : MinutaColors.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                title,
                style: brandText(
                  size: 12.5,
                  weight: FontWeight.w700,
                  color: selected ? MinutaColors.indigo : MinutaColors.textPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: brandText(
                  size: 10,
                  color: MinutaColors.textSecondary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWaveform() {
    const barCount = 15;
    return AnimatedBuilder(
      animation: _waveCtrl,
      builder: (_, __) {
        return SizedBox(
          height: 36,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(barCount, (i) {
              final center = (barCount - 1) / 2;
              final dist = (i - center).abs() / center;
              final base = (1.0 - dist * 0.55);
              final amp = _isRecording
                  ? (0.35 + 0.65 * (0.5 + 0.5 * math.sin(_waveCtrl.value * 2 * math.pi + i * 0.7)))
                  : 0.28;
              final h = math.max(6.0, 32.0 * base * amp);
              return Container(
                width: 4,
                height: h,
                margin: const EdgeInsets.symmetric(horizontal: 2.5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(99),
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: _isRecording
                        ? const [Color(0xFF6366F1), MinutaColors.cyan]
                        : [Colors.white.withValues(alpha: 0.18), Colors.white.withValues(alpha: 0.35)],
                  ),
                ),
              );
            }),
          ),
        );
      },
    );
  }

  Widget _buildLangChip(String value, String label) {
    final selected = _outputLang == value;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _outputLang = value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: selected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    )
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: brandText(
              size: 12,
              weight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? MinutaColors.textPrimary : MinutaColors.textSecondary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canGenerate = !_isProcessing && !_isRecording && (_selectedFile != null || _selectedUrl != null);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // Branded Header
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 6),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.asset(
                      'assets/icon/icon.png',
                      width: 34,
                      height: 34,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: MinutaColors.navy,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.graphic_eq, color: MinutaColors.cyan, size: 20),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Minuta', style: brandText(size: 19, weight: FontWeight.w800, letterSpacing: -0.4)),
                      Text(
                        tr('AI Voice Notes', 'AI အသံမှတ်တမ်း'),
                        style: brandText(size: 10.5, weight: FontWeight.w500, color: MinutaColors.textSecondary),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      IconButton(
                        tooltip: tr('Saved Notes', 'သိမ်းထားသော မှတ်တမ်း'),
                        onPressed: _openHistory,
                        icon: const Icon(Icons.history_rounded, color: MinutaColors.textPrimary, size: 22),
                        visualDensity: VisualDensity.compact,
                      ),
                      if (_history.isNotEmpty)
                        Positioned(
                          right: 6,
                          top: 6,
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: MinutaColors.indigo,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 2),
                  GestureDetector(
                    onTap: _toggleUiLang,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(color: MinutaColors.border),
                      ),
                      child: Row(
                        children: [
                          Text(
                            'EN',
                            style: brandText(
                              size: 11,
                              weight: FontWeight.w700,
                              color: !_isMy ? MinutaColors.indigo : MinutaColors.textSecondary,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            child: Text('|', style: brandText(size: 11, color: MinutaColors.border)),
                          ),
                          Text(
                            'မြန်မာ',
                            style: myanmarBody(
                              size: 11,
                              weight: FontWeight.w600,
                              color: _isMy ? MinutaColors.indigo : MinutaColors.textSecondary,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: _openSettings,
                    icon: const Icon(Icons.tune_rounded, color: MinutaColors.textPrimary, size: 21),
                  ),
                ],
              ),
            ),

            // Scrollable Body
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                children: [
                  // Hero Recorder Card
                  Container(
                    padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [MinutaColors.navy, MinutaColors.navySoft],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: MinutaColors.navy.withValues(alpha: 0.25),
                          blurRadius: 24,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        // Status pill
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: _isRecording
                                ? MinutaColors.coral.withValues(alpha: 0.2)
                                : Colors.white.withValues(alpha: 0.09),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: _isRecording ? MinutaColors.coral : MinutaColors.cyan,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _isRecording
                                    ? tr('Recording live', 'အသံဖမ်းနေပါသည်')
                                    : tr('Ready to capture', 'အသံဖမ်းရန် အသင့်'),
                                style: brandText(size: 11, weight: FontWeight.w600, color: Colors.white),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _fmtTime(_recordSec),
                          style: brandText(
                            size: 40,
                            weight: FontWeight.w700,
                            color: Colors.white,
                            letterSpacing: 1.5,
                            tabular: true,
                          ),
                        ),
                        const SizedBox(height: 12),
                        _buildWaveform(),
                        const SizedBox(height: 20),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ElevatedButton.icon(
                              onPressed: _isProcessing ? null : _toggleRecord,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _isRecording ? MinutaColors.coral : MinutaColors.indigo,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              ),
                              icon: Icon(_isRecording ? Icons.stop_rounded : Icons.mic_rounded, size: 19),
                              label: Text(
                                _isRecording ? tr('Stop', 'ရပ်မည်') : tr('Record', 'အသံဖမ်းမည်'),
                                style: brandText(size: 13, weight: FontWeight.w700, color: Colors.white),
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: _isRecording || _isProcessing ? null : _pickAudio,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              ),
                              icon: const Icon(Icons.upload_file_rounded, size: 18),
                              label: Text(
                                tr('Import', 'ဖိုင်ရွေး'),
                                style: brandText(size: 13, weight: FontWeight.w600, color: Colors.white),
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: _isRecording || _isProcessing ? null : _promptForUrl,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              ),
                              icon: const Icon(Icons.link_rounded, size: 18),
                              label: Text(
                                tr('Link', 'Link'),
                                style: brandText(size: 13, weight: FontWeight.w600, color: Colors.white),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Mode Selector
                  Text(
                    tr('OUTPUT MODE', 'ထုတ်ယူမည့် ပုံစံ'),
                    style: brandText(
                      size: 11,
                      weight: FontWeight.w700,
                      color: MinutaColors.textSecondary,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _buildModeTile(
                        value: 'meeting',
                        icon: Icons.groups_rounded,
                        title: tr('Meeting', 'အစည်းအဝေး'),
                        subtitle: tr('Decisions & tasks', 'ဆုံးဖြတ်ချက်များ'),
                      ),
                      const SizedBox(width: 10),
                      _buildModeTile(
                        value: 'lecture',
                        icon: Icons.school_rounded,
                        title: tr('Lecture', 'သင်ခန်းစာ'),
                        subtitle: tr('Concepts & rules', 'သဘောတရားများ'),
                      ),
                      const SizedBox(width: 10),
                      _buildModeTile(
                        value: 'summary',
                        icon: Icons.auto_awesome_rounded,
                        title: tr('Summary', 'အနှစ်ချုပ်'),
                        subtitle: tr('Key takeaways', 'အဓိကအချက်များ'),
                      ),
                    ],
                  ),

                  const SizedBox(height: 20),

                  // Language Pill Selector
                  Text(
                    tr('NOTE LANGUAGE', 'မှတ်တမ်းဘာသာစကား'),
                    style: brandText(
                      size: 11,
                      weight: FontWeight.w700,
                      color: MinutaColors.textSecondary,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE9EEF5),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        _buildLangChip('bilingual', tr('MM + EN', 'မြန်မာ + EN')),
                        _buildLangChip('my', tr('Myanmar', 'မြန်မာ')),
                        _buildLangChip('en', tr('English', 'အင်္ဂလိပ်')),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),

                  // Selected File / Helpful Hint Card
                  if (_selectedFile != null)
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: MinutaColors.indigo.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: MinutaColors.indigoSoft,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.audio_file_rounded, color: MinutaColors.indigo, size: 22),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _selectedFile!.path.split('/').last,
                                  style: brandText(size: 13, weight: FontWeight.w700),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${tr('Ready to transcribe', 'စတင်ရန် အသင့်')}${_selectedFileBytes > 0 ? ' • ${_fmtSize(_selectedFileBytes)}' : ''}',
                                  style: brandText(size: 11.5, color: MinutaColors.emerald, weight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: _isProcessing
                                ? null
                                : () => setState(() {
                                      _selectedFile = null;
                                      _selectedFileBytes = 0;
                                    }),
                            icon: const Icon(Icons.close_rounded, size: 20, color: MinutaColors.textSecondary),
                          ),
                        ],
                      ),
                    )
                  else if (_selectedUrl != null)
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: MinutaColors.indigo.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: MinutaColors.indigoSoft,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.link_rounded, color: MinutaColors.indigo, size: 22),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _selectedUrl!,
                                  style: brandText(size: 12.5, weight: FontWeight.w700),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  tr('Ready to transcribe from link', 'Link မှ စာသားပြောင်းရန် အသင့်'),
                                  style: brandText(size: 11.5, color: MinutaColors.emerald, weight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: _isProcessing
                                ? null
                                : () => setState(() {
                                      _selectedUrl = null;
                                    }),
                            icon: const Icon(Icons.close_rounded, size: 20, color: MinutaColors.textSecondary),
                          ),
                        ],
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: MinutaColors.border),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: MinutaColors.bg,
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: const Icon(Icons.tips_and_updates_outlined, color: MinutaColors.indigo, size: 19),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              tr(
                                'Supports Myanmar & English code-switching for meetings, lectures, and webinars.',
                                'အစည်းအဝေး၊ သင်တန်း၊ webinar များမှ မြန်မာ + အင်္ဂလိပ် ရောပြောသံများကို တိကျစွာ ထုတ်ပေးပါသည်။',
                              ),
                              style: myanmarBody(size: 11.5, color: MinutaColors.textSecondary, height: 1.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),

            // Bottom Sticky Action Area
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              decoration: BoxDecoration(
                color: Colors.white,
                border: const Border(top: BorderSide(color: MinutaColors.border)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 12,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_isProcessing) ...[
                    Row(
                      children: [
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2.2, color: MinutaColors.indigo),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_statusText, style: brandText(size: 13, weight: FontWeight.w700)),
                              if (_statusSub.isNotEmpty)
                                Text(_statusSub, style: brandText(size: 11, color: MinutaColors.textSecondary)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      gradient: canGenerate
                          ? const LinearGradient(colors: [MinutaColors.indigo, Color(0xFF6366F1)])
                          : null,
                      color: canGenerate ? null : const Color(0xFFE2E8F0),
                    ),
                    child: ElevatedButton.icon(
                      onPressed: canGenerate ? _processAudio : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        shadowColor: Colors.transparent,
                        disabledBackgroundColor: Colors.transparent,
                        foregroundColor: Colors.white,
                        disabledForegroundColor: MinutaColors.textSecondary,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      ),
                      icon: const Icon(Icons.auto_awesome_rounded, size: 19),
                      label: Text(
                        tr('Generate Notes', 'မှတ်တမ်းထုတ်မည်'),
                        style: brandText(
                          size: 14.5,
                          weight: FontWeight.w700,
                          color: canGenerate ? Colors.white : MinutaColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ResultScreen extends StatefulWidget {
  final bool isMy;
  final String mode;
  final String title;
  final String durationText;
  final Map<String, dynamic> output;
  final List<Map<String, dynamic>> transcript;

  const ResultScreen({
    super.key,
    required this.isMy,
    required this.mode,
    required this.title,
    required this.durationText,
    required this.output,
    required this.transcript,
  });

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  late String _mode;
  late String _title;
  late Map<String, dynamic> _output;
  bool _isSwitchingMode = false;

  @override
  void initState() {
    super.initState();
    _mode = widget.mode;
    _title = widget.title;
    _output = Map<String, dynamic>.from(widget.output);
  }

  bool get isMy => widget.isMy;
  String get durationText => widget.durationText;
  List<Map<String, dynamic>> get transcript => widget.transcript;
  String get mode => _mode;
  String get title => _title;
  Map<String, dynamic> get output => _output;

  String tr(String en, String my) => isMy ? my : en;

  Future<void> _switchMode(String newMode) async {
    if (newMode == _mode || _isSwitchingMode) return;
    if (transcript.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('No transcript available to re-summarize.', 'ပြန်အနှစ်ချုပ်ရန် Transcript မရှိပါ။')),
          behavior: SnackBarBehavior.floating,
          backgroundColor: MinutaColors.coral,
        ),
      );
      return;
    }
    setState(() => _isSwitchingMode = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawUrl = (prefs.getString('backend_url') ?? 'https://minuta-mobile-backend.onrender.com').trim();
      final cleanUrl = rawUrl.endsWith('/') ? rawUrl.substring(0, rawUrl.length - 1) : rawUrl;
      final passcode = (prefs.getString('passcode') ?? '').trim();
      final apiKey = (prefs.getString('api_key') ?? '').trim();
      final normalizedTx = transcript
          .map((seg) => {
                'time': (seg['time'] ?? '').toString(),
                'speaker': (seg['speaker'] ?? 'Speaker').toString(),
                'text': (seg['text'] ?? '').toString(),
              })
          .toList();
      final res = await http
          .post(
            Uri.parse('$cleanUrl/api/summarize'),
            headers: {
              'Content-Type': 'application/json',
              if (passcode.isNotEmpty) 'x-passcode': passcode,
              if (apiKey.isNotEmpty) 'x-gemini-key': apiKey,
            },
            body: jsonEncode({
              'transcript': normalizedTx,
              'mode': newMode,
              'title': _title,
            }),
          )
          .timeout(const Duration(seconds: 90));
      if (res.statusCode != 200) {
        String msg = 'HTTP ${res.statusCode}';
        try {
          final errJson = jsonDecode(res.body);
          if (errJson is Map && errJson['detail'] != null) {
            msg = errJson['detail'].toString();
          }
        } catch (_) {}
        throw Exception(msg);
      }
      final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _mode = newMode;
        if ((data['title'] ?? '').toString().trim().isNotEmpty) {
          _title = data['title'].toString().trim();
        }
        if (data['output'] is Map) {
          _output = Map<String, dynamic>.from(data['output'] as Map);
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Switched to ${_modeLabel()}!', '${_modeLabel()} သို့ ပြောင်းပြီးပါပြီ!')),
          behavior: SnackBarBehavior.floating,
          backgroundColor: MinutaColors.emerald,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Mode switch failed: $e', 'Mode ပြောင်းမရပါ: $e')),
          behavior: SnackBarBehavior.floating,
          backgroundColor: MinutaColors.coral,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSwitchingMode = false);
      }
    }
  }

  Widget _buildModeSwitchRow() {
    final items = [
      ('meeting', tr('Meeting', 'Meeting')),
      ('lecture', tr('Lecture', 'Lecture')),
      ('summary', tr('Summary', 'Summary')),
    ];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: MinutaColors.border),
      ),
      child: Row(
        children: items.map((entry) {
          final val = entry.$1;
          final label = entry.$2;
          final active = _mode == val;
          return Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: (_isSwitchingMode || active) ? null : () => _switchMode(val),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: active ? MinutaColors.indigo : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Text(
                  label,
                  style: brandText(
                    size: 12,
                    weight: FontWeight.w700,
                    color: active ? Colors.white : MinutaColors.textSecondary,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  String _modeLabel() {
    if (mode == 'lecture') return tr('Lecture Note', 'သင်ခန်းစာမှတ်စု');
    if (mode == 'summary') return tr('General Summary', 'အနှစ်ချုပ်');
    return tr('Meeting Note', 'အစည်းအဝေးမှတ်တမ်း');
  }

  String _pointsHeading() {
    if (mode == 'lecture') return tr('Key Concepts & Examples', 'အဓိက သဘောတရားနှင့် ဥပမာများ');
    if (mode == 'summary') return tr('Key Takeaways', 'အဓိက အချက်များ');
    return tr('Key Points', 'ဆွေးနွေးချက်များ');
  }

  String _escapeHtml(String s) {
    return s
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;');
  }

  String _sanitizeFilename(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[\\/:*?"<>|\r\n]+'), '_').trim();
    if (cleaned.isEmpty) return 'minuta_note';
    return cleaned.length > 60 ? cleaned.substring(0, 60) : cleaned;
  }

  String _buildWordHtml({bool transcriptOnly = false}) {
    final now = DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final label = transcriptOnly ? 'FULL TRANSCRIPT' : _modeLabel().toUpperCase();
    final body = StringBuffer()
      ..writeln('<div class="doc-header">')
      ..writeln('<div class="brand">MINUTA &middot; ${_escapeHtml(label)}</div>')
      ..writeln('<h1>${_escapeHtml(title.isEmpty ? 'Minuta Note' : title)}</h1>')
      ..writeln(
        '<p class="meta"><strong>Duration:</strong> ${_escapeHtml(durationText)}'
        ' &nbsp;&bull;&nbsp; <strong>Exported:</strong> $dateStr</p>',
      )
      ..writeln('</div>');

    if (!transcriptOnly) {
      final summary = (output['summary'] ?? '').toString().trim();
      if (summary.isNotEmpty) {
        final heading = mode == 'lecture' ? 'Lecture Overview' : 'Executive Summary';
        body.writeln(
          '<div class="summary-box"><h2>$heading</h2>'
          '<p>${_escapeHtml(summary)}</p></div>',
        );
      }
      final discussions = List<String>.from(output['discussions'] ?? []);
      if (discussions.isNotEmpty) {
        body.writeln('<h2>${_escapeHtml(_pointsHeading())}</h2><ul>');
        for (final d in discussions) {
          final m = RegExp(r'^\[([^\]]+)\]\s*(.*)$', dotAll: true).firstMatch(d.trim());
          if (m != null) {
            body.writeln(
              '<li><strong>${_escapeHtml(m.group(1)!.trim())}:</strong> '
              '${_escapeHtml(m.group(2)!.trim())}</li>',
            );
          } else {
            body.writeln('<li>${_escapeHtml(d)}</li>');
          }
        }
        body.writeln('</ul>');
      }
      if (mode == 'meeting') {
        final decisions = List<String>.from(output['decisions'] ?? []);
        if (decisions.isNotEmpty) {
          body.writeln('<h2>Key Decisions</h2><ul class="decisions">');
          for (final d in decisions) {
            body.writeln('<li>${_escapeHtml(d)}</li>');
          }
          body.writeln('</ul>');
        }
        final actions = List<Map<String, dynamic>>.from(
          (output['actionItems'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)),
        );
        if (actions.isNotEmpty) {
          body.writeln(
            '<h2>Action Items</h2><table><thead><tr>'
            '<th style="width:22%;">Owner</th><th>Task</th>'
            '<th style="width:18%;">Deadline</th></tr></thead><tbody>',
          );
          for (final a in actions) {
            body.writeln(
              '<tr><td><strong>${_escapeHtml((a['owner'] ?? '-').toString())}</strong></td>'
              '<td>${_escapeHtml((a['task'] ?? a['item'] ?? '-').toString())}</td>'
              '<td>${_escapeHtml((a['deadline'] ?? a['due'] ?? 'TBD').toString())}</td></tr>',
            );
          }
          body.writeln('</tbody></table>');
        }
      } else if (mode == 'lecture') {
        final keyTerms = List<Map<String, dynamic>>.from(
          (output['keyTerms'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)),
        );
        if (keyTerms.isNotEmpty) {
          body.writeln('<h2>Key Terms &amp; Definitions</h2><ul>');
          for (final t in keyTerms) {
            body.writeln(
              '<li><strong>${_escapeHtml((t['term'] ?? '').toString())}:</strong> '
              '${_escapeHtml((t['definition'] ?? '').toString())}</li>',
            );
          }
          body.writeln('</ul>');
        }
        final examTips = List<String>.from(output['examTips'] ?? []);
        if (examTips.isNotEmpty) {
          body.writeln('<h2>Exam Tips &amp; Watch-Outs</h2><ul class="decisions">');
          for (final tip in examTips) {
            body.writeln('<li>${_escapeHtml(tip)}</li>');
          }
          body.writeln('</ul>');
        }
        final rawSelfCheck = output['selfCheck'] as List? ?? [];
        if (rawSelfCheck.isNotEmpty) {
          body.writeln('<h2>Quick Self-Check</h2><ol>');
          for (final item in rawSelfCheck) {
            if (item is Map) {
              final q = (item['q'] ?? item['question'] ?? '').toString();
              final a = (item['a'] ?? item['answer'] ?? '').toString();
              body.writeln('<li><strong>${_escapeHtml(q)}</strong>');
              if (a.isNotEmpty) {
                body.writeln('<br/>&rarr; ${_escapeHtml(a)}');
              }
              body.writeln('</li>');
            } else {
              body.writeln('<li>${_escapeHtml(item.toString())}</li>');
            }
          }
          body.writeln('</ol>');
        }
      }
    } else {
      if (transcript.isNotEmpty) {
        body.writeln('<div class="transcript-only">');
        for (final t in transcript) {
          final timeStr = _escapeHtml((t['time'] ?? '').toString());
          final spkStr = _escapeHtml((t['speaker'] ?? '').toString());
          final txtStr = _escapeHtml((t['text'] ?? '').toString());
          body.writeln(
            '<p class="tx-line"><span class="tx-meta">[$timeStr] $spkStr:</span> $txtStr</p>',
          );
        }
        body.writeln('</div>');
      } else {
        body.writeln('<p>No transcript available.</p>');
      }
    }

    const css = """
@page { size: A4; margin: 15mm 14mm; }
* { box-sizing: border-box; }
body { font-family: 'Noto Sans Myanmar', 'Pyidaungsu', 'Segoe UI', sans-serif; font-size: 10.5pt; line-height: 1.7; color: #0f172a; margin: 0 auto; padding: 16px; }
.doc-header { border-bottom: 2px solid #4f46e5; padding-bottom: 10px; margin-bottom: 16px; }
.brand { font-size: 8.5pt; font-weight: 700; letter-spacing: 0.08em; color: #4f46e5; margin-bottom: 4px; }
h1 { font-size: 16.5pt; line-height: 1.35; margin: 0 0 6px; color: #0f172a; }
.meta { color: #475569; font-size: 9pt; margin: 0; }
h2 { font-size: 11.5pt; margin: 16px 0 8px; padding-bottom: 3px; border-bottom: 1px solid #cbd5e1; color: #1e293b; }
.summary-box { background: #f8fafc; border-left: 4px solid #4f46e5; padding: 12px 14px; border-radius: 4px; margin-bottom: 14px; }
.summary-box h2 { margin-top: 0; border: none; padding: 0; color: #4f46e5; font-size: 10pt; text-transform: uppercase; letter-spacing: 0.05em; }
.summary-box p { margin: 4px 0 0; }
ul, ol { margin: 6px 0 12px; padding-left: 20px; }
li { margin-bottom: 5px; }
ul.decisions li { background: #ecfdf5; border-left: 3px solid #059669; list-style: none; margin-left: -20px; padding: 6px 10px; border-radius: 3px; }
table { border-collapse: collapse; width: 100%; margin-top: 6px; font-size: 9.5pt; }
th { background: #f1f5f9; font-weight: 700; color: #334155; }
th, td { border: 1px solid #cbd5e1; padding: 7px 9px; text-align: left; vertical-align: top; }
.transcript-only { margin-top: 4px; }
.tx-line { margin: 2px 0; font-size: 9pt; line-height: 1.5; }
.tx-meta { color: #3730a3; font-weight: 600; }
""";

    return '<!DOCTYPE html>'
        '<html xmlns:o="urn:schemas-microsoft-com:office:office" '
        'xmlns:w="urn:schemas-microsoft-com:office:word">'
        '<head><meta charset="utf-8">'
        '<title>${_escapeHtml(title.isEmpty ? 'Minuta Note' : title)}</title>'
        '<style>$css</style></head><body>$body</body></html>';
  }

  Future<void> _exportWordDoc(
    BuildContext context, {
    required bool transcriptOnly,
  }) async {
    try {
      if (transcriptOnly && transcript.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('No transcript to export yet.', 'ထုတ်ရန် Transcript မရှိသေးပါ။')),
            behavior: SnackBarBehavior.floating,
            backgroundColor: MinutaColors.coral,
          ),
        );
        return;
      }
      final dir = await getTemporaryDirectory();
      final baseName = _sanitizeFilename(title);

      // Prefer real .docx from backend so mobile viewers keep formatting & Myanmar shaping
      try {
        final prefs = await SharedPreferences.getInstance();
        final rawUrl = (prefs.getString('backend_url') ?? 'https://minuta-mobile-backend.onrender.com').trim();
        final cleanUrl = rawUrl.endsWith('/') ? rawUrl.substring(0, rawUrl.length - 1) : rawUrl;
        final passcode = (prefs.getString('passcode') ?? '').trim();
        final uri = Uri.parse('$cleanUrl/api/export-docx');
        final res = await http
            .post(
              uri,
              headers: {
                'Content-Type': 'application/json',
                if (passcode.isNotEmpty) 'x-passcode': passcode,
              },
              body: jsonEncode({
                'title': title,
                'mode': mode,
                'duration_text': durationText,
                'output': output,
                'transcript': transcript,
                'transcript_only': transcriptOnly,
              }),
            )
            .timeout(const Duration(seconds: 30));
        if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
          final fileName = transcriptOnly ? '${baseName}_Transcript.docx' : '$baseName.docx';
          final file = File('${dir.path}/$fileName');
          await file.writeAsBytes(res.bodyBytes, flush: true);
          await Share.shareXFiles(
            [
              XFile(
                file.path,
                mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
              ),
            ],
            subject: transcriptOnly ? '$title (Transcript)' : title,
          );
          return;
        }
      } catch (_) {
        // Fallback to local HTML .doc if offline or backend is waking up
      }

      final html = '\uFEFF${_buildWordHtml(transcriptOnly: transcriptOnly)}';
      final fileName = transcriptOnly ? '${baseName}_Transcript.doc' : '$baseName.doc';
      final file = File('${dir.path}/$fileName');
      await file.writeAsBytes(utf8.encode(html), flush: true);
      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'application/msword')],
        subject: transcriptOnly ? '$title (Transcript)' : title,
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Export failed: $e', 'ဖိုင်ထုတ်မရပါ: $e')),
          behavior: SnackBarBehavior.floating,
          backgroundColor: MinutaColors.coral,
        ),
      );
    }
  }

  void _showExportSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: MinutaColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: MinutaColors.border,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                tr('Export Word (.docx)', 'Word (.docx) ဖိုင်ထုတ်မည်'),
                style: brandText(size: 16, weight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                tr(
                  'Choose whether to export the clean note or full transcript.',
                  'အနှစ်ချုပ် သီးသန့် (သို့) စာသားအပြည့် သီးသန့် ရွေးချယ်ထုတ်နိုင်ပါသည်။',
                ),
                style: myanmarBody(size: 12.5, color: MinutaColors.textSecondary, height: 1.5),
              ),
              const SizedBox(height: 14),
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: MinutaColors.border),
                ),
                tileColor: MinutaColors.indigoSoft,
                leading: const Icon(Icons.description_rounded, color: MinutaColors.indigo),
                title: Text(
                  '${_modeLabel()} (.docx)',
                  style: brandText(size: 14, weight: FontWeight.w700, color: MinutaColors.navy),
                ),
                subtitle: Text(
                  tr('Clean summary only (1–3 pages)', 'အနှစ်ချုပ် သီးသန့် (1–3 မျက်နှာ)'),
                  style: myanmarBody(size: 12, color: MinutaColors.textSecondary, height: 1.4),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportWordDoc(context, transcriptOnly: false);
                },
              ),
              const SizedBox(height: 10),
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: MinutaColors.border),
                ),
                leading: const Icon(Icons.notes_rounded, color: MinutaColors.textSecondary),
                title: Text(
                  tr('Transcript Only (.docx)', 'စာသားအပြည့် သီးသန့် (.docx)'),
                  style: brandText(size: 14, weight: FontWeight.w700),
                ),
                subtitle: Text(
                  tr('Compact speaker transcript', 'စကားပြောစာသားအပြည့် (ကျစ်လစ်ပုံစံ)'),
                  style: myanmarBody(size: 12, color: MinutaColors.textSecondary, height: 1.4),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportWordDoc(context, transcriptOnly: true);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _buildPlainText() {
    final buf = StringBuffer()
      ..writeln(title)
      ..writeln('${_modeLabel()} | $durationText')
      ..writeln();
    final summary = (output['summary'] ?? '').toString();
    if (summary.isNotEmpty) {
      buf.writeln(mode == 'lecture' ? tr('LECTURE OVERVIEW', 'သင်ခန်းစာ အနှစ်ချုပ်') : tr('EXECUTIVE SUMMARY', 'အနှစ်ချုပ်'));
      buf.writeln(summary);
      buf.writeln();
    }
    final discussions = List<String>.from(output['discussions'] ?? []);
    if (discussions.isNotEmpty) {
      buf.writeln(_pointsHeading().toUpperCase());
      for (final d in discussions) {
        buf.writeln('• $d');
      }
      buf.writeln();
    }
    if (mode == 'meeting') {
      final decisions = List<String>.from(output['decisions'] ?? []);
      if (decisions.isNotEmpty) {
        buf.writeln(tr('DECISIONS', 'ဆုံးဖြတ်ချက်များ'));
        for (final d in decisions) {
          buf.writeln('• $d');
        }
        buf.writeln();
      }
      final actions = List<Map<String, dynamic>>.from(
        (output['actionItems'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)),
      );
      if (actions.isNotEmpty) {
        buf.writeln(tr('ACTION ITEMS', 'ဆောင်ရွက်ရန်များ'));
        for (final a in actions) {
          buf.writeln('• ${a['owner'] ?? '-'} — ${a['task'] ?? '-'} (${a['deadline'] ?? '-'})');
        }
      }
    } else if (mode == 'lecture') {
      final keyTerms = List<Map<String, dynamic>>.from(
        (output['keyTerms'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)),
      );
      if (keyTerms.isNotEmpty) {
        buf.writeln(tr('KEY TERMS & DEFINITIONS', 'အဓိက ဝေါဟာရများ'));
        for (final t in keyTerms) {
          buf.writeln('• ${t['term'] ?? ''}: ${t['definition'] ?? ''}');
        }
        buf.writeln();
      }
      final examTips = List<String>.from(output['examTips'] ?? []);
      if (examTips.isNotEmpty) {
        buf.writeln(tr('EXAM TIPS & WATCH-OUTS', 'သတိထားရန် အချက်များ'));
        for (final tip in examTips) {
          buf.writeln('• $tip');
        }
        buf.writeln();
      }
      final rawSelfCheck = output['selfCheck'] as List? ?? [];
      if (rawSelfCheck.isNotEmpty) {
        buf.writeln(tr('QUICK SELF-CHECK', 'ပြန်လေ့ကျင့်ရန် မေးခွန်းများ'));
        for (var i = 0; i < rawSelfCheck.length; i++) {
          final item = rawSelfCheck[i];
          if (item is Map) {
            final q = (item['q'] ?? item['question'] ?? '').toString();
            final a = (item['a'] ?? item['answer'] ?? '').toString();
            buf.writeln('${i + 1}. $q');
            if (a.isNotEmpty) buf.writeln('   → $a');
          } else {
            buf.writeln('${i + 1}. ${item.toString()}');
          }
        }
      }
    }
    return buf.toString();
  }

  Widget _buildTaggedText(String raw) {
    final match = RegExp(r'^\[([^\]]+)\]\s*(.*)$', dotAll: true).firstMatch(raw.trim());
    if (match != null) {
      final tag = match.group(1)!.trim();
      final body = match.group(2)!.trim();
      return RichText(
        text: TextSpan(
          children: [
            TextSpan(
              text: '$tag: ',
              style: myanmarBody(size: 13.5, weight: FontWeight.w700, color: MinutaColors.textPrimary),
            ),
            TextSpan(
              text: body,
              style: myanmarBody(size: 13.5, color: const Color(0xFF334155)),
            ),
          ],
        ),
      );
    }
    return Text(raw, style: myanmarBody(size: 13.5, color: const Color(0xFF334155)));
  }

  @override
  Widget build(BuildContext context) {
    final summary = (output['summary'] ?? '').toString();
    final discussions = List<String>.from(output['discussions'] ?? []);
    final decisions = List<String>.from(output['decisions'] ?? []);
    final actions = List<Map<String, dynamic>>.from(
      (output['actionItems'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)),
    );
    final keyTerms = List<Map<String, dynamic>>.from(
      (output['keyTerms'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)),
    );
    final examTips = List<String>.from(output['examTips'] ?? []);
    final selfCheck = (output['selfCheck'] as List? ?? []).map((item) {
      if (item is Map) {
        return <String, String>{
          'q': (item['q'] ?? item['question'] ?? '').toString(),
          'a': (item['a'] ?? item['answer'] ?? '').toString(),
        };
      }
      return <String, String>{'q': item.toString(), 'a': ''};
    }).where((m) => (m['q'] ?? '').trim().isNotEmpty).toList();

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: MinutaColors.bg,
        appBar: AppBar(
          title: Text(_modeLabel(), style: brandText(size: 16, weight: FontWeight.w700)),
          actions: [
            IconButton(
              tooltip: tr('Copy', 'ကူးယူမည်'),
              icon: const Icon(Icons.copy_rounded, size: 20),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _buildPlainText()));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(tr('Copied cleanly!', 'ကူးယူပြီးပါပြီ')),
                    behavior: SnackBarBehavior.floating,
                    backgroundColor: MinutaColors.navy,
                  ),
                );
              },
            ),
            IconButton(
              tooltip: tr('Export Word (.docx)', 'Word (.docx) ထုတ်မည်'),
              icon: const Icon(Icons.description_outlined, size: 20),
              onPressed: () => _showExportSheet(context),
            ),
            IconButton(
              tooltip: tr('Share', 'မျှဝေမည်'),
              icon: const Icon(Icons.ios_share_rounded, size: 20),
              onPressed: () => Share.share(_buildPlainText(), subject: title),
            ),
          ],
          bottom: TabBar(
            labelColor: MinutaColors.indigo,
            unselectedLabelColor: MinutaColors.textSecondary,
            indicatorColor: MinutaColors.indigo,
            indicatorWeight: 2.5,
            labelStyle: brandText(size: 13, weight: FontWeight.w700),
            tabs: [
              Tab(text: tr('Summary', 'အနှစ်ချုပ်')),
              Tab(text: tr('Transcript', 'စာသားအပြည့်')),
            ],
          ),
        ),
        body: SafeArea(
          top: false,
          bottom: true,
          child: TabBarView(
            children: [
              ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: MinutaColors.indigoSoft,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          _modeLabel(),
                          style: brandText(size: 11, weight: FontWeight.w700, color: MinutaColors.indigo),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: MinutaColors.border),
                        ),
                        child: Text(
                          durationText,
                          style: brandText(size: 11, weight: FontWeight.w600, color: MinutaColors.textSecondary, tabular: true),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(title, style: myanmarBody(size: 18, weight: FontWeight.w700, height: 1.45)),
                  const SizedBox(height: 12),
                  _buildModeSwitchRow(),
                  if (_isSwitchingMode) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: MinutaColors.indigoSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: MinutaColors.indigo),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              tr(
                                'Re-summarizing existing transcript (no re-transcription)...',
                                'ရှိပြီးသား Transcript ကနေ ပြန်အနှစ်ချုပ်နေပါသည်...',
                              ),
                              style: myanmarBody(size: 12, color: MinutaColors.indigo, height: 1.4),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  if (summary.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: const Border(
                          left: BorderSide(color: MinutaColors.indigo, width: 4),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.03),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            mode == 'lecture' ? tr('LECTURE OVERVIEW', 'သင်ခန်းစာ အနှစ်ချုပ်') : tr('EXECUTIVE SUMMARY', 'အနှစ်ချုပ်'),
                            style: brandText(size: 11, weight: FontWeight.w800, color: MinutaColors.indigo, letterSpacing: 0.7),
                          ),
                          const SizedBox(height: 8),
                          Text(summary, style: myanmarBody(size: 13.5, color: MinutaColors.textPrimary)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                  if (discussions.isNotEmpty) ...[
                    Text(
                      _pointsHeading().toUpperCase(),
                      style: brandText(size: 11, weight: FontWeight.w800, color: MinutaColors.textSecondary, letterSpacing: 0.7),
                    ),
                    const SizedBox(height: 10),
                    ...discussions.map((d) => Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: MinutaColors.border),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                margin: const EdgeInsets.only(top: 9, right: 10),
                                decoration: const BoxDecoration(
                                  color: MinutaColors.indigo,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              Expanded(child: _buildTaggedText(d)),
                            ],
                          ),
                        )),
                    const SizedBox(height: 14),
                  ],
                  if (mode == 'lecture' && keyTerms.isNotEmpty) ...[
                    Text(
                      tr('KEY TERMS & DEFINITIONS', 'အဓိက ဝေါဟာရများ'),
                      style: brandText(size: 11, weight: FontWeight.w800, color: MinutaColors.indigo, letterSpacing: 0.7),
                    ),
                    const SizedBox(height: 10),
                    ...keyTerms.map((t) => Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: MinutaColors.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: MinutaColors.indigoSoft,
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Text(
                                  (t['term'] ?? '').toString(),
                                  style: brandText(size: 12, weight: FontWeight.w700, color: MinutaColors.indigo),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                (t['definition'] ?? '').toString(),
                                style: myanmarBody(size: 13.5, color: const Color(0xFF334155)),
                              ),
                            ],
                          ),
                        )),
                    const SizedBox(height: 14),
                  ],
                  if (mode == 'lecture' && examTips.isNotEmpty) ...[
                    Text(
                      tr('EXAM TIPS & WATCH-OUTS', 'သတိထားရန် အချက်များ'),
                      style: brandText(size: 11, weight: FontWeight.w800, color: const Color(0xFFB45309), letterSpacing: 0.7),
                    ),
                    const SizedBox(height: 10),
                    ...examTips.map((tip) => Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.35)),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 2, right: 8),
                                child: Icon(Icons.lightbulb_rounded, color: Color(0xFFD97706), size: 17),
                              ),
                              Expanded(child: Text(tip, style: myanmarBody(size: 13.5, color: const Color(0xFF78350F)))),
                            ],
                          ),
                        )),
                    const SizedBox(height: 14),
                  ],
                  if (mode == 'lecture' && selfCheck.isNotEmpty) ...[
                    Text(
                      tr('QUICK SELF-CHECK', 'ပြန်လေ့ကျင့်ရန် မေးခွန်းများ'),
                      style: brandText(size: 11, weight: FontWeight.w800, color: MinutaColors.emerald, letterSpacing: 0.7),
                    ),
                    const SizedBox(height: 10),
                    ...selfCheck.asMap().entries.map((entry) => _SelfCheckCard(
                          index: entry.key + 1,
                          question: entry.value['q'] ?? '',
                          answer: entry.value['a'] ?? '',
                          isMy: isMy,
                        )),
                    const SizedBox(height: 14),
                  ],
                  if (mode == 'meeting' && decisions.isNotEmpty) ...[
                    Text(
                      tr('KEY DECISIONS', 'ဆုံးဖြတ်ချက်များ'),
                      style: brandText(size: 11, weight: FontWeight.w800, color: MinutaColors.emerald, letterSpacing: 0.7),
                    ),
                    const SizedBox(height: 10),
                    ...decisions.map((d) => Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: MinutaColors.emeraldSoft,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: MinutaColors.emerald.withValues(alpha: 0.25)),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 3, right: 8),
                                child: Icon(Icons.check_circle_rounded, color: MinutaColors.emerald, size: 17),
                              ),
                              Expanded(child: Text(d, style: myanmarBody(size: 13.5, color: const Color(0xFF064E3B)))),
                            ],
                          ),
                        )),
                    const SizedBox(height: 14),
                  ],
                  if (mode == 'meeting' && actions.isNotEmpty) ...[
                    Text(
                      tr('ACTION ITEMS', 'ဆောင်ရွက်ရန်များ'),
                      style: brandText(size: 11, weight: FontWeight.w800, color: MinutaColors.textSecondary, letterSpacing: 0.7),
                    ),
                    const SizedBox(height: 10),
                    ...actions.map((a) => Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: MinutaColors.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text((a['task'] ?? '-').toString(), style: myanmarBody(size: 13.5, weight: FontWeight.w500)),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: MinutaColors.indigoSoft,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      (a['owner'] ?? '-').toString(),
                                      style: brandText(size: 11, weight: FontWeight.w600, color: MinutaColors.indigo),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: MinutaColors.bg,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      (a['deadline'] ?? '-').toString(),
                                      style: brandText(size: 11, weight: FontWeight.w600, color: MinutaColors.textSecondary),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        )),
                  ],
                ],
              ),
              ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: transcript.length,
                itemBuilder: (_, i) {
                  final t = transcript[i];
                  final spk = (t['speaker'] ?? 'Speaker').toString();
                  final initial = spk.isNotEmpty ? spk[0].toUpperCase() : 'S';
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: MinutaColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 12,
                              backgroundColor: MinutaColors.indigoSoft,
                              child: Text(initial, style: brandText(size: 11, weight: FontWeight.w700, color: MinutaColors.indigo)),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(spk, style: brandText(size: 12.5, weight: FontWeight.w700, color: MinutaColors.indigo)),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: MinutaColors.bg,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                (t['time'] ?? '').toString(),
                                style: brandText(size: 10.5, weight: FontWeight.w600, color: MinutaColors.textSecondary, tabular: true),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text((t['text'] ?? '').toString(), style: myanmarBody(size: 13.5, color: const Color(0xFF334155))),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SelfCheckCard extends StatefulWidget {
  final int index;
  final String question;
  final String answer;
  final bool isMy;

  const _SelfCheckCard({
    required this.index,
    required this.question,
    required this.answer,
    required this.isMy,
  });

  @override
  State<_SelfCheckCard> createState() => _SelfCheckCardState();
}

class _SelfCheckCardState extends State<_SelfCheckCard> {
  bool _showAnswer = false;

  @override
  Widget build(BuildContext context) {
    final hasAns = widget.answer.trim().isNotEmpty;
    return GestureDetector(
      onTap: hasAns ? () => setState(() => _showAnswer = !_showAnswer) : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: MinutaColors.emeraldSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: MinutaColors.emerald.withValues(alpha: _showAnswer ? 0.5 : 0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 22,
                  height: 22,
                  margin: const EdgeInsets.only(top: 2, right: 10),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: MinutaColors.emerald,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${widget.index}',
                    style: brandText(size: 11, weight: FontWeight.w700, color: Colors.white),
                  ),
                ),
                Expanded(
                  child: Text(
                    widget.question,
                    style: myanmarBody(size: 13.5, weight: FontWeight.w500, color: const Color(0xFF064E3B)),
                  ),
                ),
                if (hasAns)
                  Icon(
                    _showAnswer ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                    color: MinutaColors.emerald,
                    size: 20,
                  ),
              ],
            ),
            if (hasAns && !_showAnswer) ...[
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: 32),
                child: Text(
                  widget.isMy ? 'အဖြေကြည့်ရန် နှိပ်ပါ' : 'Tap to reveal answer',
                  style: brandText(size: 11, weight: FontWeight.w600, color: MinutaColors.emerald),
                ),
              ),
            ],
            if (hasAns && _showAnswer) ...[
              const SizedBox(height: 8),
              Container(
                margin: const EdgeInsets.only(left: 32),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: MinutaColors.emerald.withValues(alpha: 0.2)),
                ),
                child: Text(
                  widget.answer,
                  style: myanmarBody(size: 13, color: const Color(0xFF064E3B)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class HistoryScreen extends StatefulWidget {
  final bool isMy;
  final List<Map<String, dynamic>> history;
  final Future<void> Function(int index) onDelete;

  const HistoryScreen({
    super.key,
    required this.isMy,
    required this.history,
    required this.onDelete,
  });

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  String tr(String en, String my) => widget.isMy ? my : en;

  String _modeBadge(String mode) {
    if (mode == 'lecture') return tr('Lecture', 'သင်ခန်းစာ');
    if (mode == 'summary') return tr('Summary', 'အကျဉ်းချုပ်');
    return tr('Meeting', 'အစည်းအဝေး');
  }

  String _fmtDate(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MinutaColors.bg,
      appBar: AppBar(
        title: Text(tr('Saved Notes', 'သိမ်းထားသော မှတ်တမ်း'), style: brandText(size: 16, weight: FontWeight.w700)),
      ),
      body: SafeArea(
        top: false,
        bottom: true,
        child: widget.history.isEmpty
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.history_rounded, size: 44, color: MinutaColors.textSecondary.withValues(alpha: 0.4)),
                    const SizedBox(height: 10),
                    Text(
                      tr('No saved notes yet', 'သိမ်းထားသော မှတ်တမ်း မရှိသေးပါ'),
                      style: myanmarBody(size: 14, color: MinutaColors.textSecondary),
                    ),
                  ],
                ),
              )
            : ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: widget.history.length,
                itemBuilder: (ctx, idx) {
                  final item = widget.history[idx];
                  final mode = (item['mode'] ?? 'meeting').toString();
                  final title = (item['title'] ?? 'Minuta Note').toString();
                  final dur = (item['durationText'] ?? '00:00:00').toString();
                  final dateStr = _fmtDate((item['createdAt'] ?? '').toString());
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: MinutaColors.border),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ResultScreen(
                              isMy: widget.isMy,
                              mode: mode,
                              title: title,
                              durationText: dur,
                              output: Map<String, dynamic>.from(item['output'] ?? {}),
                              transcript: List<Map<String, dynamic>>.from(
                                (item['transcript'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)),
                              ),
                            ),
                          ),
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: MinutaColors.indigoSoft,
                                          borderRadius: BorderRadius.circular(99),
                                        ),
                                        child: Text(
                                          _modeBadge(mode),
                                          style: brandText(size: 10.5, weight: FontWeight.w700, color: MinutaColors.indigo),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        dur,
                                        style: brandText(size: 10.5, color: MinutaColors.textSecondary, tabular: true),
                                      ),
                                      if (dateStr.isNotEmpty) ...[
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            dateStr,
                                            overflow: TextOverflow.ellipsis,
                                            style: brandText(size: 10.5, color: MinutaColors.textSecondary),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: myanmarBody(size: 14, weight: FontWeight.w600, height: 1.35),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline_rounded, size: 19, color: MinutaColors.textSecondary),
                              onPressed: () async {
                                await widget.onDelete(idx);
                                if (mounted) setState(() {});
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}