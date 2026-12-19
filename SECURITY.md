# Security Policy

## Supported Versions

| Version | Supported          |
| ------- | ------------------ |
| 1.x.x   | :white_check_mark: |


## Reporting a Vulnerability

None

## How SwiftKey runs code

Some menu items run code: `shell://` commands, `dynamic://` menus and micro-apps.
SwiftKey runs such code only after you approve its exact text.

- The first time a command runs, or after it changes in any way, SwiftKey shows a
  window with the command, the menu path of its item and where it came from: an
  imported snippet, an imported file, or an edit of the config file outside
  SwiftKey's editor. Return and Esc cancel; approving takes a click or ⌘↩.
- Approvals are stored as SHA-256 hashes in
  `~/Library/Application Support/SwiftKey/approvals.json`, apart from the config
  file. A copied config, a snippet or another program that edits the config never
  approves anything. A missing or unreadable approvals file approves nothing.
- A command you type in SwiftKey's configuration editor is approved when you save
  the configuration, because you wrote it there.
- One approval covers all the commands of a batch item.
- Items that an approved `dynamic://` command prints run without another approval:
  the command that printed them could run the same code itself.
- `launch://`, `open://` and `shortcut://` items run without approval. Apple
  Shortcuts asks for its own permissions.

## Deep links

Any web page or app can open a `swiftkey://` link. A link of the form
`swiftkey://open?path=a,b` runs a `launch://`, `open://` or `shortcut://` item at
once. For a `shell://`, `dynamic://` or micro-app item it only opens the menu at the
item's group and names the key to press: code never runs from a link alone.

## Launcher permissions and data

- Clipboard history starts disabled. Exclude private apps or sensitive prefixes before enabling collection. History can contain personal data. Review retention, disk storage and link fetching in Settings → Clipboard History. An approved micro-app can request a snapshot of history. It cannot read history when the feature is disabled.
- Search excludes protected folders and iCloud Drive until allowed. App switching history, shortcut discovery and searching window titles are optional. Window titles used for live search are transient. Saved layouts can include window titles and display names in `launcher.json`.
- Window control and pasting may require Accessibility. Reading extended hardware keys uses Input Monitoring. My Schedule uses Calendar access. Automation can be requested by actions such as reading the active tab or adding a reminder.
- Chat sends messages to the agent or compatible endpoint you select. Check the endpoint, model, workspace and tool permissions before granting access. The API key is stored in the login Keychain. Micro-app HTTP, AI, agent and Lowkey steps may send data or change files. Review the complete file and its libraries before approval.
- In Chat, **Configure SwiftKey** allows the selected ACP agent to edit files and automatically approves tool requests. SwiftKey uses the micro-app folder as the workspace and adds the menu YAML file individually. It does not grant the menu's whole parent directory through that setting. An agent's own shell and tools may have broader access. Use this mode only with a trusted agent. Ordinary chat starts with tools disabled.
- Gallery installation checks file size, content hash, format and identity, then asks before installation. Installing a file does not approve execution. App, link, panel and layout shortcuts are user-configured actions. Treat imported launcher settings as trusted configuration.
- A deep link targeting a panel, window command or saved layout navigates to the binding and waits for a key press. It cannot move windows or reveal a private panel by itself.
