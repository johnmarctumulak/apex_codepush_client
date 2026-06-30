library apex_codepush_client;

import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';
import 'package:path_provider/path_provider.dart';

/// Configuration constants for the Apex CodePush update service.
class _UpdateConfig {
  static const String appId = String.fromEnvironment('APEX_APP_ID');
  static const String apiBaseUrl = String.fromEnvironment('APEX_API_URL', defaultValue: 'https://apexcodepush.johnmarctumulak.com/api');
  static const String versionName = String.fromEnvironment('APEX_VERSION_NAME', defaultValue: '1.0.0');
  static const String platform = String.fromEnvironment('APEX_PLATFORM', defaultValue: 'android');
  static int currentPatch = 0;
}

/// The main entry point for the ApexCodePush client.
class ApexCodePush {

  /// Checks Apex CodePush for a newer patch and shows an update dialog if found.
  /// [context] must be a mounted BuildContext.
  static Future<void> checkForUpdate(BuildContext context) async {
    if (kIsWeb || !Platform.isAndroid) return;
    
    if (_UpdateConfig.appId.isEmpty) {
      debugPrint('[ApexCodePush] Error: APEX_APP_ID missing. Build the app using apex_codepush CLI to inject the App ID.');
      return;
    }

    final deviceId = await _getDeviceId();

    // Fire-and-forget telemetry report
    _reportTelemetry(deviceId);

    try {
      final response = await http
          .post(
            Uri.parse('${_UpdateConfig.apiBaseUrl}/updates/check'),
            headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
            body: jsonEncode({
              'app_id': _UpdateConfig.appId,
              'version_name': _UpdateConfig.versionName,
              'platform': _UpdateConfig.platform,
              'current_patch': _UpdateConfig.currentPatch,
              'device_id': deviceId,
            }),
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) return;

      final data = jsonDecode(response.body);
      if (data['update_available'] != true) return;

      if (!context.mounted) return;

      _showUpdateDialog(
        context: context,
        patchNumber: data['patch_number'],
        downloadUrl: data['download_url'],
        releaseNotes: data['release_notes'] ?? 'Performance improvements and bug fixes.',
        isMandatory: data['is_mandatory'] == true,
      );
    } catch (_) {
      // Silently ignore network errors — update check is non-critical
    }
  }

  /// Sends a background ping to the server to update device telemetry metrics
  static Future<void> _reportTelemetry(String deviceId) async {
    try {
      await http.post(
        Uri.parse('${_UpdateConfig.apiBaseUrl}/updates/telemetry'),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: jsonEncode({
          'app_id': _UpdateConfig.appId,
          'device_id': deviceId,
          'version_name': _UpdateConfig.versionName,
          'current_patch': _UpdateConfig.currentPatch,
          'status': 'updated',
        }),
      ).timeout(const Duration(seconds: 10));
    } catch (_) {
      // Ignore telemetry failure
    }
  }

  static Future<String> _getDeviceId() async {
    const storage = FlutterSecureStorage();
    String? deviceId = await storage.read(key: 'device_id');
    if (deviceId == null) {
      deviceId = const Uuid().v4();
      await storage.write(key: 'device_id', value: deviceId);
    }
    return deviceId;
  }

  /// Optional method to manually send telemetry logs to your dashboard.
  static Future<void> sendLog(String level, String message) async {
    if (_UpdateConfig.apiBaseUrl.isEmpty) return;
    try {
      final deviceId = await _getDeviceId();
      await http.post(
        Uri.parse('${_UpdateConfig.apiBaseUrl}/telemetry/log'),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: jsonEncode({
          'app_id': _UpdateConfig.appId,
          'device_id': deviceId,
          'level': level,
          'message': message,
        }),
      );
    } catch (_) {}
  }

  static void _showUpdateDialog({
    required BuildContext context,
    required int patchNumber,
    required String downloadUrl,
    required String releaseNotes,
    required bool isMandatory,
  }) {
    showDialog(
      context: context,
      barrierDismissible: !isMandatory,
      builder: (context) => _UpdateDialog(
        patchNumber: patchNumber,
        downloadUrl: downloadUrl,
        releaseNotes: releaseNotes,
        isMandatory: isMandatory,
      ),
    );
  }
}

class _UpdateDialog extends StatefulWidget {
  final int patchNumber;
  final String downloadUrl;
  final String releaseNotes;
  final bool isMandatory;

  const _UpdateDialog({
    Key? key,
    required this.patchNumber,
    required this.downloadUrl,
    required this.releaseNotes,
    required this.isMandatory,
  }) : super(key: key);

  @override
  _UpdateDialogState createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _isDownloading = false;
  double _progress = 0.0;

  Future<void> _startDownload() async {
    setState(() {
      _isDownloading = true;
      _progress = 0.0;
    });

    try {
      final dir = await getTemporaryDirectory();
      final savePath = '${dir.path}/patch_${widget.patchNumber}.apk';
      
      await ApexCodePush.sendLog('info', 'Started downloading Patch #${widget.patchNumber}');

      final request = http.Request('GET', Uri.parse(widget.downloadUrl));
      final response = await http.Client().send(request);
      final contentLength = response.contentLength ?? 1;

      int bytesDownloaded = 0;
      final file = File(savePath);
      final sink = file.openWrite();

      await for (final chunk in response.stream) {
        sink.add(chunk);
        bytesDownloaded += chunk.length;
        setState(() {
          _progress = bytesDownloaded / contentLength;
        });
      }
      await sink.close();

      await ApexCodePush.sendLog('info', 'Finished downloading Patch #${widget.patchNumber}');

      final result = await OpenFilex.open(savePath);
      if (result.type != ResultType.done) {
        await ApexCodePush.sendLog('error', 'Problem parsing package or opening installer: ${result.message}');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to open installer: ${result.message}')),
          );
        }
      } else {
        await ApexCodePush.sendLog('info', 'Successfully launched installer for Patch #${widget.patchNumber}');
      }
    } catch (e) {
      await ApexCodePush.sendLog('error', 'Download failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Download failed. Please try again.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isDownloading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async => !widget.isMandatory,
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.system_update, color: Colors.blue),
            const SizedBox(width: 8),
            const Text('Update Available'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'A new patch (Update #${widget.patchNumber}) is ready to install.',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                widget.releaseNotes,
                style: const TextStyle(fontSize: 14),
              ),
            ),
            if (_isDownloading) ...[
              const SizedBox(height: 20),
              LinearProgressIndicator(value: _progress),
              const SizedBox(height: 8),
              Center(
                child: Text(
                  '${(_progress * 100).toStringAsFixed(1)}% downloaded',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (!widget.isMandatory && !_isDownloading)
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('LATER', style: TextStyle(color: Colors.grey)),
            ),
          ElevatedButton(
            onPressed: _isDownloading ? null : _startDownload,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blue,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: Text(
              _isDownloading ? 'DOWNLOADING...' : 'UPDATE NOW',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}
