library apex_codepush_client;

import 'dart:io';
import 'dart:ui';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:uuid/uuid.dart';
import 'package:path_provider/path_provider.dart';

/// Configuration constants for the Apex CodePush update service.
class _UpdateConfig {
  static const String appId = String.fromEnvironment('APEX_APP_ID');
  static const String apiBaseUrl = String.fromEnvironment('APEX_API_URL', defaultValue: 'https://apexcodepush.johnmarctumulak.com/api');
  static const String versionName = String.fromEnvironment('APEX_VERSION_NAME', defaultValue: '1.0.0');
  static const String platform = String.fromEnvironment('APEX_PLATFORM', defaultValue: 'android');
  static const int currentPatch = int.fromEnvironment('APEX_CURRENT_PATCH', defaultValue: 0);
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

    final deviceDetails = await _getDeviceInfo();
    final currentPatch = await _getCurrentPatch();

    // Fire-and-forget telemetry report
    _reportTelemetry(deviceDetails, currentPatch);

    try {
      final response = await http
          .post(
            Uri.parse('${_UpdateConfig.apiBaseUrl}/updates/check'),
            headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
            body: jsonEncode({
              'app_id': _UpdateConfig.appId,
              'version_name': _UpdateConfig.versionName,
              'platform': _UpdateConfig.platform,
              'current_patch': currentPatch,
              'device_id': deviceDetails['device_id'],
              'device_model': deviceDetails['device_model'],
              'os_version': deviceDetails['os_version'],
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
        type: data['type'] ?? 'patch',
        downloadUrl: data['download_url'],
        releaseNotes: data['release_notes'] ?? 'Performance improvements and bug fixes.',
        isMandatory: data['is_mandatory'] == true,
      );
    } catch (_) {
      // Silently ignore network errors — update check is non-critical
    }
  }

  /// Sends a background ping to the server to update device telemetry metrics
  static Future<void> _reportTelemetry(Map<String, String> deviceDetails, int currentPatch) async {
    try {
      await http.post(
        Uri.parse('${_UpdateConfig.apiBaseUrl}/updates/telemetry'),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: jsonEncode({
          'app_id': _UpdateConfig.appId,
          'device_id': deviceDetails['device_id'],
          'device_model': deviceDetails['device_model'],
          'os_version': deviceDetails['os_version'],
          'version_name': _UpdateConfig.versionName,
          'current_patch': currentPatch,
          'status': 'updated',
        }),
      ).timeout(const Duration(seconds: 10));
    } catch (_) {
      // Ignore telemetry failure
    }
  }

  /// Retrieves stable device identifier and model info (persists across reinstallation)
  static Future<Map<String, String>> _getDeviceInfo() async {
    const storage = FlutterSecureStorage();
    String? deviceId = await storage.read(key: 'device_id');
    String deviceModel = 'Android Device';
    String osVersion = 'Android';

    try {
      final deviceInfoPlugin = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final androidInfo = await deviceInfoPlugin.androidInfo;
        deviceModel = '${androidInfo.manufacturer} ${androidInfo.model}'.trim();
        osVersion = 'Android ${androidInfo.version.release} (SDK ${androidInfo.version.sdkInt})';
        
        // Generate persistent hardware-based ID if not already saved
        if (deviceId == null || deviceId.isEmpty) {
          deviceId = 'android_${androidInfo.id}_${androidInfo.fingerprint.hashCode.toRadixString(16)}';
          await storage.write(key: 'device_id', value: deviceId);
        }
      }
    } catch (_) {
      if (deviceId == null || deviceId.isEmpty) {
        deviceId = const Uuid().v4();
        try {
          await storage.write(key: 'device_id', value: deviceId);
        } catch (_) {}
      }
    }

    return {
      'device_id': deviceId ?? const Uuid().v4(),
      'device_model': deviceModel,
      'os_version': osVersion,
    };
  }

