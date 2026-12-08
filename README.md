# omaNews

The news of every [Omarchy](https://omarchy.org) update, on your bar. You can search it, filter it by kind of change, read it full screen, and zoom the text.

After an update, the newspaper icon on the bar gets a small dot. Click it to see what the update did:

- **The new version**, the version you came from, and when the update ran.
- **What's new**: one line for each change the update made to your system, newest first.
- **Your configs**: each config the update replaced with a new default or moved aside. Your old version is always kept as a backup. **Compare** opens a diff of your old file against the current one, and **Folder** opens the folder that holds both.
- **Also updated**: the other Omarchy packages that moved in the same run, including new ones.
- Buttons for the full **release notes** on GitHub and, while it still exists, the **update log**, shown right in the card.

Opening the card clears the dot. If some migrations still need to run, the card says so and gives you a **Run now** button.

![omaNews card](preview.png)

### Search

Each update has its own search box at the top of its news, ready to type into as soon as the card opens. It searches that update's changes, configs and packages as you type:

- Every word must appear, in any order, and case doesn't matter. `dock right` finds "Move the dock to the right…".
- Spaces and hyphens don't matter either, so `titlebar` also finds "title bar" and `wifi` finds "Wi-Fi".
- The filter chips recount to show only what matches, so you can search and filter together.
- Each version in the history keeps its own search while the shell is running, so switching versions doesn't lose what you typed.
- **Esc** clears the search, and a second **Esc** closes the card. **Ctrl+F** selects the search text.

### Filters

Above the list, one chip per kind of change shows how many changes the version has of that kind. Click one to read only those changes:

| Chip | What's in it |
|---|---|
| **Shell** | The bar, dock, panels, launcher, notifications, workspaces and keybindings |
| **Look & feel** | Themes, icons, title bars, fonts, boot splash and login screen |
| **Apps** | Browsers, terminal, editor, file manager, agents and other apps |
| **Hardware** | Fixes for particular laptops, GPUs, Wi-Fi, audio, cameras and power. Usually most of the list, and most of it is for machines other than yours |
| **System** | Kernel, boot, memory, disks, packages and services |
| **Security** | Admin rights, polkit, fingerprint, FIDO2 and permissions |
| **Other** | Changes that fit no other group |

Each change goes into one group, chosen from its wording. Chips with no changes are hidden. omaNews remembers the last chip you picked.

### Zoom

The 󰛬 and 󰛭 buttons in the card's header make the text smaller or larger, from 70% to 200%. You can also hold **Ctrl** and scroll anywhere on the card, or press **Ctrl +**, **Ctrl −** and **Ctrl 0** while typing in the search box. Click the percentage to go back to 100%. The card, its columns and the history sidebar resize with the text, and omaNews remembers your zoom.

### History

The history button (󰋚) lists every Omarchy install and update on this machine, newest first: the version change, when it happened, and how many changes and configs it touched. Click one to read its news. The **‹** button takes you back to the latest update.

If you run Omarchy from a git checkout, each pull is one entry. Git expires old reflog entries (after 90 days by default), but entries omaNews has already saved stay.

omaNews saves the news of each version as it finds it. Older versions stay in the history even after pacman's log rotates them out.

### Maximize

The maximize button (󰊓) grows the card to fill the screen. The history becomes a sidebar, and the changes are laid out in as many columns as fit, up to four on a wide screen. Every change is listed, so there's no **Show more**. omaNews remembers whether you last used the full-screen view or the small card.

![omaNews maximized](preview-maximized.png)

## Why

Omarchy updates come often. People miss new features or wonder why something moved. All the answers are already on your machine. omaNews collects them in one place and keeps them.

## What it reads

It only reads Omarchy's own files and never sends anything over the network:

| What | From |
|---|---|
| Versions and dates | `/var/log/pacman.log`: each `omarchy` install or upgrade, and `pacman -Q` |
| What's new | `$OMARCHY_PATH/migrations/*.sh`: the line each migration prints. Each migration is matched to the update it ran after, using the marker Omarchy leaves in `~/.local/state/omarchy/migrations` |
| Your configs | `~/.config/**/<file>.bak.<unix time>` files from the hour after each update. These are the backups `omarchy-refresh-config` and migrations leave |
| Also updated | `omarchy-*` packages in the same pacman run |
| Git checkouts | When `OMARCHY_PATH` isn't `/usr/share/omarchy`, versions and dates come from the checkout's `git reflog` (each pull, and the `version` file at that commit) instead of pacman's log. Git is never allowed to fetch |
| Update log | `/tmp/omarchy-update.log`, which `omarchy update` writes. It's read only when you press **Update log**, and only after the checks below |

### The update log is checked before it's shown

`omarchy update` writes its log to `/tmp`, where every user can create files. So the path alone proves nothing: someone else could put a symlink or a file of their own there. `read-log.py` opens the log without following symlinks. Then it checks the file it actually opened, so nothing can be swapped in between the check and the read. The file must be:

- a regular file (not a symlink, FIFO or device)
- owned by you
- not writable by anyone else
- not hard-linked to another file

If any check fails, the card says why and shows nothing. If they all pass, it shows the end of the log (at most 256 KiB) as plain, read-only text, with terminal escape codes and control characters removed. The log's path is never handed to another program.

The **Release notes** button only opens `https://github.com/<repo>/releases/tag/v<version>` in your browser. The plugin never fetches that page itself.

omaNews writes one file, `~/.local/state/omarchy/omanews.json`. It holds the history, the last update you looked at, and your view settings: full screen or small card, zoom, and filter.

## Install

```bash
omarchy plugin add https://github.com/YoussofAshraf/omanews.git --enable
```

Or put it on the bar later:

```bash
omarchy plugin enable io.github.youssofashraf.omanews
omarchy bar put io.github.youssofashraf.omanews --section right
```

Upgrading from **What Changed** (`io.github.youssofashraf.what-changed`)? Remove that plugin and add this one. omaNews takes over the update you had already seen, so the dot won't come back for it.

## Remove

```bash
omarchy plugin remove io.github.youssofashraf.omanews
rm -f ~/.local/state/omarchy/omanews.json    # optional: the saved history and view settings
```

omaNews changes no configs, so there's nothing else to undo.

## Dependencies

omaNews only uses what every Omarchy install already has:

- `bash`, `jq`, `pacman`, `git`, and GNU `coreutils`, `findutils`, `grep`, `sed` and `gawk`, which read the update data
- `python3`, which reads the update log safely (Omarchy depends on it)
- `xdg-open`, which opens release notes and config folders
- `xdg-terminal-exec`, `diff` and `less`, which show **Compare**. If [`delta`](https://github.com/dandavison/delta) is installed, Compare uses it

It needs no network access and no extra packages.

## Use

- **Left click**: open or close the card.
- **Right click**: check again.
- It checks on its own when the shell starts and every 30 minutes. An update that runs migrations restarts the shell, so the dot shows up as soon as the update finishes.

From a terminal or a keybinding:

```bash
omarchy-shell io.github.youssofashraf.omanews toggle     # open or close the card
omarchy-shell io.github.youssofashraf.omanews maximize   # switch between the small card and full screen
omarchy-shell io.github.youssofashraf.omanews refresh    # check again now
omarchy-shell io.github.youssofashraf.omanews zoomIn     # also zoomOut, zoomReset
omarchy-shell io.github.youssofashraf.omanews filter ui  # all, shell, ui, apps, hardware, system, security, other
omarchy-shell io.github.youssofashraf.omanews search "dock"   # search the update on screen
omarchy-shell io.github.youssofashraf.omanews showLog         # show the last update's log
```

To get the dot the moment an update finishes, add this line to `~/.config/omarchy/hooks/post-update`:

```bash
omarchy-shell -q io.github.youssofashraf.omanews refresh
```

## Settings

These are optional. Set them on the widget's entry in `~/.config/omarchy/shell.json`:

| Key | Default | |
|---|---|---|
| `showWhenSeen` | `true` | Keep the icon on the bar after you've seen the update. Set it to `false` to show the icon only when there's something new. |
| `firstNotes` | `6` | How many changes the small card lists before **Show more**. |

## Languages

omaNews ships in English and Arabic and follows the language set in Omarchy. To add a language, add `i18n/<code>.json`.

## Development

```bash
node tests/model.test.js      # parsing, bounds, history merge, badge, zoom, categories, search
bash tests/collect.test.sh    # collector against a fake Omarchy tree with three versions, and a git checkout
bash tests/read-log.test.sh   # the log reader refuses symlinks, FIFOs, shared and linked files
omarchy plugin validate .
```

## License

MIT
