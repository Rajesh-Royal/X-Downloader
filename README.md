<p align="center"><img src="Assets/AppIcon.png" width="116" alt="X Downloader icon with a black X and a download badge in the lower-right corner"></p>
<h1 align="center">X Downloader</h1>
<p align="center"><strong>For educational purposes only</strong></p>

X Downloader is a macOS project for studying media previews, parallel file transfers and download queues. It is independent of X Corp. and FxTwitter. Neither service sponsors or endorses this project.

> [!IMPORTANT]
> The [X Downloader Educational Use License](LICENSE) permits **noncommercial learning, teaching and research only**. Commercial use and other uses require separate written permission. If you share a copy or modification, include the license and copyright notice, identify your changes and keep the same terms.
>
> Only access, download or share media you are authorized to use in that way. A public link alone does not grant permission. Respect copyright, privacy and the terms of each service, including [X’s Terms of Service](https://x.com/en/tos). Do not bypass access controls or use the app for unauthorized scraping.

<p align="center"><a href="https://github.com/Rajesh-Royal/X-Downloader/releases/download/v1.1.2/X-Downloader-1.1.2-macOS-universal.zip"><strong>Download for Mac (universal ZIP)</strong></a> · <a href="#if-macos-blocks-the-first-launch">First launch help</a> · <a href="https://github.com/Rajesh-Royal/X-Downloader/releases/latest">Release notes and SHA-256</a></p>

## Get started

**Requires macOS 14 Sonoma or later** on Apple silicon or Intel. All runtime components ship with macOS. No Python, Homebrew, FFmpeg or Xcode installation is needed.

1. Download and unzip the [Mac app](https://github.com/Rajesh-Royal/X-Downloader/releases/download/v1.1.2/X-Downloader-1.1.2-macOS-universal.zip). Double-click **X Downloader**. If you see **“X Downloader” Not Opened**, follow the [first launch steps](#if-macos-blocks-the-first-launch) below.
2. Select **Install & Open** to copy it to `~/Applications`, or choose **Run Once** to try it in place.
3. Paste a public X post or direct file URL with **⌘V** or **Paste**. The review window opens automatically. Select your files, choose a queue and click **Download** or **Queue for later**.

Already installed? Quit the earlier version and replace the app in `~/Applications` with the unzipped copy. Your queue, history and preferences carry over from X Downloader or SplitFetch.

### If macOS blocks the first launch

X Downloader 1.1.2 is signed locally (ad hoc) and hasn’t been notarized by Apple. Only continue if you trust the [official release](https://github.com/Rajesh-Royal/X-Downloader/releases/tag/v1.1.2) and have verified your download. [Stop if macOS reports malware or damage](https://support.apple.com/en-us/102445).

1. If Apple says it **could not verify** X Downloader, click **Done**.
2. Open **System Settings → Privacy & Security** and scroll to **Security**.
3. Find **X Downloader** and click **Open Anyway**. On some macOS versions, click **Open** first.
4. Confirm **Open** and authenticate if asked. Then choose **Install & Open** or **Run Once**.

**Can’t find Open Anyway?** [Since macOS 15 Sequoia](https://developer.apple.com/news/?id=saqachfa), approval is in System Settings. The option appears for [about an hour](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac) after a blocked attempt. If it has expired, try opening the app again.

<details>
<summary>How to verify the ZIP</summary>

Save [SHA256SUMS.txt](https://github.com/Rajesh-Royal/X-Downloader/releases/download/v1.1.2/SHA256SUMS.txt) beside the original ZIP. In Terminal, run `shasum -a 256 -c SHA256SUMS.txt` in that folder. An `OK` result confirms that the ZIP matches the release. It doesn’t establish that the app is safe.

</details>

### Preview a post

Paste the link you copied from X. Links ending in `/photo/1` or `/video/1` open the whole post so you can see the other attachments too.

- All available photos and MP4 videos start selected. Use **Deselect all**, **Select all** or individual checkboxes. The total reflects the selected files and quality.
- Check filenames, file types, dimensions and reported sizes. Click a photo thumbnail to enlarge it. Click a video thumbnail to stream a muted preview. Use the quality menu to choose a smaller MP4.
- Choose **Change…** to save directly in another folder. Switch sorting back on to create category subfolders there. **Default** restores `~/Downloads/x-downloader/` with `videos/`, `images/` and `other/` subfolders.
- **Cancel** leaves the queue untouched. Confirming a download remembers the destination and sorting choice.

For a typed URL press Return to review. Direct HTTP(S) links also offer a **Download** shortcut. Invalid links are flagged before lookup. An unreachable server, a refused request and a missing post each get a separate explanation. Sizes appear as unknown if a server omits its file length. Existing files are preserved with numbered names for new arrivals.

Only public post attachments are supported. Private posts, browser sign-ins, streaming playlists and general web pages are unsupported. Download content you have permission to save.

## Use independent queues

In the app or the review window, use **+** next to **Queue** to create a named queue. For example, set Videos to **One at a time** and Photos to **6 in parallel**. Both run independently. The main queue starts at two files and new queues start at one. Queue choices are saved on this Mac.

- **Download** starts as many selected files as the queue allows. The remaining files wait in the order they were added.
- **Queue for later** saves the selection as paused. Use **Resume** for one file or **Resume queue** to start all paused files in the selected queue.
- Switch queues with the picker to see their files. **Pause queue** affects only that queue. History includes completed files from every queue.
- Increasing the limit fills open slots immediately. Lowering it lets running files finish before starting more. Remove an empty custom queue with the **−** button.

## Manage downloads

| Action | How it works |
| --- | --- |
| Add a batch | Copy one URL per line, click **Paste**, leave the filename empty and review the batch before saving. |
| Adjust parallelism | Choose 1–16 parallel requests per file independently of the queue’s 1–6 file limit. Servers may limit the number of connections or the transfer rate. |
| Track progress | Each card shows a 30-second speed graph, bytes downloaded, time remaining, active requests and retries. |
| Pause and resume | Pause individual files or the whole queue. Closing the last window pauses transfers. Select **Resume all** after reopening the app. |
| Diagnose a stall | Click **Log** to see timestamps, range requests and errors. The app flags an idle request after 8 seconds and retries after 20 seconds. Transient failures get up to five retries with increasing delays. |
| Find a file | In **History**, open the file, reveal it in Finder or copy its SHA-256 checksum. Duplicate filenames receive a numbered suffix. |

### Resume and verification

Parallel transfers require byte ranges and a strong ETag or Last-Modified date. The app checks the returned range and file version before writing each part. If the source changes, a fresh download may be necessary. Single-stream downloads restart from the beginning on resume. Expired signed links require a new URL.

X Downloader checks byte counts, calculates SHA-256 and applies macOS download quarantine to finished files. Compare the checksum with one provided by the file publisher when available. A local checksum alone cannot establish authenticity. Files are saved without transcoding.

### Privacy and storage

Public post lookups send the numeric post ID to the third-party [FxTwitter API](https://docs.fxembed.com/api/introduction/). X Downloader does not send your browser cookies or the original query string. Availability depends on that service. X’s media servers receive requests for thumbnails and file headers during review. Opening the video player also streams video data. Direct file links skip FxTwitter.

The app has no analytics or account service. Partial data stays in a hidden `.splitfetch-<id>.part` file in the destination folder. The queue and logs live in `~/Library/Application Support/SplitFetch/` for compatibility with older versions.

Unfinished entries include the full URL, which may contain temporary access tokens. Keep that folder private. Completed entries retain the host and file details. Removing a history entry deletes its log and leaves the saved file in place. Removing an unfinished download deletes its partial file and log.

## Build and test

Use recent Apple Command Line Tools on macOS. The app uses Swift, SwiftUI, AppKit, AVKit, URLSession and CryptoKit.

```sh
git clone https://github.com/Rajesh-Royal/X-Downloader.git
cd X-Downloader
./Scripts/build.sh
./Scripts/test.sh
```

The build produces the universal app, ZIP and `SHA256SUMS.txt` under `build/`. To use your own Developer ID Application certificate, set the `SIGN_IDENTITY` environment variable before building. Notarization is a separate distribution step.

Only the developer tests require Python 3. They start a temporary loopback HTTP server, compare downloads with known data and remove the test files on exit. Tests cover independent queues and concurrency limits, link validation, error messages, post parsing, file selection, quality choices, folder routing, parallel requests, pause and relaunch, changed sources, stalls, retries, invalid ranges, redirects, single streams, empty files, name collisions, quarantine and history removal.

## License

Copyright © 2027 Rajesh Royal. The [educational-use license](LICENSE) covers the software and documentation. It grants no rights to third-party content, trademarks, logos or services. The software is provided without warranty to the extent permitted by law.

To read the full license in the Mac app, choose **X Downloader → Requirements and Help → View License**.
