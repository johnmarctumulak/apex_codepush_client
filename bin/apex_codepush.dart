import 'dart:io';
import 'dart:convert';
import 'package:args/args.dart';
import 'package:http/http.dart' as http;
import 'package:yaml/yaml.dart';

void main(List<String> arguments) async {
  print('========================================================');
  print('       ApexCodePush CLI - Flutter Deployment Tool');
  print('========================================================\n');

  final parser = ArgParser()
    ..addOption('app-id', abbr: 'i', help: 'Your App ID from the Dashboard')
    ..addOption('api-key', abbr: 'k', help: 'Your API Secret Token from the Dashboard')
    ..addOption('server-url', abbr: 'u', help: 'Your ApexCodePush server upload URL', defaultsTo: 'https://apexcodepush.johnmarctumulak.com/api/updates/upload')
    ..addOption('platform', abbr: 'p', help: 'Target platform to build (android, ios)', defaultsTo: 'android', allowed: ['android', 'ios'])
    ..addOption('type', abbr: 't', help: 'Type of deployment (patch, version)', defaultsTo: 'patch', allowed: ['patch', 'version'])
    ..addOption('notes', abbr: 'n', help: 'Release notes for this patch', defaultsTo: 'Auto-deployed via ApexCodePush CLI')
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Print this usage information.');

  ArgResults argResults;
  try {
    argResults = parser.parse(arguments);
  } catch (e) {
    print('Error: ${e.toString()}\n');
    print('Usage: dart run apex_codepush [options]');
    print(parser.usage);
    exit(1);
  }

  if (argResults['help'] as bool) {
    print('Usage: dart run apex_codepush [options]');
    print(parser.usage);
    exit(0);
  }

  String? appId = argResults['app-id'] as String?;
  String? apiKey = argResults['api-key'] as String?;
  final serverUrl = argResults['server-url'] as String;
  final platform = argResults['platform'] as String;
  final type = argResults['type'] as String;
  final notes = argResults['notes'] as String;

  // Check for apex_codepush.yaml
  final configFile = File('apex_codepush.yaml');
  if (await configFile.exists()) {
    final configContent = await configFile.readAsString();
    final doc = loadYaml(configContent);
    appId ??= doc['app_id']?.toString();
    apiKey ??= doc['api_key']?.toString();
  }

  if (appId == null || apiKey == null) {
    print('Error: App ID and API Key are required.');
    print('Provide them via CLI args (--app-id="..." --api-key="...") OR create an apex_codepush.yaml file.');
    exit(1);
  }

  // 1. Clean old build files
  stdout.write('⏳ [1/4] Cleaning old build files (flutter clean)...');
  var cleanResult = await Process.run('flutter', ['clean'], runInShell: true);
  if (cleanResult.exitCode != 0) {
    print('\n❌ Error during flutter clean:\n${cleanResult.stderr}');
    exit(cleanResult.exitCode);
  }
  print('\r✅ [1/4] Cleaned old build files.                 ');

  // 2. Fetch packages
  stdout.write('⏳ [2/4] Fetching Flutter packages (flutter pub get)...');
  var pubGetResult = await Process.run('flutter', ['pub', 'get'], runInShell: true);
  if (pubGetResult.exitCode != 0) {
    print('\n❌ Error during flutter pub get:\n${pubGetResult.stderr}');
    exit(pubGetResult.exitCode);
  }
  print('\r✅ [2/4] Fetched Flutter packages.                    ');

  // 3. Build release
  print('⏳ [3/4] Building $platform release...');
  String buildCommand = platform == 'android' ? 'apk' : 'ios';
  // Extract version name first
  String versionName = '1.0.0';
  final pubspecFile = File('pubspec.yaml');
  if (await pubspecFile.exists()) {
    final pubspecContent = await pubspecFile.readAsString();
    final doc = loadYaml(pubspecContent);
    if (doc['version'] != null) {
      String fullVersion = doc['version'].toString();
      versionName = fullVersion.split('+')[0];
    }
  } else {
    print('\n[WARNING] pubspec.yaml not found in current directory. Defaulting to version 1.0.0');
  }

  // Extract base URL from server URL
  String baseUrl = serverUrl;
  if (baseUrl.endsWith('/updates/upload')) {
    baseUrl = baseUrl.substring(0, baseUrl.length - '/updates/upload'.length);
  }

  // Fetch the next patch number from the server before building
  int nextPatchNumber = 1;
  try {
    print('⏳ [3/5] Querying server for next patch number...');
    final checkRes = await http.post(
      Uri.parse('$baseUrl/updates/check'),
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: '{"app_id":"$appId","version_name":"$versionName","platform":"$platform","current_patch":0}',
    );
    if (checkRes.statusCode == 200) {
      final data = jsonDecode(checkRes.body);
      if (data['update_available'] == true) {
        nextPatchNumber = (data['patch_number'] as int) + 1;
      }
    }
  } catch (e) {
    print('[WARNING] Could not get next patch number, defaulting to 1');
  }
  print('\r✅ [3/5] Next patch will be #$nextPatchNumber.                ');

  // 4. Build release
  print('⏳ [4/5] Building $platform release...');
  var buildProcess = await Process.start('flutter', [
    'build', buildCommand, '--release',
    '--no-tree-shake-icons',
    '--dart-define=APEX_APP_ID=$appId',
    '--dart-define=APEX_API_URL=$baseUrl',
    '--dart-define=APEX_VERSION_NAME=$versionName',
    '--dart-define=APEX_PLATFORM=$platform',
    '--dart-define=APEX_CURRENT_PATCH=$nextPatchNumber',
  ], runInShell: true);
  stdout.addStream(buildProcess.stdout);
  stderr.addStream(buildProcess.stderr);
  
  int buildExitCode = await buildProcess.exitCode;
  if (buildExitCode != 0) {
    print('❌ Error during build. Aborting deployment.');
    exit(buildExitCode);
  }
  print('✅ [3/4] Built $platform release successfully.');

  // Find the generated file
  File? buildFile;
  if (platform == 'android') {
    buildFile = File('build/app/outputs/flutter-apk/app-release.apk');
  } else if (platform == 'ios') {
    // Note: Standard iOS IPA location if flutter build ipa is used.
    buildFile = File('build/ios/ipa/Runner.ipa'); 
  }

  if (buildFile == null || !await buildFile.exists()) {
    print('\n[ERROR] Build file not found at expected path: ${buildFile?.path}');
    exit(1);
  }

  // 4. Upload to Server
  print('⏳ [4/4] Uploading v$versionName ($type) to ApexCodePush Server...');
  print('Target: $serverUrl');

  var request = http.MultipartRequest('POST', Uri.parse(serverUrl));
  request.fields['app_id'] = appId;
  request.fields['api_key'] = apiKey;
  request.fields['version_name'] = versionName;
  request.fields['platform'] = platform;
  request.fields['type'] = type;
  request.fields['release_notes'] = notes;

  request.files.add(await http.MultipartFile.fromPath('patch_file', buildFile.path));

  try {
    var streamedResponse = await request.send();
    var response = await http.Response.fromStream(streamedResponse);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      print('\n✅======================================================');
      print('   DEPLOYMENT SUCCESSFUL! (HTTP ${response.statusCode})');
      print('========================================================');
      print('Response: ${response.body}\n');
    } else {
      print('\n❌ [ERROR] Deployment failed with HTTP ${response.statusCode}');
      print('Response: ${response.body}');
      exit(1);
    }
  } catch (e) {
    print('\n[ERROR] Network error during upload: $e');
    exit(1);
  }
}
