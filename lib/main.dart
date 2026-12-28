import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_service.dart';

void main() {
  runApp(const MinutaApp());
}

class MinutaApp extends StatelessWidget {
  const MinutaApp({super.key});

  @override
  Widget build(BuildContext context) {
    final baseTheme = ThemeData(
      useMaterial3: true,
      colorSchemeSeed: const Color(0xFF4F46E5),
      scaffoldBackgroundColor: const Color(0xFFF8FAFC),
    );
    return MaterialApp(
      title: 'Minuta',
      debugShowCheckedModeBanner: false,
      theme: baseTheme.copyWith(
        textTheme: GoogleFonts.notoSansMyanmarTextTheme(baseTheme.textTheme),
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

class _HomeScreenState extends State<HomeScreen> {
  final AudioRecorder _recorder = AudioRecorder();

  // UI language toggle: false = English, true = Myanmar
  bool _isMy = false;

  String _backendUrl = 'https://minuta-backend-c96l.onrender.com';
  String _passcode = '';
  String _apiKey = '';

  String _mode = 'meeting'; // meeting | lecture | summary
  String _outputLang = 'bilingual'; // bilingual | my | en

  bool _isRecording = false;
  int _recordSec = 0;
  Timer? _recordTimer;
  File? _selectedFile;

  bool _isProcessing = false;
  String _statusText = '';

  String _resultTitle = '';
  Map<String, dynamic>? _resultOutput;
  List<Map<String, dynamic>> _transcript = [];
  int _resultDurationSec = 0;

  String tr(String en, String my) => _isMy ? my : en;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    _recorder.dispose();
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _backendUrl = p.getString('backend_url') ?? _backendUrl;
      _passcode = p.getString('passcode') ?? '';
      _apiKey = p.getString('api_key') ?? '';
      _isMy = p.getBool('ui_is_my') ?? false;
    });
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

  Future<void> _toggleRecord() async {
    if (_isRecording) {
      final path = await _recorder.stop();
      _recordTimer?.cancel();
      setState(() {
        _isRecording = false;
        if (path != null) _selectedFile = File(path);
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
    });
  }

  Future<void> _pickAudio() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.audio);
    if (res != null && res.files.single.path != null) {
      setState(() => _selectedFile = File(res.files.single.path!));
    }
  }

  Future<void> _processAudio() async {
    if (_selectedFile == null) {
      _showSnack(tr('Record or pick an audio file first.', 'အသံဖမ်းပါ သို့မဟုတ် အသံဖိုင်ရွေးပါ။'));
      return;
    }
    final api = MinutaApiService(
      baseUrl: _backendUrl,
      passcode: _passcode,
      apiKey: _apiKey,
    );
    setState(() {
      _isProcessing = true;
      _statusText = tr('Uploading audio to server...', 'Server သို့ အသံဖိုင် ပို့နေပါသည်...');
    });

    try {
      final jobId = await api.createJob(
        audioFile: _selectedFile!,
        mode: _mode,
        language: _outputLang,
      );
      while (true) {
        await Future.delayed(const Duration(seconds: 2));
        final job = await api.pollJob(jobId);
        final stage = job['stage'] as String? ?? '';
        if (stage == 'failed') {
          throw Exception(job['error'] ?? 'Job failed');
        }
        if (stage == 'splitting') {
          setState(() => _statusText = tr('Splitting audio...', 'အသံဖိုင် အပိုင်းခွဲနေပါသည်...'));
        } else if (stage == 'transcribing') {
          final done = job['completed_chunks'] ?? 0;
          final total = job['total_chunks'] ?? '?';
          setState(() => _statusText = tr('Transcribing ($done/$total)...', 'စာသားပြောင်းနေပါသည် ($done/$total)...'));
        } else if (stage == 'summarizing') {
          setState(() => _statusText = tr('Generating notes...', 'မှတ်တမ်း ထုတ်နေပါသည်...'));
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
      _showSnack(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  void _openSettings() {
    final urlCtrl = TextEditingController(text: _backendUrl);
    final passCtrl = TextEditingController(text: _passcode);
    final keyCtrl = TextEditingController(text: _apiKey);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Server & API Settings', 'Server နှင့် API ဆက်တင်များ')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: urlCtrl,
                decoration: InputDecoration(labelText: tr('Backend URL', 'Backend URL')),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: passCtrl,
                obscureText: true,
                decoration: InputDecoration(labelText: tr('Access Passcode', 'Access Passcode')),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: keyCtrl,
                obscureText: true,
                decoration: InputDecoration(labelText: tr('Gemini API Key (Optional BYOK)', 'Gemini API Key (Optional)')),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Cancel', 'ပယ်ဖျက်')),
          ),
          FilledButton(
            onPressed: () async {
              final p = await SharedPreferences.getInstance();
              await p.setString('backend_url', urlCtrl.text.trim());
              await p.setString('passcode', passCtrl.text.trim());
              await p.setString('api_key', keyCtrl.text.trim());
              setState(() {
                _backendUrl = urlCtrl.text.trim();
                _passcode = passCtrl.text.trim();
                _apiKey = keyCtrl.text.trim();
              });
              if (ctx.mounted) Navigator.pop(ctx);
              _showSnack(tr('Settings saved', 'သိမ်းဆည်းပြီးပါပြီ'));
            },
            child: Text(tr('Save', 'သိမ်းမည်')),
          ),
        ],
      ),
    );
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Minuta', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          TextButton(
            onPressed: _toggleUiLang,
            child: const Text('EN | မြန်မာ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Output Mode', 'ထုတ်ယူမည့် ပုံစံ'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.black54)),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'meeting', label: Text(tr('Meeting', 'အစည်းအဝေး'))),
                  ButtonSegment(value: 'lecture', label: Text(tr('Lecture', 'သင်ခန်းစာ'))),
                  ButtonSegment(value: 'summary', label: Text(tr('Summary', 'အနှစ်ချုပ်'))),
                ],
                selected: {_mode},
                onSelectionChanged: (s) => setState(() => _mode = s.first),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                value: _outputLang,
                decoration: InputDecoration(
                  labelText: tr('Note Language', 'မှတ်တမ်းဘာသာစကား'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  DropdownMenuItem(value: 'bilingual', child: Text(tr('Myanmar + English', 'မြန်မာ + အင်္ဂလိပ်'))),
                  DropdownMenuItem(value: 'my', child: Text(tr('Myanmar Only', 'မြန်မာသာ'))),
                  DropdownMenuItem(value: 'en', child: Text(tr('English Only', 'အင်္ဂလိပ်သာ'))),
                ],
                onChanged: (v) => setState(() => _outputLang = v ?? 'bilingual'),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  children: [
                    Text(
                      _fmtTime(_recordSec),
                      style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.bold, fontFamily: 'monospace'),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: _isRecording ? Colors.redAccent : const Color(0xFF4F46E5),
                          ),
                          onPressed: _isProcessing ? null : _toggleRecord,
                          icon: Icon(_isRecording ? Icons.stop : Icons.mic),
                          label: Text(_isRecording ? tr('Stop', 'ရပ်မည်') : tr('Record', 'အသံဖမ်းမည်')),
                        ),
                        const SizedBox(width: 12),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                          onPressed: _isRecording || _isProcessing ? null : _pickAudio,
                          icon: const Icon(Icons.upload_file),
                          label: Text(tr('Pick File', 'ဖိုင်ရွေးမည်')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (_selectedFile != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.audio_file, color: Color(0xFF4F46E5), size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _selectedFile!.path.split('/').last,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: _isProcessing ? null : () => setState(() => _selectedFile = null),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline, color: Colors.black45, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr(
                            'Record live audio or pick a saved audio file to begin.',
                            'အသံတိုက်ရိုက်ဖမ်းပါ သို့မဟုတ် အသံဖိုင်ရွေးပြီး စတင်နိုင်ပါသည်။',
                          ),
                          style: const TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                      ),
                    ],
                  ),
                ),
              const Spacer(),
              if (_isProcessing) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                Text(_statusText, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13)),
                const SizedBox(height: 12),
              ],
              FilledButton.icon(
                onPressed: _isProcessing || _isRecording || _selectedFile == null ? null : _processAudio,
                icon: const Icon(Icons.auto_awesome),
                label: Text(tr('Generate Notes', 'မှတ်တမ်းထုတ်မည်')),
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ResultScreen extends StatelessWidget {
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

  String tr(String en, String my) => isMy ? my : en;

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

  String _buildPlainText() {
    final buf = StringBuffer()
      ..writeln(title)
      ..writeln('${_modeLabel()} | $durationText')
      ..writeln();
    final summary = (output['summary'] ?? '').toString();
    if (summary.isNotEmpty) {
      buf.writeln(tr('EXECUTIVE SUMMARY', 'အနှစ်ချုပ်'));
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
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final summary = (output['summary'] ?? '').toString();
    final discussions = List<String>.from(output['discussions'] ?? []);
    final decisions = List<String>.from(output['decisions'] ?? []);
    final actions = List<Map<String, dynamic>>.from(
      (output['actionItems'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)),
    );

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_modeLabel()),
          actions: [
            IconButton(
              tooltip: tr('Copy', 'ကူးယူမည်'),
              icon: const Icon(Icons.copy),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _buildPlainText()));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr('Copied cleanly!', 'ကူးယူပြီးပါပြီ'))),
                );
              },
            ),
            IconButton(
              tooltip: tr('Share', 'မျှဝေမည်'),
              icon: const Icon(Icons.share),
              onPressed: () => Share.share(_buildPlainText(), subject: title),
            ),
          ],
          bottom: TabBar(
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
                  Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Text(durationText, style: const TextStyle(color: Colors.black54, fontSize: 12)),
                  const SizedBox(height: 16),
                  if (summary.isNotEmpty) ...[
                    Text(tr('Executive Summary', 'အနှစ်ချုပ်'), style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF4F46E5))),
                    const SizedBox(height: 6),
                    Text(summary, style: const TextStyle(height: 1.65)),
                    const SizedBox(height: 16),
                  ],
                  if (discussions.isNotEmpty) ...[
                    Text(_pointsHeading(), style: const TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    ...discussions.map((d) => Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(d, style: const TextStyle(height: 1.6)),
                          ),
                        )),
                    const SizedBox(height: 12),
                  ],
                  if (mode == 'meeting' && decisions.isNotEmpty) ...[
                    Text(tr('Decisions', 'ဆုံးဖြတ်ချက်များ'), style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal)),
                    const SizedBox(height: 6),
                    ...decisions.map((d) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text('• $d', style: const TextStyle(height: 1.6)),
                        )),
                    const SizedBox(height: 12),
                  ],
                  if (mode == 'meeting' && actions.isNotEmpty) ...[
                    Text(tr('Action Items', 'ဆောင်ရွက်ရန်များ'), style: const TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    ...actions.map((a) => ListTile(
                          tileColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          title: Text((a['task'] ?? '-').toString()),
                          subtitle: Text('${a['owner'] ?? '-'} • ${a['deadline'] ?? '-'}'),
                        )),
                  ],
                ],
              ),
              ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: transcript.length,
                itemBuilder: (_, i) {
                  final t = transcript[i];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text((t['speaker'] ?? 'Speaker').toString(), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF4F46E5))),
                                Text((t['time'] ?? '').toString(), style: const TextStyle(fontSize: 11, color: Colors.black45)),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text((t['text'] ?? '').toString(), style: const TextStyle(height: 1.6)),
                          ],
                        ),
                      ),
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