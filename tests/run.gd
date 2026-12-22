extends SceneTree
## The headless tests: a compile check of every script and scene in the repo, then every
## tests/test_*.gd.
##
##   godot --headless --path . --import              once, and after adding a class_name script
##   godot --headless --path . --script tests/run.gd
##
## Exit 0 means every script loaded and every check passed. Also read the output for
## "SCRIPT ERROR": Godot prints one for a runtime error and carries on.

const SCRIPT_DIRS: Array[String] = ["res://addons/safe_saves", "res://tests"]
const TEST_DIR := "res://tests"


func _init() -> void:
	_main.call_deferred()


func _main() -> void:
	var bad := 0
	var seen := 0
	for dir in SCRIPT_DIRS:
		for f: String in _sorted(dir):
			if not (f.ends_with(".gd") or f.ends_with(".tscn")):
				continue
			seen += 1
			var res: Resource = load(dir.path_join(f))
			var ok := res != null
			if ok and res is GDScript:
				ok = (res as GDScript).can_instantiate()
			if not ok:
				bad += 1
				print("  FAIL  %s does not load" % dir.path_join(f))
	print("%s  compile: %d files, %d failed" % ["PASS" if bad == 0 else "FAIL", seen, bad])
	if bad > 0:
		quit(1)
		return

	var base: Script = load(TEST_DIR.path_join("test_case.gd"))
	var passed := 0
	var failed := 0
	for f: String in _sorted(TEST_DIR):
		if not (f.begins_with("test_") and f.ends_with(".gd")) or f == "test_case.gd":
			continue
		var script: GDScript = load(TEST_DIR.path_join(f))
		if script.get_base_script() != base:
			continue                                   # a helper living beside the tests
		var t: RefCounted = script.new()
		print(f.get_basename())
		await t.call("run")
		if not t.get("finished"):
			t.set("failed", int(t.get("failed")) + 1)
			print("    FAIL  %s stopped before its end (a script error above)" % f)
		print("  %s  %s: %d passed, %d failed" % ["PASS" if t.get("failed") == 0 else "FAIL", f.get_basename(),
				t.get("passed"), t.get("failed")])
		passed += int(t.get("passed"))
		failed += int(t.get("failed"))
	if passed + failed == 0:
		print("FAIL  no test ran")
		quit(1)
		return
	print("%s  %d checks, %d failed" % ["PASS" if failed == 0 else "FAIL", passed + failed, failed])
	quit(1 if failed > 0 else 0)


func _sorted(dir: String) -> Array:
	var files := Array(DirAccess.get_files_at(dir))
	files.sort()
	return files
