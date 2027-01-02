# Safe Saves for Godot 4

Three small scripts for games that ship to phones and browsers: a settings store and a save-file
writer that do not lose a player's progress when the app dies mid-write, and a stack of handlers
for Android's back gesture.

## How a save gets lost

The obvious code, `FileAccess.open(path, WRITE)` followed by `store_string`, loses saves in three
ordinary ways.

**A crash in the middle of the write.** Opening a file for writing empties it at once. If the
battery dies, the phone kills the app, or the game crashes before the new contents are all on
disk, the file is empty or cut short, and the old save is already gone. Phones kill background
apps all the time, so this is not rare.

**A corrupt file overwritten by a fresh default.** The next launch cannot parse the file, so the
game does the reasonable thing and starts with default values. A moment later it autosaves, and
the defaults are written over the damaged file. A truncated JSON file is often recoverable by
hand; a file replaced by `{}` is not. The damage was survivable until the game "handled" it.

**The web's sync on close.** In a browser, `user://` is a filesystem in memory that Godot copies
to IndexedDB after a file that was written is closed. A rename does not start that copy. So the
standard crash-safe recipe (write a temporary file, rename it over the real one) leaves IndexedDB
holding the temporary file and the old save, and a player who closes the tab finds the old save
on their next visit.

## What is in the add-on

Three scripts in `addons/safe_saves/`, each declaring a `class_name`. Everything is static: there
is nothing to instance and no autoload to register.

| Class | File | What it is |
|---|---|---|
| `SafePrefs` | `safe_prefs.gd` | Named values (settings, a best score, a slot kept as a string) in one `ConfigFile`. |
| `SafeSaves` | `safe_saves.gd` | JSON and text files of your own, written whole. |
| `BackStack` | `back_stack.gd` | The back gesture, answered by whichever screen is showing. |

### SafePrefs

Typed reads and writes over one file, `user://prefs.cfg`. Every write is the whole file, written
to `prefs.cfg.tmp` and renamed over `prefs.cfg`, with the save before it copied to
`prefs.cfg.bak` first. Each file starts with a `[safe_prefs]` section and ends with a
`[safe_prefs_end]` section, so a file that was cut short is recognised even when what is left of
it still parses.

On load:

1. `prefs.cfg` is whole: it is used. A `.tmp` beside it is ignored, finished or not.
2. `prefs.cfg` is missing: a whole `prefs.cfg.tmp` is used and put in its place (the crash came
   between the write and the rename). Otherwise the prefs start empty. The `.bak` is not
   consulted, because deleting the file is how a person starts again.
3. `prefs.cfg` is there but cannot be used (it does not parse, or it has no end mark): it is
   renamed to `prefs.cfg.bad`, or `prefs.cfg.bad-<date>-<time>` if a `.bad` already exists. Then
   a whole `.tmp` is used, else the `.bak`, else the prefs start empty. Nothing is ever written
   over the unreadable file.

```gdscript
extends Node

func _ready() -> void:
	SafePrefs.autosave = false           # many sets in a row; written by save() below
	AudioServer.set_bus_mute(0, not SafePrefs.get_bool("music_on", true))

func record(level: int, stars: int, score: int) -> void:
	var values := {}
	if stars > SafePrefs.get_int("level_%d_stars" % level, 0):
		values["level_%d_stars" % level] = stars
	if score > SafePrefs.get_int("level_%d_best" % level, 0):
		values["level_%d_best" % level] = score
	if not values.is_empty():
		SafePrefs.set_many(values)       # several values, one write

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_PAUSED:
		SafePrefs.save()
```

With `autosave` left on (the default) every set writes the file, and the `_notification` handler
is not needed. Turn it off when you set many values in a row, and then call `save()` when the
window closes and when the app is paused: a phone may never give you another chance.

