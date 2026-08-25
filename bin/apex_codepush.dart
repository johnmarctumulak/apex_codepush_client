import 'dart:io';
import 'dart:convert';
import 'package:args/args.dart';
import 'package:http/http.dart' as http;
import 'package:yaml/yaml.dart';

void main(List<String> arguments) async {
  print('========================================================');
  print('          ApexCodePush CLI - Deployment Manager');
  print('========================================================\n');

  final parser = ArgParser()
    ..addOption('app-id', abbr: 'i', help: 'Your App ID from the Dashboard')
    ..addOption('api-key', abbr: 'k', help: 'Your API Secret Token from the Dashboard')
    ..addOption('server-url', abbr: 'u', help: 'Your ApexCodePush server upload URL', defaultsTo: 'https://apexcodepush.johnmarctumulak.com/api/updates/upload')
    ..addOption('platform', abbr: 'p', help: 'Target platform to build (android, ios)', defaultsTo: 'android', allowed: ['android', 'ios'])
    ..addOption('type', abbr: 't', help: 'Type of deployment (patch, version)', defaultsTo: 'patch', allowed: ['patch', 'version'])
    ..addOption('notes', abbr: 'n', help: 'Release notes for this patch', defaultsTo: 'Auto-deployed via ApexCodePush CLI')
    ..addFlag('mandatory', abbr: 'm', negatable: false, help: 'Mark this patch as mandatory (cannot be dismissed by user)')
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Print this usage information.');

  ArgResults argResults;
  try {
    argResults = parser.parse(arguments);
  } catch (e) {
    print('[ERROR] Invalid arguments: ${e.toString()}\n');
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
  final isMandatory = argResults['mandatory'] as bool;

  // Check for apex_codepush.yaml
  final configFile = File('apex_codepush.yaml');
  if (await configFile.exists()) {
    final configContent = await configFile.readAsString();
    final doc = loadYaml(configContent);
    appId ??= doc['app_id']?.toString();
    apiKey ??= doc['api_key']?.toString();
  }

  if (appId == null || apiKey == null) {
    print('[ERROR] App ID and API Key are required.');
    print('Provide them via CLI args (--app-id="..." --api-key="...") OR create an apex_codepush.yaml file.');
    exit(1);
  }

  // 1. Clean old build files
  print('[1/5] CLEANING    Cleaning workspace (flutter clean)...');
  var cleanResult = await Process.run('flutter', ['clean'], runInShell: true);
  if (cleanResult.exitCode != 0) {
    print('\n[ERROR] flutter clean failed:\n${cleanResult.stderr}');
    exit(cleanResult.exitCode);
  }
  print('[1/5] DONE        Workspace cleaned successfully.');

  // 2. Fetch packages
  print('[2/5] DEPENDENCY  Fetching Flutter packages (flutter pub get)...');
  var pubGetResult = await Process.run('flutter', ['pub', 'get'], runInShell: true);
  if (pubGetResult.exitCode != 0) {
    print('\n[ERROR] flutter pub get failed:\n${pubGetResult.stderr}');
    exit(pubGetResult.exitCode);
  }
  print('[2/5] DONE        Packages fetched successfully.');

  // Extract version name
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
    print('[WARNING] pubspec.yaml not found in current directory. Defaulting to version 1.0.0');
  }

  // Extract base URL from server URL
  String baseUrl = serverUrl;
  if (baseUrl.endsWith('/updates/upload')) {
    baseUrl = baseUrl.substring(0, baseUrl.length - '/updates/upload'.length);
  }

  // 3. Query next patch number
  print('[3/5] METADATA    Querying server for next patch number...');
  int nextPatchNumber = 1;
  try {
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
  } catch (_) {
    print('[WARNING] Could not connect to patch registry, defaulting to Patch #1.');
  }
  print('[3/5] TARGET      Target patch number initialized: #$nextPatchNumber (v$versionName)');

  // 4. Build release
  print('[4/5] BUILD       Building $platform release binary ($versionName)...');
  String buildCommand = platform == 'android' ? 'apk' : 'ios';
  var buildProcess = await Process.start('flutter', [
    'build', buildCommand, '--release', '--target-platform', 'android-arm64,android-x64',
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
    print('\n[ERROR] Build failed with exit code $buildExitCode. Aborting deployment.');
    exit(buildExitCode);
  }
  print('[4/5] DONE        Release binary created successfully.');

  // Find generated file
  File? buildFile;
  if (platform == 'android') {
    buildFile = File('build/app/outputs/flutter-apk/app-release.apk');
  } else if (platform == 'ios') {
    buildFile = File('build/ios/ipa/Runner.ipa'); 
  }

  if (buildFile == null || !await buildFile.exists()) {
    print('\n[ERROR] Target binary file missing at: ${buildFile?.path}');
    exit(1);
  }

  // 5. Upload to Server
  print('[5/5] UPLOAD      Deploying Patch #$nextPatchNumber ($type) to Apex Server...');
  print('                  Target Endpoint: $serverUrl');

  var request = http.MultipartRequest('POST', Uri.parse(serverUrl));
  request.fields['app_id'] = appId;
  request.fields['api_key'] = apiKey;
  request.fields['version_name'] = versionName;
  request.fields['platform'] = platform;
  request.fields['type'] = type;
  request.fields['release_notes'] = notes;
  request.fields['is_mandatory'] = isMandatory ? '1' : '0';

  request.files.add(await http.MultipartFile.fromPath('patch_file', buildFile.path));

  try {
    var streamedResponse = await request.send();
    var response = await http.Response.fromStream(streamedResponse);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      print('\n========================================================');
      print('           DEPLOYMENT COMPLETE (HTTP ${response.statusCode})');
      print('========================================================');
      print('Patch Number  : #$nextPatchNumber');
      print('Version Target: v$versionName');
      print('Platform      : $platform');
      print('Type          : $type');
      print('Mandatory     : $isMandatory');
      print('Notes         : $notes');
      print('========================================================\n');
    } else {
      print('\n[ERROR] Deployment rejected by server (HTTP ${response.statusCode})');
      print('Response: ${response.body}');
      exit(1);
    }
  } catch (e) {
    print('\n[ERROR] Network error during patch deployment: $e');
    exit(1);
  }
}
