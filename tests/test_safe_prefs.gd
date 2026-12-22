extends "res://tests/test_case.gd"
## SafePrefs: typed and lenient reads, crash-safe writes and the .tmp recovery, a save that cannot
## be read kept as .bad, the write modes, read_only.


func run() -> void:
	var dir := scratch_dir("prefs")
	var file := dir.path_join("prefs.cfg")
	SafePrefs.use_file(file)
	SafePrefs.autosave = true
	SafePrefs.read_only = false

	section("values")
	SafePrefs.set_int("music_on", 0)
	SafePrefs.set_float("volume", 0.25)
	SafePrefs.set_string("initials", "AB")
	SafePrefs.set_bool("seen", true)
	eq(SafePrefs.get_int("music_on", 1), 0, "an int")
	near(SafePrefs.get_float("volume", 1.0), 0.25, 1e-6, "a float")
	eq(SafePrefs.get_string("initials"), "AB", "a string")
	check(SafePrefs.get_bool("seen", false), "a bool (an int underneath)")
	eq(SafePrefs.get_int("absent", 42), 42, "an absent key is the default")
	SafePrefs.set_string("old_number", "17")
	eq(SafePrefs.get_int("old_number", 0), 17, "a number stored as a string reads as an int")
	eq(SafePrefs.get_int("initials", 5), 5, "a string that is no number is the default, not 0")
	SafePrefs.set_many({"slot.0": "a|b", "last_slot": 0})
	eq(SafePrefs.get_string("slot.0"), "a|b", "set_many writes several")
	SafePrefs.delete("last_slot")
	check(not SafePrefs.has("last_slot"), "delete")

	section("on disk, crash-safely")
	check(FileAccess.file_exists(file), "autosave wrote the file")
	check(not FileAccess.file_exists(file + ".tmp"), "and left no .tmp beside it")
	SafePrefs.reread()
	eq(SafePrefs.get_string("initials"), "AB", "a reread reads it back")
	# A crash between the write and the rename: only the .tmp is whole.
	DirAccess.copy_absolute(abs_path(file), abs_path(file + ".tmp"))
	write_file(file, "garbage that is no config file")
	SafePrefs.reread()
	eq(SafePrefs.get_string("initials"), "AB", "an unreadable prefs.cfg is replaced by the complete .tmp")
	SafePrefs.use_file(dir.path_join("fresh.cfg"))
	eq(SafePrefs.keys().size(), 0, "a missing file is an empty one")

	section("crash recovery: a finished .tmp and no main file")
	var crash := dir.path_join("crash.cfg")
	write_file(crash + ".tmp", "[%s]\n\nversion=1\n\n[prefs]\n\nstars=12\n\n[%s]\n\nwhole=true\n" % [SafePrefs.FORMAT, SafePrefs.WHOLE])
	SafePrefs.use_file(crash)
	eq(SafePrefs.get_int("stars", -1), 12, "the finished .tmp is read")
	check(FileAccess.file_exists(crash), "  and put in the main file's place")
	check(not FileAccess.file_exists(crash + ".tmp"), "  and no .tmp is left")
	SafePrefs.reread()
	eq(SafePrefs.get_int("stars", -1), 12, "  and the main file reads back the same")

	section("crash recovery: a truncated .tmp beside a good main file")
	var good := dir.path_join("good.cfg")
	SafePrefs.use_file(good)
	SafePrefs.set_int("stars", 5)
	var good_bytes := FileAccess.get_file_as_bytes(good)
	# The crash came mid-write: the .tmp has its opening mark and a newer value, and no end mark.
	write_file(good + ".tmp", "[%s]\n\nversion=1\n\n[prefs]\n\nstars=99\n" % SafePrefs.FORMAT)
	SafePrefs.reread()
	eq(SafePrefs.get_int("stars", -1), 5, "the good main file wins")
	check(FileAccess.get_file_as_bytes(good) == good_bytes, "  and is untouched by the load")
	check(not FileAccess.file_exists(good + ".bad"), "  and nothing is set aside")
	SafePrefs.set_int("stars", 6)
	check(not FileAccess.file_exists(good + ".tmp"), "the next write replaces the stale .tmp and leaves none")
	SafePrefs.reread()
	eq(SafePrefs.get_int("stars", -1), 6, "  and the new value is the one on disk")
	# The same truncated .tmp with NO main file is not a save either.
	var cut := dir.path_join("cut.cfg")
	write_file(cut + ".tmp", "[%s]\n\nversion=1\n\n[prefs]\n\nstars=99\n" % SafePrefs.FORMAT)
	SafePrefs.use_file(cut)
	eq(SafePrefs.keys().size(), 0, "a truncated .tmp alone is not read: start empty")

	section("a save that cannot be read is kept, never written over")
	var keep := dir.path_join("keep.cfg")
	SafePrefs.use_file(keep)
	SafePrefs.set_int("stars", 7)                                  # the first save
	SafePrefs.set_int("stars", 9)                                  # the second: the first is now .bak
	check(FileAccess.file_exists(keep + ".bak"), "a write keeps the save before it as .bak")
	var whole := FileAccess.get_file_as_string(keep)
	check(whole.contains("[%s]" % SafePrefs.FORMAT) and whole.strip_edges().ends_with("whole=true"), "a save opens with its mark and ends with its end mark")
	# Truncated: a save cut off before its end (the end mark missing), though what is left parses.
	var truncated := whole.substr(0, whole.find("[%s]" % SafePrefs.WHOLE))
	write_file(keep, truncated)
	SafePrefs.reread()
	eq(SafePrefs.get_int("stars", -1), 7, "a truncated save: the last good .bak is read")
	check(FileAccess.file_exists(keep + ".bad"), "  and the truncated file is kept as .bad")
	eq(FileAccess.get_file_as_string(keep + ".bad"), truncated, "  the .bad file is the truncated save, byte for byte")
	check(_loads(keep) and SafePrefs.get_int("stars", -1) == 7, "  and the save is whole again on disk")
	# Garbage bytes, with a .bad already there: the second is kept beside it, timestamped.
	var garbage := PackedByteArray([0, 255, 13, 91, 1, 2, 3, 61, 34, 200, 10, 7])
	write_bytes(keep, garbage)
	SafePrefs.reread()
	eq(SafePrefs.get_int("stars", -1), 7, "garbage bytes: the .bak is read")
	var bads := files_in(dir).filter(func(f: String) -> bool: return f.begins_with("keep.cfg.bad"))
	eq(bads.size(), 2, "  and kept too, beside the older .bad (timestamped), nothing written over")
	var stamped: Array = bads.filter(func(f: String) -> bool: return f != "keep.cfg.bad")
	check(stamped.size() == 1 and FileAccess.get_file_as_bytes(dir.path_join(stamped[0])) == garbage, "  the timestamped .bad equals the corrupt bytes")
	eq(FileAccess.get_file_as_string(keep + ".bad"), truncated, "  and the first .bad is still the first")
	# Garbage with no .bak and no .tmp: empty, but the garbage stays on disk.
	var lone := dir.path_join("lone.cfg")
	var lone_text := "[prefs]\nstars=\"unterminated\nmore="
	write_file(lone, lone_text)
	SafePrefs.use_file(lone)
	eq(SafePrefs.keys().size(), 0, "an unreadable save with nothing beside it: start empty")
	SafePrefs.set_int("k", 1)
	eq(FileAccess.get_file_as_string(lone + ".bad"), lone_text, "  and the next save leaves the unreadable one untouched as .bad")
	# An empty file (a crash in an in-place write): the .bak.
	SafePrefs.use_file(keep)
	write_file(keep, "")
	SafePrefs.reread()
	eq(SafePrefs.get_int("stars", -1), 7, "an empty file: the .bak is read")
	# A crash between the write and the rename: the save gone, the .tmp whole.
	SafePrefs.set_int("stars", 11)
	DirAccess.rename_absolute(abs_path(keep), abs_path(keep + ".tmp"))
	SafePrefs.reread()
	eq(SafePrefs.get_int("stars", -1), 11, "a crash between the write and the rename: the whole .tmp is read")
	check(FileAccess.file_exists(keep) and not FileAccess.file_exists(keep + ".tmp"), "  and put in its place")
	# A save deleted on purpose is gone: the .bak never brings it back.
	DirAccess.remove_absolute(abs_path(keep))
	SafePrefs.reread()
	eq(SafePrefs.keys().size(), 0, "a save that is not there is a fresh start, not the .bak")
	# Start over: an empty save is a save, not an unreadable one.
	SafePrefs.set_int("stars", 3)
	SafePrefs.delete_all()
	SafePrefs.reread()
	eq(SafePrefs.keys().size(), 0, "delete_all's empty save reads as empty, not as the .bak")
	# A file without the marks (written by plain ConfigFile code) reads as it is.
	var old := dir.path_join("old.cfg")
	write_file(old, "[prefs]\n\nstars=4\n")
	SafePrefs.use_file(old)
	eq(SafePrefs.get_int("stars", -1), 4, "a file without the marks is read as it is")
	check(not FileAccess.file_exists(old + ".bad"), "  and not set aside")

	section("write modes")
	var manual := dir.path_join("manual.cfg")
	SafePrefs.use_file(manual)
	SafePrefs.autosave = false
	SafePrefs.set_int("k", 1)
	check(not FileAccess.file_exists(manual), "autosave off: a set only marks the file dirty")
	SafePrefs.save()
	check(FileAccess.file_exists(manual), "save() writes it")
	SafePrefs.autosave = true
	SafePrefs.use_file(dir.path_join("sub/folder/deep.cfg"))
	SafePrefs.set_int("k", 3)
	check(FileAccess.file_exists(dir.path_join("sub/folder/deep.cfg")), "a file in a folder not made yet: the folder is made")

	section("read_only writes nothing")
	var ro := dir.path_join("ro")
	var never := ro.path_join("never.cfg")
	SafePrefs.use_file(never)
	SafePrefs.read_only = true
	SafePrefs.set_int("k", 2)
	SafePrefs.set_many({"a": 1, "b": 2})
	SafePrefs.delete("a")
	SafePrefs.save()
	eq(SafePrefs.get_int("k", 0), 2, "a set is kept in memory")
	check(not DirAccess.dir_exists_absolute(abs_path(ro)), "no file, no .tmp, not even the folder")
	# An existing save: read, changed in memory, the bytes on disk the same.
	SafePrefs.read_only = false
	var there := ro.path_join("there.cfg")
	SafePrefs.use_file(there)
	SafePrefs.set_int("stars", 1)
	SafePrefs.set_int("stars", 2)
	var before := FileAccess.get_file_as_bytes(there)
	var before_files := files_in(ro)
	SafePrefs.read_only = true
	SafePrefs.reread()
	eq(SafePrefs.get_int("stars", -1), 2, "an existing save is read")
	SafePrefs.set_int("stars", 50)
	SafePrefs.delete_all()
	SafePrefs.save()
	check(FileAccess.get_file_as_bytes(there) == before, "  and its bytes are the same after sets, delete_all and save()")
	eq(files_in(ro), before_files, "  and no file was added beside it")
	# An unreadable save: not moved, not replaced.
	write_file(there, "garbage that is no config file")
	SafePrefs.reread()
	eq(SafePrefs.get_int("stars", -1), 1, "an unreadable save: the .bak is read")
	eq(FileAccess.get_file_as_string(there), "garbage that is no config file", "  and the unreadable file stays where it is")
	eq(files_in(ro), before_files, "  with no .bad and nothing else written")
	SafePrefs.read_only = false

	section("first_run")
	var ran: Array[int] = []
	SafePrefs.first_run = func() -> void: ran.append(1)
	SafePrefs.use_file(dir.path_join("other.cfg"))
	SafePrefs.keys()
	eq(ran.size(), 0, "not called for a file chosen with use_file()")
	SafePrefs.first_run = Callable()

	SafePrefs.use_file("")
	check(remove_scratch(), "the scratch folder is removed")
	finished = true


func _loads(f: String) -> bool:
	var c := ConfigFile.new()
	return c.load(f) == OK and c.has_section(SafePrefs.WHOLE)
