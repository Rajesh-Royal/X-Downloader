<p align="center"><img src="Docs/AppIcon.png" width="96" alt=""></p>
<h1 align="center">X Downloader</h1>
<p align="center">A native macOS download manager for direct links, with parallel transfers, live speed graphs and resumable downloads.</p>
<p align="center"><a href="https://github.com/Rajesh-Royal/X-Downloader/releases/download/v1.0.1/X-Downloader-1.0.1-macOS-universal.zip"><strong>Download for Mac (universal ZIP)</strong></a> · <a href="https://github.com/Rajesh-Royal/X-Downloader/releases/latest">Release notes and SHA-256</a></p>

## Get started

**Requires macOS 14 Sonoma or later** on Apple silicon or Intel. All runtime components ship with macOS. No Python, Homebrew, FFmpeg or Xcode installation is needed.

1. Download and unzip the [Mac app](https://github.com/Rajesh-Royal/X-Downloader/releases/download/v1.0.1/X-Downloader-1.0.1-macOS-universal.zip).
2. Open **X Downloader**. Select **Install & Open** to copy it to `~/Applications`, or choose **Run Once** to try it in place.
3. Paste a direct file link, choose where to save it and click **Download**. The default destination is Downloads.

The app works with direct HTTP or HTTPS file links from any site that allows them. For example, use a direct MP4 link for a video. X post URLs, web pages, streaming playlists and browser sign-ins are unsupported. A sign-in page may be saved as a file if a link requires authentication.

> **First launch**<br>
> This build is ad hoc signed and has no Apple notarization. macOS may block it. Review [Apple’s guidance for opening downloaded apps](https://support.apple.com/en-us/102445) and verify the source before opening. To check that the download matches the release, save both the ZIP and `SHA256SUMS.txt` in the same folder and run `shasum -a 256 -c SHA256SUMS.txt` there.

Upgrading from **SplitFetch**? Quit the earlier app first. X Downloader keeps your queue, history and preferences.

## Manage downloads

| Action | How it works |
| --- | --- |
| Add a batch | Copy one URL per line, click **Paste**, leave the filename empty and choose **Download all**. |
| Adjust parallelism | Choose 1–16 parallel requests per file. Two files can run at once. Servers may limit the number of connections or the transfer rate. |
| Track progress | Each card shows a 30-second speed graph, bytes downloaded, time remaining, active requests and retries. |
| Pause and resume | Pause individual files or the whole queue. Closing the last window pauses transfers. Select **Resume all** after reopening the app. |
| Diagnose a stall | Click **Log** to see timestamps, range requests and errors. The app flags an idle request after 8 seconds and retries after 20 seconds. Transient failures get up to five retries with increasing delays. |
| Find a file | In **History**, open the file, reveal it in Finder or copy its SHA-256 checksum. Duplicate filenames receive a numbered suffix. |

### Resume and verification

Parallel transfers require byte ranges and a strong ETag or Last-Modified date. The app checks the returned range and file version before writing each part. If the source changes, a fresh download may be necessary. Single-stream downloads restart from the beginning on resume. Expired signed links require a new URL.

X Downloader checks byte counts, calculates SHA-256 and applies macOS download quarantine to finished files. Compare the checksum with one provided by the file publisher when available. A local checksum alone cannot establish authenticity. The app does not decode or transcode media.

### Privacy and storage

The app has no analytics or account service. Partial data stays in a hidden `.splitfetch-<id>.part` file in the destination folder. The queue and logs live in `~/Library/Application Support/SplitFetch/` for compatibility with older versions.

Unfinished entries include the full URL, which may contain temporary access tokens. Keep that folder private. Completed entries retain the host and file details. Removing a history entry deletes its log and leaves the saved file in place. Removing an unfinished download deletes its partial file and log.

## Build and test

Use recent Apple Command Line Tools on macOS. The app uses Swift, SwiftUI, AppKit, URLSession and CryptoKit.

```sh
git clone https://github.com/Rajesh-Royal/X-Downloader.git
cd X-Downloader
./Scripts/build.sh
./Scripts/test.sh
```

The build produces the universal app, ZIP and `SHA256SUMS.txt` under `build/`. To use your own Developer ID Application certificate, set the `SIGN_IDENTITY` environment variable before building. Notarization is a separate distribution step.

Only the developer tests require Python 3. They start a temporary loopback HTTP server, compare downloads with known data and remove the test files on exit. Tests cover parallel requests, pause and relaunch, changed sources, stalls, retries, invalid ranges, redirects, single streams, empty files, name collisions, quarantine and history removal.
