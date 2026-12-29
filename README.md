[![GitHub license](https://img.shields.io/github/license/amebalabs/SwiftKey.svg)](https://github.com/amebalabs/SwiftKey/blob/master/LICENSE)
[![Latest Release](https://img.shields.io/github/v/release/amebalabs/SwiftKey)](https://github.com/amebalabs/SwiftKey/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-15.0+-blue.svg)](https://www.apple.com/macos/)

<p align="center">
    <a href="https://swiftkey.app"><img width="128" height="128" src="docs/logo.png" style="filter: drop-shadow(0px 2px 4px rgba(80, 50, 6, 0.2));"></a>
    <h1 align="center"><code style="text-shadow: 0px 3px 10px rgba(8, 0, 6, 0.35); font-size: 3rem; font-family: ui-monospace, Menlo, monospace; font-weight: 800; background: transparent; color: #4d3e56; padding: 0.2rem 0.2rem; border-radius: 6px">SwiftKey</code></h1>
    <h4 align="center" style="padding: 0; margin: 0; font-family: ui-monospace, monospace;">Hackable Launcher</h4>
    <h6 align="center" style="padding: 0; margin: 0; font-family: ui-monospace, monospace; font-weight: 400;">Right at your fingertips</h6>
</p>

<p align="center">
    <a href="https://swiftkey.app"><img src="docs/demo.gif" style="filter: drop-shadow(0px 2px 4px rgba(80, 50, 6, 0.2));"></a>
</p>

## Overview

SwiftKey is a powerful macOS productivity tool that provides quick access to applications, shortcuts, and custom actions through customizable keyboard shortcuts and an elegant overlay interface.

### Installation

- Download the app from the [Releases](https://github.com/amebalabs/SwiftKey/releases/latest) and drag it to your `Applications` folder
- ...or install with Homebrew:
```bash
 brew tap melonamin/formulae
 brew install swiftkey
```

## Features
- 🎯 Multiple overlay styles:
  - Panel mode with horizontal/vertical layouts
  - HUD mode for a compact interface
  - Menu bar mode for minimal interference
  - Corner Toast for unobtrusive notifications
- ⌨️ Fully keyboard-driven interface:
  - Any key can be the main hotkey, alone or with modifiers (for example `Home` or `F13`)
  - Keys work with any keyboard layout, with the local letter shown as a hint
  - Type a sequence quickly and the menu never appears
- 🔎 Search your menu, apps and files by name, with a built-in calculator
- 🧩 Micro-apps: small YAML tools of shell, Python, HTTP and AI steps
- 🛡️ Commands run only after you approve their exact text
- 🔧 YAML-based configuration
- 🔄 Dynamic menu generation
- 🚀 Support for various action types:
  - Launch applications
  - Open URLs
  - Run shell commands
  - Execute Apple Shortcuts
  - Run micro-apps
- 🎨 SF Symbols integration for menu icons
- 🔍 Deep linking support
- 📦 Automatic updates with beta channel support

## Installation
1. Download the latest release from the Releases page
2. Move SwiftKey.app to your Applications folder
3. Launch SwiftKey and follow the onboarding process

## Configuration
SwiftKey uses YAML for configuration. Here's a comprehensive set of examples demonstrating all available options and common use cases:

### Basic Configuration

```yaml
# Simplest example - just key, title, and action
- key: "c"
  title: "Launch Calculator"
  action: "launch:///System/Applications/Calculator.app"

# With custom icon (from SF Symbols)
- key: "n"
  icon: "note.text"
  title: "Launch Notes"
  action: "launch:///System/Applications/Notes.app"
```

### Submenu Examples

```yaml
# Basic submenu
- key: "b"
  icon: "bookmark.fill"
  title: "Bookmarks"
  submenu:
    - key: "t"
      title: "TechCrunch"
      action: "open://https://techcrunch.com"
    - key: "v"
      title: "The Verge"
      action: "open://https://www.theverge.com"

# Nested submenus
- key: "d"
  icon: "folder.fill"
  title: "Development"
  submenu:
    - key: "e"
      title: "Editors"
      submenu:
        - key: "v"
          title: "VS Code"
          action: "launch:///Applications/Visual Studio Code.app"
        - key: "x"
          title: "Xcode"
          action: "launch:///Applications/Xcode.app"
    - key: "t"
      title: "Terminal"
      action: "launch:///System/Applications/Terminal.app"
```

### Batch Mode

```yaml
# Batch mode - all items in submenu will execute when selecting this item
# Using batch: true flag
- key: "s"
  icon: "bolt.fill"
  title: "Start Workflow"
  batch: true  # Execute all submenu items at once
  submenu:
    - key: "1"
      title: "Open Mail"
      action: "launch:///System/Applications/Mail.app"
    - key: "2"
      title: "Open Calendar"
      action: "launch:///System/Applications/Calendar.app"
    - key: "3"
      title: "Open Slack"
      action: "launch:///Applications/Slack.app"

# Alternative: Press and hold Option (⌥) key when selecting any submenu
# to execute all items in batch mode
```

### Sticky Items

```yaml
# Sticky items - UI stays open after execution
- key: "v"
  icon: "volume.3.fill"
  title: "Volume Up"
  action: "shell://osascript -e 'set volume output volume (output volume of (get volume settings) + 10)'"
  sticky: true  # UI stays open after executing this action

- key: "m"
  icon: "volume.fill"
  title: "Mute Toggle"
  action: "shell://osascript -e 'set volume output muted (not output muted of (get volume settings))'"
  sticky: true

# Alternative: Press and hold Option (⌥) key when selecting any item
# to invert its sticky behavior (non-sticky items become sticky and vice versa)
```


### Notifications

```yaml
# Show notification after execution
- key: "r"
  icon: "text.append"
  title: "Run Script"
  action: "shell://~/scripts/update_database.sh"
  notify: true  # Show notification when script completes
```

### Hidden Items

```yaml
# Hidden items - not shown in UI but can be activated with key or hotkey
- key: "h"
  title: "Hidden Action"
  action: "shell://say 'Secret action activated'"
  hidden: true
  hotkey: "cmd+shift+h"

# Single hidden item in submenu will still be shown despite being hidden
- key: "s"
  title: "Special Menu"
  submenu:
    - key: "x"
      title: "Only Item (Hidden but Still Shown)"
      action: "shell://say 'I am shown because I am the only item in this submenu'"
      hidden: true
```

### Dynamic Menus

```yaml
# Dynamic menu - content generated by a script
- key: "p"
  icon: "terminal"
  title: "Running Processes"
  action: "dynamic://dynamic_menu.sh"
```

### Global Hotkeys

```yaml
# Global hotkey for direct action
- key: "c"
  title: "Launch Calculator"
  action: "launch:///Applications/Calculator.app"
  hotkey: "cmd+ctrl+c"  # Global shortcut: Cmd+Ctrl+C

# Global hotkey to open specific submenu
- key: "d"
  title: "Development Tools"
  hotkey: "cmd+shift+d"  # Global shortcut: Cmd+Shift+D
  submenu:
    - key: "1"
      title: "VS Code"
      action: "launch:///Applications/Visual Studio Code.app"
    - key: "2"
      title: "Terminal"
      action: "launch:///System/Applications/Terminal.app"
```

### Practical Use Cases

```yaml
# Developer Workflow
- key: "d"
  icon: "hammer.fill"
  title: "Developer Tools"
  submenu:
    - key: "c"
      title: "VS Code"
      action: "launch:///Applications/Visual Studio Code.app"
    - key: "g"
      title: "Git Operations"
      submenu:
        - key: "s"
          title: "Git Status"
          action: "shell://'cd ~/projects/current && git status'"
          notify: true
        - key: "p"
          title: "Git Pull"
          action: "shell://'cd ~/projects/current && git pull'"
          notify: true
    - key: "b"
      title: "Build Project"
      action: "shell://'cd ~/projects/current && make build'"
      notify: true
    - key: "t"
      title: "Run Tests"
      action: "shell://'cd ~/projects/current && make test'"
      notify: true

# System Administration
- key: "s"
  icon: "gear"
  title: "System Tools"
  submenu:
    - key: "d"
      title: "Show Disk Usage"
      action: "shell://'df -h | grep /dev/disk1s1'"
      sticky: true
      notify: true
    - key: "m"
      title: "Show Memory Usage"
      action: "shell://'top -l 1 | grep PhysMem'"
      sticky: true
      notify: true
    - key: "n"
      title: "Network Tools"
      submenu:
        - key: "i"
          title: "External IP"
          action: "shell://'curl -s ifconfig.me'"
          sticky: true
          notify: true
        - key: "p"
          title: "Ping Google"
          action: "shell://'ping -c 4 google.com'"
          sticky: true
          notify: true
    - key: "r"
      title: "Restart Services"
      batch: true
      submenu:
        - key: "1"
          title: "Restart DNS"
          action: "shell://'sudo killall -HUP mDNSResponder'"
          notify: true
        - key: "2"
          title: "Flush DNS Cache"
          action: "shell://'sudo dscacheutil -flushcache'"
          notify: true

# Quick Actions
- key: "q"
  icon: "bolt.fill"
  title: "Quick Actions"
  submenu:
    - key: "e"
      title: "Empty Trash"
      action: "shell://'osascript -e \"tell application Finder to empty trash\"'"
      notify: true
    - key: "c"
      title: "Copy SSH Key"
      action: "shell://'pbcopy < ~/.ssh/id_rsa.pub && echo \"SSH key copied to clipboard\"'"
      notify: true
    - key: "s"
      title: "Take Screenshot"
      action: "shell://'screencapture -i ~/Desktop/screenshot-$(date +%Y%m%d-%H%M%S).png'"
      notify: true
```

### Micro-apps

Open **Micro-App Gallery** from the menu bar, then **Browse Gallery**. SwiftKey checks the bundled catalog hashes and shows the YAML before installation. First use still requires approval. A micro-app can ask a question, show a searchable choice list or pause for a preview. Headless runs reject those steps before running any commands.

```yaml
# Run a micro-app from micro/greet.yaml next to the config file
- key: "m"
  icon: "sparkles"
  title: "Greet"
  action: "micro://greet"
```

## Action Types
- `launch://` — Launch applications, by path or bundle identifier (`launch://com.apple.Safari`); a running app comes to the front
- `open://` — Open URLs
- `shell://` — Execute shell commands
- `shortcut://` — Run Apple Shortcuts
- `dynamic://` — Generate dynamic menus
- `micro://` — Run a micro-app by its id
- `panel://` — Open `launcha`, `clipbawd`, `chatta`, `schedule`, `emojja` or `windows`
- `window://` — Arrange the focused window, for example `window://left-half` or `window://next-display`
- `layout://` — Restore a saved layout by name, for example `layout://Work Desk`

## Menu Item Properties
- `key` — Trigger key: one character (`a` and `A` are different keys; `A` is typed with Shift), or `space`, `return`, `f1`…`f24`
- `icon` — SF Symbol name or omit for automatic icons
- `title` — Display title
- `action` — Action to execute
- `sticky` — Keep overlay open after execution (optional). Alternative: hold ⌥ (Option) key to invert the sticky behavior.
- `notify` — Show notification after execution (optional)
- `batch` — Execute all submenu items (optional). Alternative: hold ⌥ (Option) key for batch execution.
- `hidden` — Item is not shown in UI but can be triggered by key or hotkey (optional, defaults to false). Note: If a submenu contains only a single hidden item, it will still be shown.
- `submenu` — Nested menu items (optional)
- `hotkey` — Global keyboard shortcut (optional)

## Hotkey Formats
SwiftKey allows you to assign global hotkeys to menu items. Hotkeys work even when the overlay is not visible.

Supported hotkey formats:
- Modifiers: `cmd`, `ctrl`, `alt` (or `option`), `shift`
- Keys: letters, numbers, function keys (`f1`–`f24`), arrows, `home`, `end`, `pageup`, `pagedown` and other special keys
- A key without modifiers works too, but a modifier on its own cannot be a hotkey
- Examples:
  - `cmd+shift+a`
  - `ctrl+alt+p`
  - `cmd+f12`
  - `shift+space`
  - `f13`

Hotkeys can:
1. Execute actions directly — work globally without showing the overlay
2. Open specific submenus

## Main Hotkey

Record the main hotkey in Settings › General. Any key that is not a modifier works, alone or with modifiers: `Home`, `F13` or `⌥⇧⌘F`.

- **Hold mode:** the menu stays open while you hold the key and closes when you release it.
- **Double press:** pressing the main key twice quickly at the top level opens Search (not in hold mode).
- **Show menu after:** keys typed faster than this delay (0.25 s by default) run their item without the menu ever appearing. Set it to 0 to show the menu at once.
- **Any keyboard layout:** keys are matched by the Latin letter of the physical key, so menus keep working with Russian, Ukrainian or any other layout. The menu shows the current layout's letter as a hint.
- `Delete` goes back one level; at the top level it closes the menu.

## Launcher

Open **Search** from the menu bar, double-press your main key, set a separate shortcut in SwiftKey Settings → Search, or use `swiftkey://launcha`. Hold mode keeps the key-down and key-up behavior of your menu and disables double press.

- Search understands abbreviations, typos, accents and alternate keyboard layouts. Try `sfr` for Safari or `1pwd` for 1Password. Select a YAML group to enter it, or a command to use its regular approval and execution path.
- Spotlight files can appear beside app and menu results. Press ⌘↓ to jump to files and ⌘Return to reveal an item in Finder. Desktop, Documents, Downloads and iCloud Drive have separate access controls in Settings → Search.
- Type `5 yd to m`, `now + 2 days` or `2*(3+4)`. Return copies the result. ⌘Return leaves the clipboard alone.
- Turn on System Settings, Apple Shortcuts, open windows or app switching history in Settings → Search. Use Quicklinks for searchable aliases and preferred apps.
- In the main menu, arrows move between visible items. Return runs the selection unless the menu has its own Return binding. Both menu shortcuts open the same YAML menu.
- In **My Schedule**, turn on **Show Now and Next in the main menu** to display events in the Default overlay. Use ↑ and ↓ to select an event. By default ⌘Return opens it and Return joins its meeting. Event shortcuts apply only while an event is selected.

The menu bar also opens **Clipboard History**, **Chat**, **My Schedule**, **Emoji & Symbols** and **Switch Window**. Clipboard capture starts only after you enable it. Chat can use a local ACP agent or an OpenAI-compatible endpoint you configure. Window commands and saved layouts use macOS Accessibility. My Schedule requests Calendar access when you choose to connect it.

### Settings

Use the sidebar to choose a page, or press ⌘F to find a setting by name. Press Return to open the first match. Use ⌘[ and ⌘] to move back and forward. SwiftKey remembers the last page. You can hide the sidebar to give an editor more room.

- **General** controls startup, menu shortcuts, hold mode and timing. **Appearance & Sound** controls the overlay, display, panel text size and sounds.
- **Search** includes its shortcut, double press, calculator, conversions, result sources, file access and exclusions.
- **Menu Editor** has Tree and List views of the same YAML menu. Filter the list by name, action or keys. Select an item in Tree and click **Record Sequence** to assign a full path. SwiftKey creates any missing groups. **Quicklinks**, **Micro-apps** and **Snippets** each have a separate page.
- Choose **Clipboard History**, **Windows**, **My Schedule**, **Emoji & Symbols** or **Chat** for that feature’s shortcut and preferences.
- **Configuration** imports or exports launcher preferences. **About & Updates** includes the release channel and update controls.

Upgrading from Quick Menu? Open **Menu Editor** and choose **Import Quick Menu…** from the **…** menu next to the file path. Click a sequence to reassign it, then choose **Add to Draft** and **Save**. Conflicts are skipped. The old JSON bindings stay available for import and no longer run.

Panels use SwiftKey’s materials and the macOS accent color. Older theme values in launcher files have no visual effect. Launcher configuration lives in `~/Library/Application Support/SwiftKey/launcher.json`, separate from your YAML and approvals. With a debug config override, it uses `$SWIFTKEY_CONFIG.launcher.json`.

In Menu Editor, **Restore Layout** lists saved layouts. Renaming one keeps its old names working in YAML and unsaved drafts. If lowkey is installed, **Open URL → Choose Saved Site…** adds an Open or Toggle action. The editor checks global shortcuts against launcher tools before saving.

To put the new tools in your existing menu, use the Menu Editor or add an action such as `panel://windows`, `window://left-half` or `layout://Work Desk`. See [launcher actions and saved layouts](Packages/SwiftKeyCore/docs/CONFIGURING.md#launcher-panels-and-windows).

In Chat, **Configure SwiftKey** lets a trusted ACP agent edit your menu and micro-apps and automatically approves tool requests. Review [permissions and data access](SECURITY.md#launcher-permissions-and-data) before using it. For ordinary chat, tool access starts disabled.

## Micro-apps

A micro-app is a small tool in one YAML file: it can ask for parameters, read the clipboard and what you were working on (the active app, the Finder selection, the browser tab, the selected text), and show, copy or paste its result. Its work is one shell command or a list of steps: shell or Python code, HTTP requests, questions to OpenAI, Anthropic or a compatible server (Ollama, LM Studio, Apple's on-device model through `fm serve`), text templates, notifications and key presses.

```yaml
format: ting.microapp/2
id: greet
name: Greet
description: Greet someone.
params:
  - name: who
    type: text
    required: true
input: none
command: echo "Hello, $TING_WHO"
output:
  to: [panel]
```

- Micro-apps live in the `micro/` folder next to the config file, shared steps in `micro/libs/`. Problems are logged in `micro-errors.log` next to the config.
- Bind one with `action: "micro://<id>"`, or pick it in the Menu Editor. Every micro-app is also listed in Search.
- The format is described in full, with fifteen working examples, in [FORMAT.md](Packages/SwiftKeyCore/docs/micro-apps/FORMAT.md). It is compatible with [Ting](https://github.com/bobuk-io/ting) micro-apps.
- The console tool `/Applications/SwiftKey.app/Contents/MacOS/swiftkey-micro` checks and runs micro-app files without the app:

  ```sh
  swiftkey-micro check-config ~/Documents/menu.yaml
  swiftkey-micro check-config "$HOME/Library/Application Support/SwiftKey/launcher.json"
  swiftkey-micro check --libs ~/Documents/micro/libs greet.yaml
  swiftkey-micro run greet.yaml --param who=World
  ```

- **Coding agents:** Settings › Micro-apps › Copy Agent Prompt copies a ready text that tells Claude Code, Codex or another agent how to change your menu and write micro-apps. The guide it points to, [CONFIGURING.md](Packages/SwiftKeyCore/docs/CONFIGURING.md), ships inside the app.

## Command Approval

`shell://` commands, `dynamic://` scripts and micro-apps run only after you approve their exact text. The first run, and every run after the text changes, shows an approval window with the command, its menu path and where it came from (your config, a snippet, or an edit made outside SwiftKey). `Cancel` is the default button, so a stray `Return` never approves anything.

- Commands you type in the Menu Editor are approved when you save.
- Commands from snippets or from edits made outside SwiftKey wait for your approval.
- Approvals are stored in `~/Library/Application Support/SwiftKey/`, apart from the config, so a copied config never approves a command.

See [SECURITY.md](SECURITY.md) for details.

## Deep Linking
SwiftKey supports deep linking through the swiftkey:// URL scheme:
```swiftkey://open?path=a,b,c```

This opens the menu and navigates through the specified path. When the target launches an app, opens a URL or runs a Shortcut, it runs at once. When it is a `shell://`, `dynamic://` or `micro://` item, the link only opens the menu at that item: you still press its key, so no web page can run your commands.

`swiftkey://launcha` opens Search.

## A Separate Config for Testing

In a **Debug build only**, set `SWIFTKEY_CONFIG` to start SwiftKey with a separate config file. Release builds ignore this variable. Micro-apps are then read from `<config>.micro/`, data files (approvals, search history) are kept next to it with the config file name in front, and settings are kept in their own preferences domain, so your own config, data and settings are never touched:

```sh
SWIFTKEY_CONFIG=/tmp/swiftkey-test/config.yaml ./build/Build/Products/Debug/SwiftKey.app/Contents/MacOS/SwiftKey
```

## License

This project is licensed under the MIT License - see the LICENSE file for details.
