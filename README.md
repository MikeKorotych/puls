<img src="docs/icon.png" width="128" alt="Puls icon">

# Puls

[![Tests](https://github.com/MikeKorotych/puls/actions/workflows/tests.yml/badge.svg)](https://github.com/MikeKorotych/puls/actions/workflows/tests.yml) [![Release](https://img.shields.io/github/v/release/MikeKorotych/puls)](https://github.com/MikeKorotych/puls/releases/latest)

[Українською](README.uk.md)

A macOS menu bar app that shows who is loading the Mac: in one sentence, and by app instead of by hundreds of processes. The interface is in English and Ukrainian: it follows the language of the Mac, and the settings can change it.

Two numbers stand in the menu bar: how busy the processor is and how much memory the programs ask for. The icon turns amber when the Mac cannot keep up. A click opens the panel.

<img src="docs/en/who.png" width="384" alt="The Who view on made-up data">

All the numbers in the pictures are made up.

## Install

1. Download `Puls-….dmg` from the [latest release](https://github.com/MikeKorotych/puls/releases/latest).
2. Open it and drag Puls to Applications.
3. Start Puls. It has no window: look for its icon in the menu bar.

Or with Homebrew:

```sh
brew tap mikekorotych/tap
brew trust --tap mikekorotych/tap
brew install --cask puls
```

Needs macOS 26 or later. The app is signed and checked by Apple (notarized). Updates come by themselves: Puls looks for a new version once an hour, and also when you open the panel, tells you with one notification and a dot in the menu bar, and installs it when you press Update on the panel. The settings can turn this off or install new versions without asking. Version 1.2 and older cannot do this, so download the newer one once by hand.

On its first start the app adds itself to the login items; the settings window turns that off.

### Build it yourself

Needs Swift 6.2 or later.

```sh
git clone https://github.com/MikeKorotych/puls.git
cd puls
./build-app.sh --open
```

The script builds `build/Puls.app`, signs it with the first certificate it finds (Developer ID, then Apple Development, otherwise without one) and puts it into `~/Applications`.

## Three views

The switch is at the top of the panel. The app remembers the last choice.

- **Who.** First a verdict: all calm, short of memory, processor busy, or both. Below it two bars show the share of every app, with the culprit in amber when the Mac cannot keep up. Point at a row or a part of a bar to find that app in the others. Click a row to see its busiest processes.
- **Timeline.** The last minute: processor, graphics, memory, disk and network on one time axis. Move the pointer over the graphs or press `←` and `→`, and all the numbers go to that second. The ribbon at the bottom shows who was the busiest.
- **Chip.** A drawing of the chip: every core fills up from the bottom, the darker part belongs to the system. Below it is the memory that did not fit and lies on the disk.

<img src="docs/en/tape.png" width="384" alt="The Timeline view on made-up data"> <img src="docs/en/chip.png" width="384" alt="The Chip view on made-up data">

The menu bar icon has five looks: two numbers in a row or one above the other, cores and memory, a curve of the last 40 seconds, or only the level. The settings show all five as they are right now, with their width: macOS hides wide icons when the bar is full.

<img src="docs/en/settings.png" width="500" alt="The looks of the icon in the settings">

## Throw an app out

Take an app by its row or by its part of a bar, carry it over the edge of the panel and let go. It falls, shatters like glass on the bottom edge of the screen, and Puls asks it to quit. The more memory it held, the harder it breaks, and something heavy makes the whole panel jump. While you hold it outside, the bars already show the Mac without it, and the app trembles, looks down and starts back: it is afraid of heights.

- An app gets the same request as from ⌘Q, so it can still ask about unsaved work. If it stays, its row comes back in ten seconds, and one click takes you to it.
- A command without a window gets the signal that Activity Monitor sends for “Quit”.
- Let go inside the panel or press Escape, and nothing happens. “Bring back” opens an app that you have thrown out by mistake, and its row returns to the list.
- macOS itself stays where it is.

The same without dragging: click the row and press “Quit…”. With Reduce Motion the app just disappears. The sound of the glass goes together with the sounds of the interface: System Settings → Sound.

<img src="docs/en/throw.gif" width="560" alt="An app is dragged off the panel, falls and shatters, on made-up data">

## Find a forgotten simulator

Coding agents start iOS simulators and forget to shut them down. Click the row “iOS simulators”, and it opens into a list: whose app is in each of them, on which device, how much it takes, and when it got its last command. After half an hour without commands the time turns amber, and the closed row gets a mark, so it is visible at once.

<img src="docs/en/simulators.png" width="384" alt="Two simulators in the list, one of them forgotten, on made-up data">

Drag one off the panel, and only that one shuts down. The whole row shuts down all of them.

A command is anything that comes through `simctl`: opening an app, a screenshot, an installation. Taps made with the mouse or by a tool that works around `simctl` leave no trace there, so look at the app before you throw it out.

## How it counts

- No administrator rights are needed. The only network requests are to GitHub, for a new version of the app, and the settings can turn them off. Nothing about your Mac is sent.
- The time of the last command comes from the log that the simulators keep on this Mac (`~/Library/Logs/CoreSimulator`). Puls reads it only while the panel is open.
- Processes are added up by the app that is responsible for them: whatever a terminal or an editor has started counts as that terminal or editor.
- macOS gives exact numbers only for your own processes. The processor time of the others is in the row “macOS and the kernel”, together with whatever started and quit between two looks.
- Memory is what the programs ask for, wherever it is now: on the chip, compressed or on the disk. So the sum can be more than the Mac has.
- The shares of the apps and the verdict are averages of ten seconds.
- The temperature comes from an undocumented macOS interface and may be missing on some Macs. Only laptops report the power.

So far the app has been tested on a single Mac with an M2. There is an Intel build in the same file, but nobody has tried it on a real Intel Mac.

## Development

`Sources/PulsCore` has the measurements, the grouping and the rules of the verdict, `Sources/Puls` has the interface.

```sh
swift test
swift run Puls --probe 10
build/Puls.app/Contents/MacOS/Puls --panel --demo peak --light
```

`--probe` prints what was measured during the given number of seconds, to compare with `top`. `--demo [calm|work|peak]` shows made-up data, `--still` stops it, `--panel` opens the panel as a window, `--settings` opens the settings, `--update [waiting|downloading|installing|failed]` shows the card of a new version, `--light` turns on the light theme, `-AppleLanguages "(uk)"` starts it in the other language.

`./release.sh` makes the disk image for a release: for both kinds of Mac, signed and notarized. It also writes `appcast.xml`, the signed list from which the installed copies learn about the new version. `./Tools/publish.sh` puts both on GitHub.

If the app is useful to you, leave a star.

Code: [MIT](LICENSE). The GitHub mark comes from [Octicons](https://github.com/primer/octicons), updates are installed by [Sparkle](https://sparkle-project.org), both MIT: [NOTICE](NOTICE).
