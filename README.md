# X Downloader

A native Mac download manager for direct file links. Queue multiple files, follow a live speed graph, pause a transfer and pick it up again later.

[**Download X Downloader for Mac**](https://github.com/Rajesh-Royal/X-Downloader/releases/download/v1.0.1/X-Downloader-1.0.1-macOS-universal.zip) · [Releases and checksums](https://github.com/Rajesh-Royal/X-Downloader/releases)

Previously called SplitFetch. Quit the old app before opening X Downloader. Your queue, history and preferences carry over.

## Install

You need **macOS 14 Sonoma or later**, an Apple silicon or Intel Mac, an internet connection and enough space for your files. All runtime components ship with macOS. You don't need Python, Homebrew, FFmpeg, Xcode or an administrator account.

1. Sign in to GitHub with access to this private repository. Download and unzip the X Downloader universal ZIP.
2. Open **X Downloader**. The setup window lists requirements.
3. Choose **Install & Open** to install in `~/Applications`, or **Run Once** to try the app from its current location.

The release is ad hoc signed and has no Apple notarization. macOS may ask for approval or block a first launch. Verify the source and the ZIP checksum before opening. See [Apple’s guidance on safely opening apps](https://support.apple.com/en-us/102445). A managed Mac may require an administrator's approval. If a copy is already installed, the installer offers to open it and leaves it untouched.

## Download files

- Paste an HTTP or HTTPS file link, optionally enter a filename and choose a destination. The default is Downloads. Prefer HTTPS.
- For a batch, copy one link per line, click **Paste**, leave the filename empty and choose **Download all**.
- Choose **1–16 connections** per new file. Two files can run at once. The number refers to parallel requests. HTTP/2 can share a connection across requests.
- The card shows speed, time remaining, transfer progress, active requests and retries. Use **Log** for timestamped diagnostics. The app reports stalls after 8 seconds and retries an inactive request after 20 seconds. Transient failures get up to five retries with increasing delays.
- Closing the last window pauses transfers. On relaunch use **Resume all**. Completed files appear in **History** with Open, Finder and Copy SHA-256 controls. A name collision adds a numbered suffix. Removing a history entry keeps its file. Removing an unfinished transfer deletes its partial file.
- Use **X Downloader → Requirements and Help** to review setup information.

### Link and integrity limits

Use direct file links. Web pages, streaming playlists, browser sessions and DRM are outside the scope of the app. A site that returns a sign-in page may save that page instead of the intended file.

Parallel transfers require byte ranges and a strong ETag or Last-Modified date. X Downloader checks the Content-Range and file version on each request. Single-stream downloads restart from the beginning on resume. A changed source may require a fresh start. An expired signed URL needs a new link.

X Downloader checks byte counts, computes a SHA-256 digest and marks finished files with macOS download quarantine before publishing them. Compare the digest with the publisher's expected value when available. The digest alone cannot establish authenticity. Media files are handled like any other file, without decoding or transcoding.

### Local data

An unfinished download uses a hidden `.splitfetch-<id>.part` file in the chosen destination. Queue state and individual logs live under `~/Library/Application Support/SplitFetch/`. The queue includes the full URL for unfinished downloads, which can contain temporary access tokens. Treat that directory as private. Completed entries retain the host and file information. The app has no analytics or account service.

## Build and test from source

Use recent Apple Command Line Tools on macOS. The build uses Swift, SwiftUI, AppKit, URLSession and CryptoKit.

```sh
./Scripts/build.sh
./Scripts/test.sh
```

The build produces a universal app, ZIP and SHA256SUMS.txt under `build/`. To sign with your own Developer ID Application certificate, set the `SIGN_IDENTITY` environment variable when building. Notarization is a separate distribution step.

Only the developer test suite uses Python 3. It starts a temporary loopback HTTP fixture, tests real transfers against known data, and removes the fixture on exit. It covers concurrent requests, pause and relaunch, changed sources, retries, stalls, invalid ranges, redirects, single streams, empty files, duplicate filenames, macOS download quarantine and history removal.
