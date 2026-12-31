# My Notes

My Notes is a Flutter notebook app for Android. Write by hand, convert handwriting to text, record audio, and export pages as PDFs.

## Run on Android

Use Flutter with Dart 3.12.2 or later in the 3.x series and an Android device or emulator running API 24 or later.

```sh
flutter pub get
flutter run
```

Run the test suite with `flutter test`.

## Release builds

Configure `storeFile`, `storePassword`, `keyAlias`, and `keyPassword` in a local `android/key.properties` file. Relative keystore paths resolve from the `android` directory. Keep the keystore and passwords private.

```sh
flutter build apk --release --obfuscate --split-debug-info=release-symbols/1.0.29-30
```

Use a separate symbols directory for each build and keep it with the matching R8 mapping file for crash reports.
