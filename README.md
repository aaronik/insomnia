# Insomnia

<img src="Resources/Insomnia.png" alt="Insomnia green switch app icon" width="128">

A tiny native macOS menu bar switch that keeps your display and Mac awake. Gray with the knob on the left means **off**; green with the knob on the right means **on**. Click to toggle; right-click for **Quit Insomnia**. There is no Dock icon or visible app name in the menu bar.

## Requirements

macOS 13 or later and the Swift Command Line Tools (`xcode-select --install`). Full Xcode is not required. The build script targets your Mac's architecture (Apple silicon or Intel).

## Install from source

```sh
git clone https://github.com/Aaronik/insomnia.git
cd insomnia
./build.sh
open -g build/Insomnia.app
```

For a permanent installation, copy the built app into your Applications folder and launch that copy instead:

```sh
mkdir -p ~/Applications
ditto build/Insomnia.app ~/Applications/Insomnia.app
open -g ~/Applications/Insomnia.app
```

You can add the installed app in **System Settings → General → Login Items** to launch at login. To update, quit Insomnia, rebuild, and replace the installed app. Don't launch both copies at once.

This repository distributes source code, not a notarized binary. `build.sh` creates an ad-hoc-signed app bundle locally. The bundled green-switch app icon appears in Finder and Spotlight; the menu bar retains its smaller live on/off switch.

## Build and checks

```sh
swift build       # checks the Swift package
./build.sh       # produces build/Insomnia.app
codesign --verify --strict build/Insomnia.app
```

Alternatively, open `Insomnia.xcodeproj` in Xcode and run its `Insomnia` target. To verify that the toggle acquired the power assertion, run `pmset -g assertions` while it is on and look for `Insomnia is keeping the display awake`. Clicking again or quitting releases it.

## How it works and limitations

The single switch takes Apple's `PreventUserIdleDisplaySleep` IOKit assertion and enables `pmset -a disablesleep 1`. The first blocks idle display and system sleep; the second is an undocumented, system-wide override intended to keep the Mac running with the lid closed, even without accessories. It may behave differently on other Macs or macOS versions.

macOS may ask for administrator approval when turning the switch on, off, or quitting while on. Insomnia leaves any pre-existing sleep override alone. If you cancel restoration, the switch stays on and quitting is canceled. After a force quit or crash, the IOKit assertion is released automatically, but the system-wide override can persist. Relaunch Insomnia and click the amber switch to restore normal sleep, or reset the override directly in Terminal:

```sh
sudo pmset -a disablesleep 0
```

**Turn Insomnia off before putting your Mac in a bag.** With the override on, the closed Mac can continue running, heat up, and drain its battery. Insomnia does not guarantee screen saver suppression or control Slack presence.

### Test lid-closed operation

1. Leave your Mac on a hard, ventilated surface and disconnect external displays and accessories. Turn Insomnia on and approve the macOS prompt. Run `pmset -g | grep SleepDisabled` to check that the value is `1`.
2. In Terminal, run `while true; do date '+%H:%M:%S'; sleep 2; done`. Wait for a few timestamps, close the lid for one minute, then reopen it and press **Ctrl-C**. If timestamps kept appearing roughly every two seconds, the Mac stayed awake. A gap around the duration of the test means the task paused. For a baseline, repeat with Insomnia off.
3. Turn Insomnia off and approve the prompt if shown. Run `pmset -g | grep SleepDisabled` again: it should be `0` if Insomnia enabled the override. A pre-existing override is left unchanged.
