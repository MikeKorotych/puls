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

Needs macOS 26 or later. The app is signed and checked by Apple (notarized). It does not update itself: new versions come out on the same page.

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

- **Who.** First a verdict: all calm, short of memory, processor busy, or both. Below it two bars show the share of every app, with the culprit in blue. Point at a row to see that app in both bars. Click it to see its busiest processes or to quit it.
- **Timeline.** The last minute: processor, graphics, memory, disk and network on one time axis. Move the pointer over the graphs or press `←` and `→`, and all the numbers go to that second. The ribbon at the bottom shows who was the busiest.
- **Chip.** A drawing of the chip: every core fills up from the bottom, the darker part belongs to the system. Below it is the memory that did not fit and lies on the disk.

<img src="docs/en/tape.png" width="384" alt="The Timeline view on made-up data"> <img src="docs/en/chip.png" width="384" alt="The Chip view on made-up data">

The menu bar icon has four looks: two numbers, cores and memory, a curve of the last 40 seconds, or only the level. The settings switch between them.

## How it counts

- No administrator rights are needed. The app makes no network requests, and nothing leaves the Mac.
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

`--probe` prints what was measured during the given number of seconds, to compare with `top`. `--demo [calm|work|peak]` shows made-up data, `--still` stops it, `--panel` opens the panel as a window, `--settings` opens the settings, `--light` turns on the light theme, `-AppleLanguages "(uk)"` starts it in the other language.

`./release.sh` makes the disk image for a release: for both kinds of Mac, signed and notarized.

If the app is useful to you, leave a star.

Code: [MIT](LICENSE). The GitHub mark comes from [Octicons](https://github.com/primer/octicons), also MIT: [NOTICE](NOTICE).
