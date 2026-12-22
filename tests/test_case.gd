extends RefCounted
## The base of a test file: tests/test_*.gd extends this and does its checks in run().
## A failed check prints "    FAIL  [section] what"; the runner (tests/run.gd) sums them.
## run() must end with `finished = true`: a script error stops a function where it was, and the
## runner fails a test that never reached its end.
##
## Files a test writes go under scratch_dir(), a folder of its own in user://, emptied when asked
## for and removed by remove_scratch() at the end.

const SCRATCH_ROOT := "user://safe_saves_tests"

var passed := 0
var failed := 0
var finished := false
var _section := ""
var _scratch := ""


func run() -> void:
	finished = true


func section(title: String) -> void:
	_section = title
	print("  · %s" % title)


func check(ok: bool, what: String) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
		print("    FAIL  %s%s" % [("[%s] " % _section) if _section != "" else "", what])
	return ok


func eq(actual: Variant, expected: Variant, what: String) -> bool:
	return check(actual == expected, "%s: %s, expected %s" % [what, actual, expected])


func near(actual: float, expected: float, tolerance: float, what: String) -> bool:
	return check(absf(actual - expected) <= tolerance, "%s: %s, expected %s" % [what, actual, expected])


## An empty folder for this test's files.
func scratch_dir(name: String) -> String:
	_scratch = SCRATCH_ROOT.path_join(name)
	remove_tree(_scratch)
	DirAccess.make_dir_recursive_absolute(abs_path(_scratch))
	return _scratch


## Remove this test's folder, and the root of them when it is the last. True when it is gone.
func remove_scratch() -> bool:
	if _scratch == "":
		return true
	remove_tree(_scratch)
	var gone := not DirAccess.dir_exists_absolute(abs_path(_scratch))
	DirAccess.remove_absolute(abs_path(SCRATCH_ROOT))      # fails, harmlessly, while another test's folder is in it
	return gone


static func remove_tree(folder: String) -> void:
	var at := abs_path(folder)
	if not DirAccess.dir_exists_absolute(at):
		return
	var dir := DirAccess.open(at)
	if dir == null:
		return
	dir.include_hidden = true      # a dot-file is hidden on Linux and macOS, and would be left behind
	for d in dir.get_directories():
		remove_tree(at.path_join(d))
	for f in dir.get_files():
		DirAccess.remove_absolute(at.path_join(f))
	DirAccess.remove_absolute(at)


static func abs_path(p: String) -> String:
	return ProjectSettings.globalize_path(p)


## Write `text` to `file`, making its folder.
static func write_file(file: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(abs_path(file.get_base_dir()))
	var f := FileAccess.open(file, FileAccess.WRITE)
	f.store_string(text)
	f.close()


static func write_bytes(file: String, bytes: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(abs_path(file.get_base_dir()))
	var f := FileAccess.open(file, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


## The names of the files in `folder`, sorted.
static func files_in(folder: String) -> Array:
	var names := Array(DirAccess.get_files_at(abs_path(folder)))
	names.sort()
	return names
