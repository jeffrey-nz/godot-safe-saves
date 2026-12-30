class_name SafeSaves
extends RefCounted
## SafeSaves: save files on disk, written so a crash, a dead battery or a phone killing the app
## mid-write leaves the old file or the new one and never half of one.
##
##   var d: Dictionary = SafeSaves.read_dict(SafeSaves.path("progress.json"))
##   SafeSaves.write_json(SafeSaves.path("progress.json"), {"best": 120})
##
## This moves Dictionaries to and from disk; what is IN them is the game's. Unknown fields are
## kept as read.
##
## ── HOW IT WRITES ──────────────────────────────────────────────────────────────────────
##
## Beside the file (<file>.tmp), flushed and checked, then renamed over it, EXCEPT on the web:
## Godot copies a file to IndexedDB when it is CLOSED after writing, and a rename is never synced,
## so there the file is written in place and IndexedDB is what makes it whole. A write whose
## rename fails falls back to writing in place rather than to failing.
##
## A crash between the two during a file's FIRST write leaves a finished .tmp and no file. The next
## exists() or read puts that .tmp in its place, if it is whole JSON. A file that is there always
## wins over a .tmp beside it.
##
## Whole numbers read back as ints (Godot's JSON reads every number as a float, and writing 10.0
## back would change a file another program wrote as 10). A corrupt file is copied to .bad BEFORE
## anything else can write. copy_bytes is a byte-for-byte backup that refuses to overwrite and is
## verified by reading it back: for the untouched copy of an older version's save, which may be
## the only backup of a player's progress.
##
## ── WHOSE FILES ────────────────────────────────────────────────────────────────────────
##
## dir() is user://, or the folder given to use_dir(), so a test run never reads or changes a
## player's files.

const DEFAULT_DIR := "user://"

## Write in place, with no .tmp and no rename. True on the web, where that is the write that
## reaches IndexedDB. A plain property so that a test can take the web's branch on a desktop.
static var in_place: bool = OS.has_feature("web")

static var _dir := ""


## The folder the files live in: use_dir()'s, else user://.
static func dir() -> String:
	if _dir == "":
		_dir = DEFAULT_DIR
	return _dir


## Point the files at another folder (tests). "" goes back to user://.
static func use_dir(folder: String) -> void:
	_dir = folder


static func path(file: String) -> String:
	return dir().path_join(file)


## True when the file is there, or a finished .tmp of it was and has just been put in its place.
static func exists(file_path: String) -> bool:
	return FileAccess.file_exists(file_path) or _recover(file_path)


## Remove the file, and any .tmp a crash left beside it, so that a deleted save is not recovered.
static func delete(file_path: String) -> void:
	for p: String in [file_path, file_path + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(absolute(p))


# ── READING ──────────────────────────────────────────────────────────────────────────────

## The file is missing: if a crash left its first write finished in the .tmp and not yet renamed,
## rename it now. True when the file is there afterwards. Only a whole JSON object or array counts: a
## bare number or word can be cut short and still parse. Never on the web, which writes no .tmp.
static func _recover(file_path: String) -> bool:
	var tmp := file_path + ".tmp"
	if in_place or not FileAccess.file_exists(tmp):
		return false
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(tmp)) != OK or not (json.data is Dictionary or json.data is Array):
		return false
	if DirAccess.rename_absolute(absolute(tmp), absolute(file_path)) != OK:
		push_warning("SafeSaves: %s is missing and its finished .tmp could not be put in its place" % file_path)
		return false
	push_warning("SafeSaves: %s was missing; recovered it from %s" % [file_path, tmp.get_file()])
	return true


## A JSON file, parsed; null when missing, empty or unreadable. Whole numbers come back as ints
## unless `whole_numbers` is false.
static func read_json(file_path: String, whole_numbers := true) -> Variant:
	if not exists(file_path):
		return null
	var text := FileAccess.get_file_as_string(file_path)
	if text.strip_edges() == "":
		return null
	var json := JSON.new()
	if json.parse(text) != OK:
		return null
	return to_whole_numbers(json.data) if whole_numbers else json.data


## read_json for a file that should hold a Dictionary: {} when absent, and when it is there but
## does not parse, a copy kept as <file>.bad FIRST (the next write would overwrite it, and a
## truncated save is recoverable where a clobbered one is not), then {}. `whole_numbers` false
## keeps every number a float, as JSON gives them.
static func read_dict(file_path: String, whole_numbers := true) -> Dictionary:
	if not exists(file_path):
		return {}
	var v: Variant = read_json(file_path, whole_numbers)
	if v is Dictionary:
		return v
	keep_bad(file_path)
	return {}


## Copy an unreadable save to <file>.bad, once per failure, before anything writes over it.
static func keep_bad(file_path: String) -> void:
	var err := DirAccess.copy_absolute(absolute(file_path), absolute(file_path + ".bad"))
	if err != OK:
		push_warning("SafeSaves: could not keep the corrupt %s as .bad: %s" % [file_path, error_string(err)])
	else:
		push_warning("SafeSaves: %s did not parse; kept it as %s.bad and started fresh" % [file_path, file_path.get_file()])


