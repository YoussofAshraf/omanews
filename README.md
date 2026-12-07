# What Changed

An [Omarchy](https://omarchy.org) shell plugin that tells you what the last Omarchy update did.

After an update, the sparkle icon on the bar gets a small dot. Click it to open a card with:

- **The new version**, the version you came from, and when the update ran.
- **What's new**: one line for each change the update made to your system, newest first.
- **Your configs**: each config the update replaced with a new default or moved aside. Your old version is always kept as a backup. **Compare** opens a diff of your old file against the current one, and **Folder** opens the folder that holds both.
- **Also updated**: the other Omarchy packages that were upgraded in the same run.
- Buttons for the full **release notes** on GitHub and, while it still exists, the **update log**.

Opening the card clears the dot. If some migrations still need to run, the card says so and gives you a **Run now** button.

![What Changed card](preview.png)

## Why

Omarchy updates come often. People miss new features or wonder why something moved. All the answers are already on your machine. This plugin collects them in one place.

## What it reads

It only reads Omarchy's own files and never sends anything over the network:

| What | From |
|---|---|
| Versions and update time | `/var/log/pacman.log` (the last `omarchy` upgrade) and `pacman -Q` |
| What's new | `$OMARCHY_PATH/migrations/*.sh`: the line each migration prints, for the migrations that ran with this update (`~/.local/state/omarchy/migrations`) |
| Your configs | `~/.config/**/<file>.bak.<unix time>` files, the backups `omarchy-refresh-config` and migrations leave, from the hour after the update |
| Also updated | `omarchy-*` packages in the same pacman transaction |

The **Release notes** button only opens `https://github.com/<repo>/releases/tag/v<version>` in your browser. The plugin never fetches that page itself.

The plugin writes one file, `~/.local/state/omarchy/what-changed.json`. It holds the last update you looked at.

## Install

```bash
omarchy plugin add https://github.com/YoussofAshraf/omarchy-what-changed.git --enable
```

Or put it on the bar later:

```bash
omarchy plugin enable io.github.youssofashraf.what-changed
omarchy bar put io.github.youssofashraf.what-changed --section right
```

## Use

- **Left click**: open or close the card.
- **Right click**: check again.
- It checks on its own when the shell starts and every 30 minutes. An update that runs migrations restarts the shell, so the dot shows up as soon as the update finishes.

From a terminal or a keybinding:

```bash
omarchy-shell io.github.youssofashraf.what-changed toggle    # open or close the card
omarchy-shell io.github.youssofashraf.what-changed refresh   # check again now
```

To get the dot the moment an update finishes, add this line to `~/.config/omarchy/hooks/post-update`:

```bash
omarchy-shell -q io.github.youssofashraf.what-changed refresh
```

## Settings

These are optional. Set them on the widget's entry in `~/.config/omarchy/shell.json`:

| Key | Default | |
|---|---|---|
| `showWhenSeen` | `true` | Keep the icon on the bar after you've seen the update. Set it to `false` to show the icon only when there's something new. |
| `firstNotes` | `6` | How many changes to list before **Show more**. |

## Languages

The plugin ships in English and Arabic and follows the language set in Omarchy. To add a language, add `i18n/<code>.json`.

## Development

```bash
node tests/model.test.js      # parsing, bounds, badge logic
bash tests/collect.test.sh    # collector against a fake Omarchy tree
omarchy plugin validate .
```

## License

MIT
