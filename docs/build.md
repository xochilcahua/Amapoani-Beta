# Build and test

You need an Apple Silicon Mac with macOS 15 or later and Xcode with Swift 6.

```sh
swift build
scripts/bundle-app.sh
open build/preview/Amapoani.app
```

The build has no Apple signature, so macOS asks for Accessibility again after each new build. To keep the permission, sign with a certificate from your keychain:

```sh
AMAPOANI_SIGN_IDENTITY="Your Certificate" scripts/bundle-app.sh
```

## Checks

```sh
swift test
python3 -m unittest discover -s tests/scripts
python3 -B -m unittest discover -s tests/acceptance -p 'test_*.py'
python3 scripts/check-no-comments.py --changed main
build/preview/Amapoani.app/Contents/MacOS/AHAMPO --self-test
```

Tests that need the real models are skipped when the models are missing. The self-test runs the app without a window, microphone or sound. To include the real models, add a folder and a recording:

```sh
build/preview/Amapoani.app/Contents/MacOS/AHAMPO --self-test --models <models folder> --audio <16 kHz recording.wav>
```

GitHub runs the checks on every push.
