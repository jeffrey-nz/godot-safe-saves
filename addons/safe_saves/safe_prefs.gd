class_name SafePrefs
extends RefCounted
## SafePrefs: small named values that outlive the game (settings, a high score, a save slot kept
## as a string), in a ConfigFile at user://prefs.cfg, section [prefs].
##
##   SafePrefs.get_int("music_on", 1)        SafePrefs.set_bool("seen_tutorial", true)
##   SafePrefs.set_many({"slot.0": s, "last_slot": 0})   several values, one write
##
## ── HOW IT WRITES ──────────────────────────────────────────────────────────────────────
##
## The whole file goes to prefs.cfg.tmp, which is then renamed over prefs.cfg. A rename that fails
## writes in place and leaves no stale .tmp. A load that finds prefs.cfg missing or unreadable
## reads a complete prefs.cfg.tmp (the crash came between the write and the rename). An unreadable
## save is never written over: it is kept as .bad, and the load falls back to the .tmp, then the
## last good save (.bak), then empty (see "A SAVE THAT CANNOT BE READ" below).
##
## ── WHEN IT WRITES ─────────────────────────────────────────────────────────────────────
##
## autosave (the default) writes on every set: a phone that kills the app loses nothing. With
## autosave off (a key map is many sets in a row) a set only marks the file dirty and save() writes
## it; the app must then call save() on NOTIFICATION_WM_CLOSE_REQUEST and
## NOTIFICATION_APPLICATION_PAUSED.
##
## ── WHOSE FILE ─────────────────────────────────────────────────────────────────────────
##
## use_file() points everything at another file, so a test or a capture run never touches the
## player's. read_only stops every write.

const SECTION := "prefs"
const DEFAULT_PATH := "user://prefs.cfg"

## Write on every set (true) or only on save() (false).
static var autosave := true
## Never write and never move a file (a first-launch preview, a store capture). Sets are kept in
## memory only.
static var read_only := false
## Called once when the default file does not exist yet (a first run): the place to bring values
## in from an older version of the game. Not called for a file chosen with use_file(). A lambda
## kept here lives as long as the script: set it back to Callable() before the game quits.
static var first_run := Callable()

static var _cfg: ConfigFile = null
static var _path := ""
static var _dirty := false


## The file: use_file()'s, else user://prefs.cfg.
static func path() -> String:
	if _path == "":
		_path = DEFAULT_PATH
	return _path


## Point the prefs at another file (tests, a capture run). "" goes back to the default. Forgets
## what was loaded.
static func use_file(file: String) -> void:
	_path = file
	_cfg = null
	_dirty = false


## Forget what was loaded; the next read loads the file again.
##
## NOT named reload(): on a class, `SafePrefs.reload()` resolves to Godot's own Script.reload(),
## which recompiles the script and resets every static var, and a static func of that name never
## runs.
static func reread() -> void:
	_cfg = null
	_dirty = false


static func _file() -> ConfigFile:
	if _cfg != null:
		return _cfg
	var p := path()
	var existed := FileAccess.file_exists(p)
	var main := _load_whole(p) if existed else null
	if main != null:
		_cfg = main
		return _cfg
	# Missing, or there and unreadable: never start empty over a save that can still be found.
	if existed:
		_set_aside(p)
	var why := "missing" if not existed else "unreadable"
	for spare: String in ([p + ".tmp"] if not existed else [p + ".tmp", p + ".bak"]):
		var c := _load_whole(spare) if FileAccess.file_exists(spare) else null
		if c != null:
			_cfg = c
			push_warning("SafePrefs: %s was %s; read %s" % [p, why, spare.get_file()])
			_dirty = true
			_write()
			return _cfg
	_cfg = ConfigFile.new()
	if existed:
		push_warning("SafePrefs: %s could not be read and nothing whole was beside it; starting empty (the old file is kept as .bad)" % p)
	if not existed and p == DEFAULT_PATH and first_run.is_valid():
		first_run.call()
	return _cfg


## ── A SAVE THAT CANNOT BE READ IS KEPT, NEVER WRITTEN OVER ───────────────────────────────
##
## A file the parser refuses (one bad line, garbage, a disk fault), or one cut short, must not be
## read as empty: the next save() would write empty prefs over the only copy of a player's
## progress. So every write is a fresh file whose first section is FORMAT and whose last is WHOLE
## (a file with the first and not the last was cut short), written to .tmp and renamed over the
## save after the save before it is copied to .bak. A load that cannot use the save sets it aside
## as .bad (prefs.cfg.bad, or .bad-<time> if one is there) and reads, in order, a whole .tmp (a
## crash between the write and the rename), the .bak (the last good save), else starts empty.
## A MISSING save never falls back to .bak: deleting it is how a person starts again. A file with
## no FORMAT section (written by hand, or by plain ConfigFile code) is whole if it has the [prefs]
## section.
const FORMAT := "safe_prefs"
const WHOLE := "safe_prefs_end"


## The file at `p` if it is a whole save, else null.
static func _load_whole(p: String) -> ConfigFile:
	var c := ConfigFile.new()
	if c.load(p) != OK:
		return null
	if c.has_section(FORMAT):
		return c if c.has_section(WHOLE) else null
	return c if c.has_section(SECTION) else null


