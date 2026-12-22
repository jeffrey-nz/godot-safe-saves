extends "res://tests/test_case.gd"
## SafeSaves: whole writes, whole numbers, the .bad copy, what a crash leaves behind, the web's
## in-place write (its branch taken on the desktop), the verified backup, the carry-over.


func run() -> void:
	var dir := scratch_dir("saves")
	SafeSaves.use_dir(dir)
	SafeSaves.in_place = false
	var g := SafeSaves.path("progress.json")

	section("json on disk")
	check(SafeSaves.write_json(g, {"scores": [10, 20], "volume": 0.5, "level": 10}), "write_json")
	check(not FileAccess.file_exists(g + ".tmp"), "no .tmp left beside it")
	var d: Dictionary = SafeSaves.read_dict(g)
	eq(typeof(d["level"]), TYPE_INT, "a whole number reads back as an int (10, not 10.0)")
	eq(typeof(d["volume"]), TYPE_FLOAT, "a fraction stays a float")
	eq(typeof((d["scores"] as Array)[0]), TYPE_INT, "all the way down")
	eq(typeof(SafeSaves.read_dict(g, false)["level"]), TYPE_FLOAT, "read_dict(path, false): numbers as JSON gives them")
	check(SafeSaves.read_json(SafeSaves.path("absent.json")) == null, "a missing file is null")
	eq(SafeSaves.read_dict(SafeSaves.path("absent.json")), {}, "...and {} as a dict")
	check(SafeSaves.write_json(SafeSaves.path("deep/er/file.json"), {"a": 1}), "a folder not made yet is made")
	check(SafeSaves.exists(SafeSaves.path("deep/er/file.json")), "...and the file is in it")
	SafeSaves.write_json(g, {"a": 1}, "")
	eq(FileAccess.get_file_as_string(g), "{\"a\":1}", "indent \"\" writes one line")

	section("a corrupt save is kept, then started fresh")
	var corrupt := "{\"scores\": [1, 2".to_utf8_buffer()
	corrupt.append_array(PackedByteArray([0, 255, 254, 10]))
	write_bytes(g, corrupt)
	eq(SafeSaves.read_dict(g), {}, "a corrupt save reads as {}")
	check(FileAccess.file_exists(g + ".bad"), "...and a copy is kept as .bad before anything writes over it")
	check(FileAccess.get_file_as_bytes(g + ".bad") == corrupt, "the .bad copy equals the corrupt bytes")
	check(FileAccess.get_file_as_bytes(g) == corrupt, "the corrupt file itself is still there until the game writes")
	check(SafeSaves.write_json(g, {"scores": []}), "the game writes its fresh save")
	check(FileAccess.get_file_as_bytes(g + ".bad") == corrupt, "...and the .bad copy still equals the corrupt bytes")
	eq(SafeSaves.read_dict(g), {"scores": []}, "...and the fresh save reads back")

	section("what a crash mid-write leaves: a truncated .tmp beside a good file")
	var s := SafeSaves.path("slot.json")
	SafeSaves.write_json(s, {"day": 3})
	var good := FileAccess.get_file_as_bytes(s)
	write_file(s + ".tmp", "{\"day\": 4, \"mon")
	eq(SafeSaves.read_dict(s), {"day": 3}, "the good file wins")
	check(FileAccess.get_file_as_bytes(s) == good, "...and is untouched by the read")
	check(not FileAccess.file_exists(s + ".bad"), "...and nothing is set aside")
	check(SafeSaves.write_json(s, {"day": 5}), "the next write goes through")
	check(not FileAccess.file_exists(s + ".tmp"), "...and replaces the stale .tmp, leaving none")
	eq(SafeSaves.read_dict(s), {"day": 5}, "...and the new save is the one on disk")

	section("the web's write: in place (the branch, taken on the desktop)")
	var w := SafeSaves.path("web.json")
	write_file(w + ".tmp", "planted")                              # a .tmp write would replace this and rename it away
	SafeSaves.in_place = true
	check(SafeSaves.write_json(w, {"coins": 4}), "write_json in place")
	eq(SafeSaves.read_dict(w), {"coins": 4}, "the file holds the save")
	eq(FileAccess.get_file_as_string(w + ".tmp"), "planted", "no .tmp was written and none was renamed")
	check(SafeSaves.write_json(w, {"coins": 5}), "a second write over the first")
	eq(SafeSaves.read_dict(w), {"coins": 5}, "...is the one read back")
	check(SafeSaves.write_text(SafeSaves.path("web/sub/note.txt"), "hello"), "a folder not made yet is made in place too")
	eq(FileAccess.get_file_as_string(SafeSaves.path("web/sub/note.txt")), "hello", "...and the text is in it")
	SafeSaves.in_place = false
	check(SafeSaves.write_json(w, {"coins": 6}), "back to the .tmp write")
	check(not FileAccess.file_exists(w + ".tmp"), "...which uses the .tmp and renames it away")
	SafeSaves.in_place = OS.has_feature("web")
	check(not SafeSaves.in_place, "in_place is off by default off the web")

	section("a backup, byte for byte, verified, that refuses to overwrite")
	var src := SafeSaves.path("old_save.dat")
	var bytes := PackedByteArray([123, 0, 255, 128, 13, 10, 10, 13, 0, 0, 200, 34, 125])
	write_bytes(src, bytes)
	var dst := SafeSaves.path("backups/old_save.v1.dat")
	check(SafeSaves.copy_bytes(src, dst), "copy_bytes makes the backup (and its folder) and says it is verified")
	check(FileAccess.get_file_as_bytes(dst) == bytes, "byte for byte")
	write_file(src, "{\"stars\": 0}")
	check(not SafeSaves.copy_bytes(src, dst), "a second copy is refused")
	check(FileAccess.get_file_as_bytes(dst) == bytes, "and the first is untouched")
	check(not SafeSaves.copy_bytes(SafeSaves.path("absent.dat"), SafeSaves.path("backups/absent.dat")), "a source that is not there: refused")
	check(not SafeSaves.exists(SafeSaves.path("backups/absent.dat")), "...and no backup is made of nothing")

	section("carrying an older version's files over, once")
	var older := dir.path_join("older_folder")
	write_file(older.path_join("progress.json"), "{\"from\": \"older\"}")
	write_file(older.path_join("run.json"), "{\"lives\": 3}")
	SafeSaves.use_dir(dir.path_join("game"))
	var files: Array[String] = ["progress.json", "run.json"]
	eq(SafeSaves.carry_over_from(older, files), 2, "both files copied")
	eq(SafeSaves.read_dict(SafeSaves.path("run.json")), {"lives": 3}, "...as they were")
	SafeSaves.delete(SafeSaves.path("run.json"))
	eq(SafeSaves.carry_over_from(older, files), 0, "never again: a run deleted later is not brought back")
	check(not FileAccess.file_exists(SafeSaves.path("run.json")), "the deleted run stays deleted")

	SafeSaves.use_dir("")
	eq(SafeSaves.dir(), "user://", "use_dir(\"\") goes back to user://")
	check(remove_scratch(), "the scratch folder is removed")
	finished = true
