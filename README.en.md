# Plot Calculator / 剧情计算器

[中文说明](README.md) · [Download Android APK](https://github.com/duyingg/plot_calculator/releases/latest) · [Issues](https://github.com/duyingg/plot_calculator/issues)

A local-first Flutter writing workbench for custom calculators, story graphs, character relationships, knowledge notes, and manuscript analysis.

## Features

- Organize custom tools and transparent folders on the home screen.
- Define calculator variables and formulas, reuse previous settings, and work with sequence templates.
- Build branching and merging plot graphs with main-story, hidden-story, and foreshadowing modes. Keep independent graphs and isolated ideas.
- Explore character relationships around a focused character and edit relationship labels in both directions.
- Search knowledge and inspiration libraries, import TXT or DOCX notes, and link notes to events or characters.
- Analyze manuscript length, paragraphs, dialogue, sentence length, punctuation, and word frequency locally. Copy or export reports.
- Manage multiple novels and export/import local JSON backups.

## Downloads

The first public release is Android **1.3.8**, build **30**. The APK includes ARMv7, ARM64, and x86_64. Get the APK and `SHA256SUMS.txt` from [Releases](https://github.com/duyingg/plot_calculator/releases/latest).

The published APK uses the existing local test certificate and a release build. Back up your novels before installing a differently signed build or clearing app data.

An iOS platform project and Codemagic Ad Hoc configuration are included. iOS signing/build verification is still in progress. Signing credentials must be supplied through Codemagic, using your own authorized certificate and provisioning profile.

## Build

The existing project uses Flutter **3.47.0**, Dart **3.13.0**, JDK **21**, Android SDK **36**, and Gradle **9.1.0**. Keep the committed dependency lock file.

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

The APK is generated at `build/app/outputs/flutter-apk/app-release.apk`. For Windows, the existing `scripts/build.ps1` accepts `-FlutterSdk`, `-DependencyRoot`, and `-AndroidSdk`. It uses cached dependencies with offline resolution, so populate the caches before using that script on a fresh machine.

```powershell
.\scripts\build.ps1 -Target check -FlutterSdk 'D:\path\to\flutter'
.\scripts\build.ps1 -Target test -FlutterSdk 'D:\path\to\flutter'
.\scripts\build.ps1 -Target android -FlutterSdk 'D:\path\to\flutter'
```

For iOS, use macOS with Xcode and the configured Flutter version. The current signing configuration targets `cn.storyatelier.plotCalculator`. Configure the certificate/profile references from `codemagic.yaml` in Codemagic before running the workflow. Forks must update signing settings and validation identifiers for their own developer account.

## Source structure

| Path | Responsibility |
| --- | --- |
| `lib/main.dart`, `lib/projects.dart` | App entry, navigation, settings, novel management, backups |
| `lib/tools.dart` | Home layout, folders, tool editing, knowledge libraries |
| `lib/graph.dart` | Plot/relationship canvases, connections, selection, undo/redo |
| `lib/expression.dart`, `lib/workbenches.dart` | Formula evaluation and numerical workbenches |
| `lib/manuscript.dart` | TXT/DOCX extraction and manuscript analysis |
| `lib/domain.dart`, `lib/store.dart` | Business data, validation, migrations, persistence |
| `test/` | Domain, workbench, regression, and UI tests |

## Data and known limitations

Personal content is stored locally. Clearing app/browser storage removes that local data. Export backups from the app to move or preserve your work.

Backup import currently limits JSON files to 25 MiB, while full export does not enforce the same limit. Export large collections one novel at a time and check file sizes before relying on a backup.

Physical Android-device checks and large-canvas performance measurements remain to be completed. The initial APK was previously checked with an Android emulator.

## License

Original project code and documentation are available under the [MIT License](LICENSE). Fonts, dictionaries, and other third-party content retain their own notices. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