| Member | What it does |
|---|---|
| `get_int`, `get_float`, `get_string`, `get_bool(key, default)` | Typed reads. They are lenient: `"17"` reads as the int 17, and a value of the wrong kind gives the default. A bool is stored as 0 or 1. |
| `get_value(key, default)` | The stored value as it is. |
| `set_int`, `set_float`, `set_string`, `set_bool`, `set_value(key, value)` | One value. |
| `set_many(dictionary)` | Several values in one write. |
| `has(key)`, `keys()`, `delete(key)`, `delete_all()` | As named. |
| `save()` | Writes now if anything changed. Cheap when nothing did. |
| `autosave` | `true`: every set writes. `false`: only `save()` writes. |
| `read_only` | `true`: nothing is written, moved or deleted; sets stay in memory. For a first-launch preview or a screenshot run. |
| `use_file(path)` | Use another file, for tests. `""` goes back to `user://prefs.cfg`. |
| `reread()` | Forget what was loaded; the next read loads the file again. |
| `first_run` | A `Callable` run once when `user://prefs.cfg` does not exist yet: the place to bring values in from an older version of your game. Not called for a file chosen with `use_file`. |

### SafeSaves

Reads and writes files of your own. `write_json` and `write_text` write to `<file>.tmp`, flush,
check the error, and rename the result over the file, so the file on disk is always the old save
or the new one. If the rename fails, the file is written in place rather than not at all, and
the `.tmp` is removed. On the web the write is in place from the start (see "The web").

`read_dict` returns `{}` for a file that is not there. For a file that is there and does not
parse as a dictionary, it first copies the file to `<file>.bad` and then returns `{}`, so your
game can start fresh and autosave without destroying the evidence.

If the game dies between the write and the rename during a file's very first save, there is a
finished `.tmp` and no file. The next `exists`, `read_json` or `read_dict` puts it in place. A file
that is there always wins over a `.tmp` beside it, and `delete` removes both.

Godot's JSON reads every number as a float. `read_json` and `read_dict` turn floats with no
fraction back into ints all the way down, so `10` does not become `10.0` the next time you
write. Pass `false` as the second argument to keep them as floats.

```gdscript
const SAVE := "user://progress.json"
const OLD_SAVE := "user://save.dat"       # what version 1 of the game wrote

func _ready() -> void:
	# Before this version writes anything: an untouched copy of the old save, checked.
	if SafeSaves.exists(OLD_SAVE) and not SafeSaves.exists(OLD_SAVE + ".v1"):
		if not SafeSaves.copy_bytes(OLD_SAVE, OLD_SAVE + ".v1"):
			push_warning("no backup of the old save was made")
	var d := SafeSaves.read_dict(SAVE)    # {} when absent; a corrupt file is kept as .bad
	day = int(d.get("day", 1))
	money = int(d.get("money", 0))

func save_game() -> void:
	if not SafeSaves.write_json(SAVE, {"v": 2, "day": day, "money": money}):
		push_warning("the save was not written")
```

| Member | What it does |
|---|---|
| `write_json(path, data, indent = "    ")` | Writes `data` as JSON, keys in the order you put them, floats at full precision. Returns `true` when it is on disk. `indent` `""` writes one line. |
| `write_text(path, text)` | The same for any text. Makes the folder if it is missing. |
| `read_json(path, whole_numbers = true)` | The parsed file, or `null` when it is missing, empty or does not parse. Takes no copy. |
| `read_dict(path, whole_numbers = true)` | A `Dictionary`; `{}` when missing; a `.bad` copy and `{}` when corrupt. |
| `keep_bad(path)` | Copies a file to `<file>.bad`. `read_dict` calls it; call it yourself if you parse a file another way. |
| `copy_bytes(src, dst)` | A byte-for-byte copy that refuses to overwrite `dst`, then reads `dst` back and compares. `true` only when the copy matches. |
| `carry_over_from(folder, files, mark = ".carried_over")` | Copies the named files from an older version's folder into `dir()`, once. It writes a mark file so that a save the player deletes later is not brought back. Returns how many were copied. |
| `dir()`, `use_dir(folder)`, `path(file)` | The folder for `path()`: `user://`, or the one you set, for tests. Functions that take a path use it as given. |
| `exists(path)`, `delete(path)` | As named. |
| `to_whole_numbers(value)` | The float-to-int pass by itself. |
| `in_place` | `true` on the web. See below. |

