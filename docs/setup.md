# Install and set up Amapoani

Version 2.0 needs an Apple Silicon Mac with macOS 15 or later. Internet access is needed once, to download the speech models. Reading and dictation then run on your Mac.

## Install

[Build version 2.0 from source](build.md), then copy `Amapoani.app` to **Applications**. The disk images under [Releases](https://github.com/xochilcahua/Amapoani-Beta/releases) are older betas of version 1.

Builds are not notarized by Apple. If macOS cannot check the app, open **System Settings → Privacy & Security** and choose **Open Anyway** next to Amapoani. [Apple’s instructions](https://support.apple.com/en-us/102445)

## Get the speech models

On first launch, Amapoani opens **Settings → Models**. Download both:

| Model | Used for | Size |
| --- | --- | --- |
| Kokoro v3 | Reading aloud | about 250 MB |
| Parakeet Ultra | Dictation | about 600 MB |

The first preparation takes a while, because macOS adapts the models to your Mac. They are kept in `~/Library/Application Support/Local Speech Models`, which you can change in Settings.

## Permissions

- **Accessibility** lets Amapoani read the selected text and insert dictated words. **Settings → Access** shows the status.
- **Microphone** is asked for on your first dictation.

macOS ties these permissions to the app’s signature. A build without a fixed certificate can ask again after each update; see [build and test](build.md).

## Update or remove

Quit Amapoani from its menu-bar icon, then replace the copy in **Applications**. Settings and models stay.

To remove it, quit it and move **Amapoani.app** to the Trash. The models folder can be deleted too, unless another app uses it.

Next: [using Amapoani](guide.md).