## Floats with no fraction as ints, all the way down. Pure.
static func to_whole_numbers(v: Variant) -> Variant:
	if v is float:
		var f: float = v
		if is_finite(f) and f == floorf(f) and absf(f) < 9.0e15:
			return int(f)
		return f
	if v is Array:
		var a: Array = v
		for i in a.size():
			a[i] = to_whole_numbers(a[i])
		return a
	if v is Dictionary:
		var d: Dictionary = v
		for k: Variant in d.keys():
			d[k] = to_whole_numbers(d[k])
		return d
	return v


# ── WRITING ──────────────────────────────────────────────────────────────────────────────

## Write `data` as JSON (`indent` "    " by default, "" for one line; keys in the order they were
## put; floats at full precision), crash-safely. True when it is on disk.
static func write_json(file_path: String, data: Variant, indent := "    ") -> bool:
	return write_text(file_path, JSON.stringify(data, indent, false, true))


## Write text beside the file and rename it over; on the web (in_place), in place. A rename that
## fails writes in place rather than losing the save.
static func write_text(file_path: String, text: String) -> bool:
	var base := file_path.get_base_dir()
	if base != "" and not DirAccess.dir_exists_absolute(absolute(base)):
		DirAccess.make_dir_recursive_absolute(absolute(base))
	if in_place:
		return _write_in_place(file_path, text)
	var tmp := file_path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_warning("SafeSaves: could not write %s (%s)" % [tmp, error_string(FileAccess.get_open_error())])
		return _write_in_place(file_path, text)
	var ok := f.store_string(text)
	f.flush()
	ok = ok and f.get_error() == OK
	f.close()
	if not ok:
		push_warning("SafeSaves: writing %s failed (disk full?)" % tmp)
		DirAccess.remove_absolute(absolute(tmp))
		return false
	if DirAccess.rename_absolute(absolute(tmp), absolute(file_path)) == OK:
		return true
	push_warning("SafeSaves: the .tmp swap for %s failed; writing in place" % file_path)
	DirAccess.remove_absolute(absolute(tmp))
	return _write_in_place(file_path, text)


static func _write_in_place(file_path: String, text: String) -> bool:
	var g := FileAccess.open(file_path, FileAccess.WRITE)
	if g == null:
		push_warning("SafeSaves: could not write %s (%s)" % [file_path, error_string(FileAccess.get_open_error())])
		return false
	var ok := g.store_string(text)
	g.close()
	return ok


# ── BACKUPS AND CARRY-OVER ───────────────────────────────────────────────────────────────

## A byte-for-byte copy that refuses to overwrite `dst`, verified by reading it back. For the
## untouched copy of an older build's save, taken before the new build writes anything.
static func copy_bytes(src: String, dst: String) -> bool:
	if FileAccess.file_exists(dst) or not FileAccess.file_exists(src):
		return false
	var bytes := FileAccess.get_file_as_bytes(src)
	if bytes.is_empty() and FileAccess.get_open_error() != OK:
		push_warning("SafeSaves: could not read %s to back it up" % src)
		return false
	var folder := dst.get_base_dir()
	if folder != "" and not DirAccess.dir_exists_absolute(absolute(folder)):
		DirAccess.make_dir_recursive_absolute(absolute(folder))
	var f := FileAccess.open(dst, FileAccess.WRITE)
	if f == null:
		push_warning("SafeSaves: could not write the backup %s" % dst)
		return false
	f.store_buffer(bytes)
	f.close()
	var ok := FileAccess.get_file_as_bytes(dst) == bytes
	if ok:
		print("SafeSaves: kept %s as %s" % [src.get_file(), dst])
	else:
		push_warning("SafeSaves: the backup %s does not match its source" % dst)
	return ok


## Copy `files` from the folder `src` (an older version's save folder) into dir() the first time
## this is asked (the first file not here yet, and no `mark` file), then write the mark so a save
## deleted later is not brought back. Returns how many were copied.
static func carry_over_from(src: String, files: Array[String], mark := ".carried_over") -> int:
	if src == "" or files.is_empty() or FileAccess.file_exists(path(mark)):
		return 0
	var copied := 0
	if not FileAccess.file_exists(path(files[0])):
		for file in files:
			var from := src.path_join(file)
			var to := path(file)
			if FileAccess.file_exists(from) and not FileAccess.file_exists(to):
				if not DirAccess.dir_exists_absolute(absolute(dir())):
					DirAccess.make_dir_recursive_absolute(absolute(dir()))
				if DirAccess.copy_absolute(absolute(from), absolute(to)) == OK:
					copied += 1
	var m := FileAccess.open(path(mark), FileAccess.WRITE)
	if m != null:
		m.store_string("looked in %s, copied %d\n" % [src, copied])
		m.close()
	if copied > 0:
		print("SafeSaves: carried %d file(s) over from %s" % [copied, src])
	return copied


## DirAccess's *_absolute calls want a real path, not user:// or res://.
static func absolute(p: String) -> String:
	return ProjectSettings.globalize_path(p) if p.begins_with("user://") or p.begins_with("res://") else p
