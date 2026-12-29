<img src="art/icon.png" width="128" alt="A red stop sign reading //lh:">

# //localhost:stop

A Mac menu bar app that shows the local servers you have running and lets you stop them. It looks like US road signs, because everyone already knows what a stop sign does.

<p>
  <img src="art/screenshot.png" width="48%" valign="top" alt="The app window listing three local servers on green street signs, each with a red stop sign next to it">
  <img src="art/screenshot-show-all.png" width="48%" valign="top" alt="The same window with Show All on, adding servers run by macOS and other apps below a line">
</p>

## What it does

- **See what's running.** Each server gets a green street sign, with the port as the street name and the program where "Ave" would go. The folder it was started from is underneath.
- **Open it.** Click a green sign to open that server in your browser.
- **Stop it.** Click the stop sign. **Stop All** stops all of yours at once, after asking.
- **Force it.** If a server ignores the stop, a yellow warning sign appears. Clicking it ends the server immediately, so unsaved work may be lost.
- **Show All** adds servers run by macOS and your other apps. Those always ask before stopping.
- **Open at Login**, plus light and dark mode.

## Install

**[Download the latest version](https://github.com/thomvrich/localhost-stop/releases/latest)**, open the zip, and drag **Localhost Stop** into Applications. Then look for `//` in your menu bar.

The first time you open it, macOS will say it can't verify the app, because it isn't signed with a paid Apple developer account. Go to System Settings → Privacy & Security, scroll down, and click **Open Anyway**. You only need to do this once.

The download needs macOS 13 or later and a Mac with Apple silicon (M1 or newer). On an Intel Mac, build it yourself.

### Build it yourself

You need macOS 13 or later and Apple's command line tools. If you don't have the tools, run `xcode-select --install`.

Clone this repo or download the source code, then run this from its folder:

```
bash build.sh
```

The app opens when it's built. To keep it, drag **Localhost Stop** into Applications.

## How it works

It's one SwiftUI file, `LocalhostStop.swift`, with no dependencies.

- It uses `lsof`, which comes with macOS, to find programs listening on a TCP port and the folder each one started from.
- Servers started from `/` or `~/Library` are treated as part of macOS or an app, and stay hidden until you turn on Show All.
- Stopping sends `SIGTERM`. If the server is still there a couple of seconds later, you can force it with `SIGKILL`.
- It only checks for servers while the window is open.

It can only stop servers running under your own user account.

To try the warning sign, run `python3 test/stubborn.py`. It's a server that refuses to stop.

## License

Open source under the [MIT License](LICENSE), including the sign artwork. JetBrains Mono, in `fonts/`, has its own license, the [SIL Open Font License](fonts/OFL.txt).
