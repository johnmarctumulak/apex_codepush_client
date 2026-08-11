# ApexCodePush Client & Deployment Manager

A complete, all-in-one Flutter plugin and CLI deployment manager for Over-The-Air (OTA) APK updates through your Apex Hub Server (`https://apexcodepush.johnmarctumulak.com`). It features a premium Glassmorphism update modal, automated background telemetry metrics, and a GitHub Actions-styled deployment CLI.

---

## Features

- **Auto Update Prompt:** Automatically checks server for updates upon app launch and home screen routing.
- **Glassmorphism UI:** Modern interactive update modal with live progress tracking.
- **Direct APK Installation:** Seamlessly downloads and prompts users to install patch updates over-the-air.
- **Telemetry Reporting:** Silently tracks updated vs outdated devices on the Apex Hub Dashboard.
- **GitHub CLI-Style Deployment Manager:** One-command automated build, version injection, and server deployment.

---

## Installation

Add the following dependency to your `pubspec.yaml`:

```yaml
dependencies:
  apex_codepush_client:
    git:
      url: https://github.com/johnmarctumulak/apex_codepush_client.git
```

Run `flutter pub get` to install.

---

## Setup & Usage

### 1. Configure Credentials (`apex_codepush.yaml`)
In your Flutter project root, create `apex_codepush.yaml`:

```yaml
app_id: "YOUR-APP-ID"
api_key: "YOUR-API-KEY"
```

---

### 2. Initialize Update Checker in App
Call `ApexCodePush.checkForUpdate(context)` inside post-frame callbacks on startup (`LoginScreen`) and home dashboard (`HomeFactory`):

```dart
import 'package:flutter/material.dart';
import 'package:apex_codepush_client/apex_codepush_client.dart';

class HomeFactoryState extends State<HomeFactory> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ApexCodePush.checkForUpdate(context);
    });
  }
}
```

---

### 3. Deploy Updates using the Apex CLI

To deploy an OTA patch update, open your terminal in the Flutter project directory and run:

```bash
dart run apex_codepush_client:apex_codepush --type="patch" --notes="System improvements & bug fixes"
```

#### CLI Flags & Options:

| Flag / Option | Short | Description | Example |
| :--- | :--- | :--- | :--- |
| `--type` | `-t` | Deployment type (`patch` or `version`) | `--type="patch"` |
| `--notes` | `-n` | Release notes displayed in update modal | `--notes="Fix calculation bug"` |
| `--mandatory` | `-m` | Mark update as mandatory (cannot be dismissed) | `--mandatory` |
| `--help` | `-h` | Display usage information | `--help` |

#### Mandatory Update Example:
```bash
dart run apex_codepush_client:apex_codepush --type="patch" --mandatory --notes="Critical security update"
```

---

## Execution Pipeline Output

```text
========================================================
          ApexCodePush CLI - Deployment Manager
========================================================

[1/5] CLEANING    Cleaning workspace (flutter clean)...
[1/5] DONE        Workspace cleaned successfully.

[2/5] DEPENDENCY  Fetching Flutter packages (flutter pub get)...
[2/5] DONE        Packages fetched successfully.

[3/5] METADATA    Querying server for next patch number...
[3/5] TARGET      Target patch number initialized: #16 (v1.0.0)

[4/5] BUILD       Building android release binary (1.0.0)...
[4/5] DONE        Release binary created successfully.

[5/5] UPLOAD      Deploying Patch #16 (patch) to Apex Server...
                  Target Endpoint: https://apexcodepush.johnmarctumulak.com/api/updates/upload

========================================================
           DEPLOYMENT COMPLETE (HTTP 201)
========================================================
Patch Number  : #16
Version Target: v1.0.0
Platform      : android
Type          : patch
Mandatory     : false
Notes         : System improvements & bug fixes
========================================================
```
