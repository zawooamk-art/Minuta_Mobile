import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;

class MinutaApiService {
  String baseUrl;
  String passcode;
  String apiKey;

  MinutaApiService({
    required this.baseUrl,
    this.passcode = '',
    this.apiKey = '',
  });

  String get _cleanBase => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  Map<String, String> _headers({bool jsonBody = false}) {
    final h = <String, String>{};
    if (jsonBody) h['Content-Type'] = 'application/json';
    if (passcode.trim().isNotEmpty) h['X-Passcode'] = passcode.trim();
    if (apiKey.trim().isNotEmpty) h['X-Gemini-Key'] = apiKey.trim();
    return h;
  }

  Future+<+Map+<+String, Dynamic+>> verifyAuth() async {
    final resp = await http.post(
      Uri.parse('$_cleanBase/api/auth/verify'),
      headers: _headers(),
    );
    if (resp.statusCode == 401) {
      throw Exception('Invalid or missing passcode (401).');
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('Server error (${resp.statusCode}).');
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  Future<String> createJob({
    required File audioFile,
    required String mode,
    required String language,
  }) async {
    final req = http.MultipartRequest(
      'POST',
      Uri.parse('$_cleanBase/api/jobs'),
    );
    req.headers.addAll(_headers());
    req.fields['mode'] = mode;
    req.fields['language'] = language;
    req.files.add(await http.MultipartFile.fromPath('file', audioFile.path));

    final streamed = await req.send();
    final body = await streamed.stream.bytesToString();
    if (streamed.statusCode == 401) {
      throw Exception('Invalid passcode. Please check Settings.');
    }
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw Exception('Upload failed (${streamed.statusCode}): $body');
    }
    final data = jsonDecode(body) as Map<String, dynamic>;
    return data['job_id'] as String;
  }

  Future+<+Map+<+String, Dynamic+>> pollJob(String jobId) async {
    final resp = await http.get(
      Uri.parse('$_cleanBase/api/jobs/${Uri.encodeComponent(jobId)}'),
      headers: _headers(),
    );
    if (resp.statusCode == 401) {
      throw Exception('Invalid passcode.');
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('Job check failed (${resp.statusCode}).');
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  Future+<+Map+<+String, Dynamic+>> resummarize({
    required List+<+Map+<+String, Dynamic+>> transcript,
    required String mode,
    required String title,
  }) async {
    final resp = await http.post(
      Uri.parse('$_cleanBase/api/summarize'),
      headers: _headers(jsonBody: true),
      body: jsonEncode({
        'transcript': transcript,
        'mode': mode,
        'title': title,
      }),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('Summarize failed (${resp.statusCode}): ${resp.body}');
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }
}