  static Future<int> _getCurrentPatch() async {
    try {
      const storage = FlutterSecureStorage();
      String? patchStr = await storage.read(key: 'current_patch');
      int savedPatch = patchStr != null ? int.tryParse(patchStr) ?? 0 : 0;
      
      if (_UpdateConfig.currentPatch > savedPatch) {
        try {
          await storage.write(key: 'current_patch', value: _UpdateConfig.currentPatch.toString());
        } catch (_) {}
        return _UpdateConfig.currentPatch;
      }
      
      return savedPatch > 0 ? savedPatch : _UpdateConfig.currentPatch;
    } catch (_) {
      return _UpdateConfig.currentPatch;
    }
  }

  /// Optional method to manually send telemetry logs to your dashboard.
  static Future<void> sendLog(String level, String message) async {
    if (_UpdateConfig.apiBaseUrl.isEmpty) return;
    try {
      final deviceDetails = await _getDeviceInfo();
      await http.post(
        Uri.parse('${_UpdateConfig.apiBaseUrl}/telemetry/log'),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: jsonEncode({
          'app_id': _UpdateConfig.appId,
          'device_id': deviceDetails['device_id'],
          'level': level,
          'message': message,
        }),
      );
    } catch (_) {}
  }

  static void _showUpdateDialog({
    required BuildContext context,
    required int patchNumber,
    required String type,
    required String downloadUrl,
    required String releaseNotes,
    required bool isMandatory,
  }) {
    showDialog(
      context: context,
      barrierDismissible: !isMandatory,
      builder: (context) => _UpdateDialog(
        patchNumber: patchNumber,
        type: type,
        downloadUrl: downloadUrl,
        releaseNotes: releaseNotes,
        isMandatory: isMandatory,
      ),
    );
  }
}

class _UpdateDialog extends StatefulWidget {
  final int patchNumber;
  final String type;
  final String downloadUrl;
  final String releaseNotes;
  final bool isMandatory;

  const _UpdateDialog({
    Key? key,
    required this.patchNumber,
    required this.type,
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
        const storage = FlutterSecureStorage();
        await storage.write(key: 'current_patch', value: widget.patchNumber.toString());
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
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.15),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Colors.white.withOpacity(0.3), width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.2),
                    blurRadius: 20,
                    spreadRadius: -5,
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Icon header
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.1),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      widget.type == 'version' ? Icons.rocket_launch_rounded : Icons.system_update_rounded,
                      color: Colors.white,
                      size: 32,
                    ),
                  ),
                  const SizedBox(height: 20),
                  // Title
                  Text(
                    widget.type == 'version' ? 'New Version Available' : 'Update Available',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.2,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  // Body
                  Text(
                    widget.type == 'version'
                        ? 'A new version of the app is available. Please update to enjoy the latest features and improvements.'
                        : 'A new patch (Update #${widget.patchNumber}) is ready to install.',
                    style: TextStyle(color: Colors.white.withOpacity(0.8), fontSize: 14, height: 1.5),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  // Release Notes
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white.withOpacity(0.1)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'RELEASE NOTES',
                          style: TextStyle(
                            color: Colors.white54,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 2,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          widget.releaseNotes,
                          style: const TextStyle(color: Colors.white, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  
                  // Progress Bar
                  if (_isDownloading) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: LinearProgressIndicator(
                        value: _progress,
                        backgroundColor: Colors.white.withOpacity(0.1),
                        valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                        minHeight: 6,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${(_progress * 100).toStringAsFixed(1)}% downloaded',
                      style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.6)),
                    ),
                    const SizedBox(height: 20),
                  ],

                  // Actions
                  Row(
                    children: [
                      if (!widget.isMandatory && !_isDownloading)
                        Expanded(
                          child: TextButton(
                            onPressed: () => Navigator.pop(context),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            child: Text(
                              'LATER',
                              style: TextStyle(color: Colors.white.withOpacity(0.6), fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                      if (!widget.isMandatory && !_isDownloading) const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton(
                          onPressed: _isDownloading ? null : _startDownload,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: const Color(0xFF1A237E), // Theme color
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            elevation: 5,
                            shadowColor: Colors.black.withOpacity(0.3),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          child: Text(
                            _isDownloading ? 'DOWNLOADING...' : 'UPDATE NOW',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, letterSpacing: 1),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