## Keep an unreadable save beside it, out of the way of the next write: .bad, or .bad-<time> when
## an older .bad is there. An empty file holds nothing to keep. Under read_only the file stays
## where it is: nothing will write over it.
static func _set_aside(p: String) -> void:
	if read_only:
		return
	var f := FileAccess.open(p, FileAccess.READ)
	var size := f.get_length() if f != null else 0
	f = null
	if size == 0:
		DirAccess.remove_absolute(_absolute(p))
		return
	var bad := p + ".bad"
	if FileAccess.file_exists(bad):
		bad = p + ".bad-" + Time.get_datetime_string_from_system(false, false).replace(":", "").replace("-", "").replace("T", "-")
	if DirAccess.rename_absolute(_absolute(p), _absolute(bad)) != OK:
		DirAccess.copy_absolute(_absolute(p), _absolute(bad))
		DirAccess.remove_absolute(_absolute(p))
	push_warning("SafePrefs: %s could not be read; kept as %s" % [p, bad.get_file()])


static func has(key: String) -> bool:
	return _file().has_section_key(SECTION, key)


static func keys() -> PackedStringArray:
	var c := _file()
	return c.get_section_keys(SECTION) if c.has_section(SECTION) else PackedStringArray()


## The raw stored value, or `default_value`.
static func get_value(key: String, default_value: Variant = null) -> Variant:
	return _file().get_value(SECTION, key, default_value)


## An int, read leniently: an int, float or bool, or a string of digits (a value an older version
## stored as a string still reads as a number). Anything else is the default.
static func get_int(key: String, default_value: int = 0) -> int:
	if not has(key):
		return default_value
	var v: Variant = _file().get_value(SECTION, key)
	if v is int or v is float or v is bool:
		return int(v)
	if v is String and (v as String).is_valid_int():
		return (v as String).to_int()
	return default_value


static func get_float(key: String, default_value: float = 0.0) -> float:
	if not has(key):
		return default_value
	var v: Variant = _file().get_value(SECTION, key)
	if v is int or v is float:
		return float(v)
	if v is String and (v as String).is_valid_float():
		return (v as String).to_float()
	return default_value


static func get_string(key: String, default_value: String = "") -> String:
	if not has(key):
		return default_value
	return str(_file().get_value(SECTION, key))


## An int 0/1 underneath.
static func get_bool(key: String, default_value: bool) -> bool:
	return get_int(key, 1 if default_value else 0) != 0


static func set_value(key: String, value: Variant) -> void:
	_file().set_value(SECTION, key, value)
	_changed()


static func set_int(key: String, value: int) -> void:
	set_value(key, value)


static func set_float(key: String, value: float) -> void:
	set_value(key, value)


static func set_string(key: String, value: String) -> void:
	set_value(key, value)


static func set_bool(key: String, value: bool) -> void:
	set_value(key, 1 if value else 0)


## Several values in one write (a save sets the slot and the last slot together).
static func set_many(values: Dictionary) -> void:
	var c := _file()
	for k: String in values:
		c.set_value(SECTION, k, values[k])
	_changed()


static func delete(key: String) -> void:
	if has(key):
		_file().erase_section_key(SECTION, key)
		_changed()


## Every key gone. The empty file is still a whole save.
static func delete_all() -> void:
	_cfg = ConfigFile.new()
	_changed()


static func _changed() -> void:
	_dirty = true
	if autosave:
		_write()


## Write the file now if anything changed. Cheap when nothing did.
static func save() -> void:
	if _cfg == null or not _dirty:
		return
	_write()


static func _write() -> void:
	if read_only:
		_dirty = false
		return
	var p := path()
	var dir := _absolute(p).get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	# A fresh file, its marks first and last (FORMAT, WHOLE above), so a file cut short is known for one.
	var out := ConfigFile.new()
	out.set_value(FORMAT, "version", 1)
	if _cfg.has_section(SECTION):
		for k in _cfg.get_section_keys(SECTION):
			out.set_value(SECTION, k, _cfg.get_value(SECTION, k))
	out.set_value(WHOLE, "whole", true)
	var tmp := p + ".tmp"
	if out.save(tmp) == OK:
		# The save before this one is the last good one (an unreadable one was set aside when it was read): kept as .bak.
		if FileAccess.file_exists(p):
			DirAccess.copy_absolute(_absolute(p), _absolute(p + ".bak"))
		if DirAccess.rename_absolute(_absolute(tmp), _absolute(p)) == OK:
			_dirty = false
			return
		# The rename failed (some filesystems will not replace a file): write in place, and leave
		# no stale .tmp to be mistaken for a newer save.
		DirAccess.remove_absolute(_absolute(tmp))
	var err := out.save(p)
	if err != OK:
		push_error("SafePrefs: could not write %s (%s)" % [p, error_string(err)])
		return
	_dirty = false


static func _absolute(p: String) -> String:
	return ProjectSettings.globalize_path(p) if p.begins_with("user://") or p.begins_with("res://") else p
