# Chromakey Focus

A local macOS build of [Chromakey](https://github.com/ZimengXiong/chromakey) for pairing Apple's iCloud Passwords extension with Google Chrome. It requests Chromium accessibility support when the verification dialog appears. Click the overlay or press Command-Return to bring Chrome forward and focus the extension. The first click can take several seconds while Chrome prepares the accessibility tree.

The app checks the browser, extension URL, popup title, six fields and existing input before typing. It rechecks the dialog and target before each digit. Keep the extension popup open. This build retains the upstream English dialog titles.

## Local install

Requires macOS 14 or newer, Xcode command line tools and Python 3. Quit other Chromakey versions first and disable their login agents. From the repository root run

```sh
./scripts/test-focus.sh
./scripts/install-focus.sh
open "$HOME/Applications/Chromakey Focus.app"
```

Allow Accessibility for **Chromakey Focus** in System Settings. The app runs at login using `~/Library/LaunchAgents/local.chromakey.focus.plist`. The local build uses ad hoc signing. Changes to the executable can require a new permission grant. No Homebrew tap or upstream signing key is needed.

To stop the login agent, run `launchctl bootout "gui/$(id -u)/local.chromakey.focus"`. Remove its plist and the app from your user Applications folder to uninstall. Remove its permission in System Settings.

## Upstream preview

<img width="1680" height="945" alt="chromakey-demo" src="https://github.com/user-attachments/assets/c51db608-120a-4f12-b9f9-3a37681a38bc" />

<img src="media/preview@2x.png" width="528" alt="Chromakey">

<img src="media/settings@2x.png" width="342" alt="Chromakey settings">
