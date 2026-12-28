# Bring Your Touch Bar Back to Life

**English** | [繁體中文](README.zh-TW.md)

**Your music, apps, brightness, volume and clock, all at your fingertips. No Accessibility permission needed.**

![Photo of MyBar running on a MacBook Pro](screenshots/hero.jpg)

Apple no longer makes MacBooks with a Touch Bar, but the one you have can still be great. **MyBar** turns it into a clean row of controls that's always in view: the song you're playing, the apps you open every day, and brightness and volume you can set with one swipe.

**[Download the latest version](https://github.com/tien-yi/MyBar/releases/latest)** (about 0.1 MB) | Free and open source | [How to install](#installation)

## Why MyBar

- **Clear at a glance**: thin line icons with no boxes or blocks of colour, so the Touch Bar stays uncluttered.
- **Music without switching windows**: play, pause and skip, even in web players. Swipe the song title to change songs.
- **Your apps, one tap away**: up to 8 shortcuts, in the order you like.
- **A pomodoro timer built in**: swipe the clock for 25 minutes of focus and a 5-minute break, in three styles.
- **Knows when to step aside**: Word, Excel and PowerPoint get their own Touch Bar tools back automatically.
- **Asks for little**: no Accessibility permission, and no network connections of its own.
- **Fits in with your Mac**: it dims with your screen and follows your system language, in English or Traditional Chinese.

## See it in action

![MyBar on the Touch Bar](screenshots/en/touchbar.png)

**Tap to fine-tune, swipe to get there fast.** Swipe across the brightness or volume keys to open a slider:

![Brightness slider](screenshots/en/slider.png)

**A pomodoro timer hides behind the clock.** Swipe the clock to reach it, then long-press to start. Pick the style you like: Ring, Line or Round Dots, shown here during focus (left) and a break (right). The ring of the current round gently breathes in Round Dots:

<img src="screenshots/en/pomodoro.png" width="512" alt="The three pomodoro styles, during focus and during a break">

**When you need to focus, it gets out of the way.** In apps such as Word, MyBar shrinks to a small clock on the right and leaves the rest to the built-in Touch Bar. Tap the clock to bring MyBar back:

![MyBar minimized](screenshots/minimized.png)

*The photo at the top shows the real thing; it was only cropped and adjusted for light and colour. The other pictures are real captures with a placeholder song title.*

## How to use it

### Keys, from left to right

| Key | What it does |
|---|---|
| ⌄ | Hides MyBar and shows the built-in Touch Bar |
| Camera | Opens Screenshot |
| Play/pause | Controls whatever macOS lists as Now Playing, including web players |
| Song title | Tap to go to the player; swipe left for the next song, right for the previous one |
| App icons | Open the app or switch to it |
| Brightness | About 3% per tap (32 steps); swipe for a continuous slider |
| Volume | About 6% per tap (16 steps); swipe for a continuous slider |
| Date and time | Swipe to switch to the pomodoro timer and back; long-press to put the Mac to sleep |

### Pomodoro timer

Four rounds of 25 minutes make a set, each followed by a 5-minute break.

| Timer | Tap | Long-press |
|---|---|---|
| Not started | Nothing | Start |
| Running | Pause | End the set |
| Paused | Resume | End the set |

- When time runs out, a sound plays and the timer slowly fades in and out. The break starts by itself; the next round waits for a long press.
- The countdown keeps going when you swipe back to the clock. While MyBar is minimized, its small slot shows the time left: orange for focus, green for a break.
- In Round Dots, a short line appears under the dots for every four rounds you finish, up to four lines.
- The count starts over each day. A round under way at midnight finishes first, along with its break. Ending the set or reopening MyBar also clears the count.
- Long-pressing puts the Mac to sleep only while the clock is showing, so swipe to the timer first.

### Menu bar settings

To change anything, click the MyBar icon in the menu bar. There are no configuration files to edit.

<img src="screenshots/en/menu.png" width="306" alt="MyBar menu">

- **App Shortcuts**: add, remove or reorder up to 8 apps.
- **Apps with Their Own Touch Bar**: MyBar steps aside in these apps. The defaults are Word, Excel and PowerPoint.
- **Use Built-in Touch Bar in All Apps**: turns itself off when MyBar restarts.
- **Pomodoro Style**: Ring, Line or Round Dots.
- **Match Screen Brightness**: dims MyBar as the screen dims.
- **Open at Login**

### Language

The interface comes in English and Traditional Chinese and follows the language order in macOS. Other languages get English. To choose a language for MyBar alone, add it under System Settings → General → Language & Region → Applications, then reopen MyBar.

## Requirements

- A MacBook Pro with Apple silicon and a Touch Bar
- macOS 14.2 or later

Tested only on a 13-inch M2 MacBook Pro with macOS 27.3. Other models and versions are untested.

## Installation

### Build from source (recommended)

This needs Apple's Command Line Tools. If you don't have them, run `xcode-select --install` first.

1. Click **Code → Download ZIP** on this page and unzip it, or use `git clone`.
2. Open Terminal in that folder and run:

   ```sh
   sh build.sh
   ```

3. Drag the resulting `MyBar.app` to Applications and open it.
4. Click the MyBar icon in the menu bar and turn on **Open at Login**.

### Download the built app

Get `MyBar-1.9.1.zip` from **Releases**. The app is not signed with an Apple developer certificate or notarized, so macOS may block it on other Macs. If that happens, build it from source as described above.

Don't run MyBar together with MTMR or similar tools: they compete for the same Touch Bar.

## Permissions and privacy

- MyBar does not need the Accessibility permission.
- When you tap the title of a song playing in Safari, macOS asks whether MyBar may control Safari. MyBar uses this to switch to the tab that is playing. It compares tab names and addresses only when you tap the title, and neither stores nor sends them. If you decline, only this feature stops working.
- MyBar itself makes no network connections. Its settings stay on your Mac.
- After an update or a rebuild, macOS may ask about Safari again.

## Known limitations

- Tapping the title does nothing if the song plays in a browser other than Safari or the tab can't be found. Play/pause and skipping still work.
- macOS gives third-party apps one fixed-width slot, so the minimized view shows only the time or the countdown and can't move to the far right.
- MyBar relies on undocumented Apple features for the Touch Bar, brightness and media control. A major macOS update may break it, and it can't be offered on the App Store.

## Files

| File | Contents |
|---|---|
| `main.swift` | The whole program |
| `Private.h` | Declarations for Apple's undocumented Touch Bar features |
| `Info.plist` | App name, version and similar details |
| `en.lproj`, `zh-Hant.lproj` | English and Chinese text for the permission prompt |
| `build.sh` | Compiles the program and creates `MyBar.app` |

## Uninstalling

Turn off **Open at Login** in the menu, quit MyBar, and move `MyBar.app` to the Trash.

## Version history

- **1.9.1**: Round Dots keeps count beyond four rounds; the count starts over each day.
- **1.9**: Pomodoro timer in three styles.
- **1.8**: English interface, chosen by the system language.
- **1.7.1**: Reversed the swipe direction on the song title.
- **1.7**: Tapping the song title goes to the player; swiping it skips songs.
- **1.6**: Brighter overall, easier to read when the screen is dim.
- **1.5**: Swiping the brightness or volume keys opens a slider.
- **1.4**: 32 brightness steps; song titles update from system notifications, saving power when nothing plays.
- **1.3**: The minimized view shows only the time, in larger text.
- **1.2**: Brighter line icons.
- **1.1**: Thinner play/pause icon.
- **1.0**: First version.

## License

[MIT](LICENSE)

Written with the help of Claude Code.