### BackStack

Godot quits the game on Android's back gesture unless you turn that off, and then nothing
happens at all. Android's convention is that back goes back one step: it closes the panel on
top, then leaves the screen, and only the first screen leaves the app.

`BackStack` keeps a stack of handlers, each a `func() -> bool`. A back press asks the newest
first. A handler returns `true` when it dealt with the press, or `false` to let the one under it
try. When none takes it, `at_root` is asked, if you set one. If that does not take it either,
the game quits: `before_quit` runs first if you set one (it may be a coroutine and is awaited),
otherwise `SafePrefs.save()`, and then `SceneTree.quit()`.

```gdscript
extends Control

func _ready() -> void:
	BackStack.install(self)              # listens for the gesture; turns Godot's own quit off
	BackStack.push(_on_back)
	if OS.has_feature("web"):
		BackStack.at_root = func() -> bool: return true      # a browser tab is not quit

func _on_back() -> bool:
	if $Settings.visible:
		$Settings.hide()
		return true
	if playing:
		pause()
		return true
	return false                         # on the title: the root decides

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		BackStack.go_back(self)          # Escape and a pad's B take the same step
```

A game built from scenes can instead push a handler when a panel opens and pop it when the panel
closes: `BackStack.push(_close_settings)` and `BackStack.pop(_close_settings)`.

| Member | What it does |
|---|---|
| `install(anchor)` | Call once from a node that is in the tree. Adds a listener under the root for `NOTIFICATION_WM_GO_BACK_REQUEST` and calls `set_quit_on_go_back(false)`. The listener keeps working while the game is paused. |
| `push(handler)` | Puts a handler on top. Pushing one that is already there moves it to the top. |
| `pop(handler)` | Removes a handler, wherever it is. |
| `go_back(app = null)` | One back press. Returns `true` if a handler or `at_root` took it, `false` if the game quit. |
| `at_root` | `func() -> bool`, asked when no handler took the press. Show your "quit?" card there and return `true`. |
| `before_quit` | Run, and awaited, before the quit. |
| `depth()`, `clear()` | How many handlers there are; forget them all and `at_root`. |
| `record`, `recorded` | For tests: with `record` on, each press appends `"handled"`, `"root"` or `"quit"` to `recorded`, and nothing quits. |

A handler whose object has been freed is skipped and dropped, so a panel that forgets to pop does
no harm. When the listener leaves the tree, which is when the game shuts down, every handler and
hook is let go of, because a lambda held in a static variable would otherwise outlive the script
that made it.

## What it leaves on disk

For `SafePrefs`, in the folder of the prefs file:

| File | What it is |
|---|---|
| `prefs.cfg` | The save. |
| `prefs.cfg.tmp` | Exists only during a write. If you find one, a write was interrupted; the next write replaces it. |
| `prefs.cfg.bak` | The save as it was before the latest write. |
| `prefs.cfg.bad` | A save that could not be read, moved aside. |
| `prefs.cfg.bad-YYYYMMDD-HHMMSS` | A later one, named by date and time, so the first is never replaced. |

For `SafeSaves`, beside each file you write:

| File | What it is |
|---|---|
| `progress.json` | Your file. |
| `progress.json.tmp` | Exists only during a write. If you find one, a write was interrupted: it is used if there is no `progress.json`, else the next write replaces it. Never created on the web. |
| `progress.json.bad` | A copy of a file `read_dict` could not parse. The original stays where it is until you write. A later corrupt file replaces this copy. |
| whatever you pass to `copy_bytes` | Your backup. It is never overwritten. |
| `.carried_over` | The mark `carry_over_from` writes in `dir()`. |

Nothing is cleaned up for you: `.bak`, `.bad` and backup files stay until you delete them. They
are small, and a player who writes to you about a lost save can send them to you.

## The web

On the web `SafeSaves.write_json` and `write_text` skip the temporary file and write in place,
because closing a written file is what makes Godot copy `user://` to IndexedDB and a rename does
not. The decision is one static property, `SafeSaves.in_place`, set from
`OS.has_feature("web")` when the script loads.

