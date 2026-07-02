# ApexCodePush Client

A complete, all-in-one Flutter plugin and CLI tool for managing and distributing Over-The-Air (OTA) APK updates through your own Apex Hub Server. It features a beautiful, premium Glassmorphism update modal and background telemetry reporting to track how many of your users have successfully updated.

## Features
- **Auto Update Prompt:** Automatically checks the server for updates when the app starts.
- **Premium Glassmorphism UI:** A sleek, modern dialog matching premium app aesthetics.
- **Direct APK Installation:** Downloads the latest `.apk` release and prompts the user to install it seamlessly.
- **Telemetry:** Silently reports the device's current patch level to your dashboard.
- **Bundled Deployment CLI:** A built-in command-line tool that auto-injects version/patch numbers, builds your release APK, and deploys it directly to your server in one command.

---

## Installation

Add the following to your `pubspec.yaml` (using your GitHub git URL):

```yaml
dependencies:
  apex_codepush_client:
    git:
      url: https://github.com/johnmarctumulak/apex_codepush_client.git
```

Run `flutter pub get` to install the package.

---

## Setup & Usage

### 1. Configure the CLI (`apex_codepush.yaml`)
In the root directory of your Flutter app (where your `pubspec.yaml` is), create a file named `apex_codepush.yaml`. Add your App ID and API Key from your Apex Hub Dashboard:

```yaml
# apex_codepush.yaml
app_id: "YOUR-APP-ID"
api_key: "YOUR-API-KEY"
```

### 2. Initialize the Update Checker in your App
In your main screen or startup widget (e.g., `main.dart`, `LoginScreen`, or `SplashScreen`), call the update checker inside `initState`.

```dart
import 'package:flutter/material.dart';
import 'package:apex_codepush_client/apex_codepush_client.dart';

class MyAppScreen extends StatefulWidget {
  @override
  _MyAppScreenState createState() => _MyAppScreenState();
}

class _MyAppScreenState extends State<MyAppScreen> {
  @override
  void initState() {
    super.initState();
    // Check for updates when the screen loads
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ApexCodePush.checkForUpdate(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('My App')),
      body: Center(child: Text('Welcome to the App!')),
    );
  }
}
```

### 3. Deploy Updates using the CLI
**IMPORTANT:** Do NOT use the standard `flutter build apk` command to build your app for production. 
The `apex_codepush_client` relies on environment variables (like your `APEX_APP_ID` and `APEX_CURRENT_PATCH`) to know which updates to download and what version it currently is. 

Instead, use the bundled **ApexCodePush CLI**.

Open your terminal in your Flutter project directory and run:

```bash
dart run apex_codepush_client:apex_codepush --type="version"
```

**What the CLI does automatically:**
1. Cleans old builds (`flutter clean`).
2. Fetches dependencies (`flutter pub get`).
3. Queries your server for the *next* patch number to prevent infinite update loops.
4. Builds your Flutter Android release (`flutter build apk`) and injects the patch number and App ID seamlessly.
5. Uploads the generated APK directly to your Apex Hub Server.

### Optional CLI Arguments
You can also pass arguments directly instead of using `apex_codepush.yaml`:
```bash
dart run apex_codepush_client:apex_codepush \
  --app-id="YOUR_ID" \
  --api-key="YOUR_SECRET" \
  --type="patch" \
  --notes="Fixed login bug"
```

---

## How it works
1. When you run the CLI, it builds your APK with `--dart-define=APEX_CURRENT_PATCH=X` so the APK knows exactly what version it is.
2. The CLI uploads this APK to your server.
3. When a user opens your app, `checkForUpdate` sends their current patch number to your Apex Hub server.
4. The server checks if a higher patch number exists for this app version.
5. If an update exists, a premium Glassmorphism popup dialog is shown to the user.
6. The user clicks "Update", the package downloads the `.apk`, and launches the Android Package Installer automatically.
7. Upon successful installation, the new APK takes over, knowing it is the latest patch.