Caveats, stated plainly:

- **The web path has not been run in a browser by this repository's tests.** They run headless on
  the desktop, where they set `SafeSaves.in_place = true` and check that the in-place branch is
  the one taken and that the file is right. That proves the branch, not IndexedDB. Test a web
  export of your own game: save, close the tab, open it again.
- An in-place write is not crash-safe in the sense used above. If the tab dies during the write,
  the file in memory is lost with it, and what the next visit finds is whatever IndexedDB last
  received. The copy to IndexedDB is asynchronous, so a tab closed immediately after a save can
  still miss it.
- `SafePrefs` does not have an in-place path. It writes `.tmp` and renames on every platform. On
  the web that means the write that closed a file was the `.tmp`, so if the tab closes before
  anything else is written, the next visit may find the previous `prefs.cfg` with a newer whole
  `.tmp` beside it, and step 1 of the load order uses `prefs.cfg`: the last change is lost. If
  your web build keeps anything that matters in prefs, keep it in a `SafeSaves` file instead, or
  test this case in your own export before relying on it.
- Browsers clear site storage in private windows, when the player clears site data, and
  sometimes under storage pressure. No file-writing strategy survives that.

## Install

Copy `addons/safe_saves/` into your project's `addons/` folder (or install it from the Asset
Library, which does the same). There is no editor plugin to enable: the three scripts declare a
`class_name`, so `SafePrefs`, `SafeSaves` and `BackStack` are available everywhere once the
editor has scanned the files. The headless tests have been verified on Linux with Godot 4.5
and 4.6.2. Other 4.x versions have not been tested.

The three scripts are independent except for one line: `BackStack` calls `SafePrefs.save()`
before it quits when you have set no `before_quit`. To use `BackStack` without `SafePrefs`,
delete that line.

## Running the tests

The tests need only Godot; there is no test framework to install.

```
godot --headless --path . --import
godot --headless --path . --script tests/run.gd
```

The first command lets Godot register the `class_name` scripts and is needed once in a fresh
checkout. The second loads every script in the repository as a compile check, then runs every
`tests/test_*.gd`, and exits non-zero if anything failed. The same two commands run in GitHub
Actions with Godot 4.5 and 4.6.2 in the test matrix (`.github/workflows/tests.yml`).

The tests write under `user://safe_saves_tests/` and remove it when they finish. They plant the
files a crash would leave (a finished `.tmp` with no save, a truncated `.tmp` beside a good save,
a truncated save, garbage bytes, an empty file) and check which file wins and that the damaged
one is kept byte for byte. The warnings they print are the add-on reporting those planted files,
and are expected.

## Limits

- "Crash-safe" here means the write-then-rename recipe. A rename within one folder replaces the
  file in one step on the filesystems phones and desktops use, but the add-on does not ask the
  operating system to force data to the physical disk, so a power cut at the wrong moment on a
  desktop can still lose the latest write. It should not leave half a file under the save's name.
- `SafeSaves` recovers a finished `.tmp` only when the save itself is missing, and only for a JSON
  object or array. After a crash between a later write and its rename, the save on disk is the
  previous one, and the next write replaces the `.tmp`. Other text from `write_text` is not
  recovered, because half of it cannot be told from all of it.
- `SafeSaves` keeps one `.bad` per file, and keeps no `.bak` of the previous good save. Use
  `copy_bytes` for a backup you choose the moment of.
- `SafePrefs.read_only` covers `SafePrefs` only. `SafeSaves` has no read-only switch; point it at
  a scratch folder with `use_dir` instead.
- `SafePrefs` is one file, loaded whole and rewritten whole on each write. It is for settings and
  small saves, not for megabytes.
- A save that is valid but wrong (written by a bug, or edited) is not detected. There are no
  checksums and no encryption.
- Everything is static and unsynchronised: call it from the main thread.
- `BackStack` handles the back request Godot reports on Android. Escape and gamepad buttons are
  yours to route to `go_back()`, as in the example above. A browser's own back button is not
  intercepted.

## Licence

MIT. See `LICENSE`.
