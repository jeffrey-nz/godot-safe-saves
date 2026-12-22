extends "res://tests/test_case.gd"
## BackStack: the back gesture answered by the screen showing, newest panel first, the title last.


func run() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	BackStack.clear()
	BackStack.record = true
	var said: Array[String] = []

	section("a stack of handlers, newest first")
	var screen := func() -> bool:
		said.append("screen")
		return true
	var panel := func() -> bool:
		said.append("panel")
		return true
	var dialog := func() -> bool:
		said.append("dialog")
		return true
	var passes := func() -> bool:
		said.append("passes")
		return false
	BackStack.push(screen)
	BackStack.push(panel)
	BackStack.push(dialog)
	eq(BackStack.depth(), 3, "three pushed")
	check(BackStack.go_back(), "a handler took it")
	eq(said, ["dialog"] as Array[String], "the newest answers first, and the ones under it are not asked")
	BackStack.pop(dialog)
	said.clear()
	BackStack.go_back()
	eq(said, ["panel"] as Array[String], "the dialog popped: the panel under it answers")
	BackStack.pop(panel)
	said.clear()
	BackStack.go_back()
	eq(said, ["screen"] as Array[String], "the panel popped: the screen answers")
	BackStack.push(passes)
	said.clear()
	BackStack.go_back()
	eq(said, ["passes", "screen"] as Array[String], "a handler returning false lets the one under it try")
	BackStack.push(screen)
	eq(BackStack.depth(), 2, "pushing one already there moves it to the top, never twice")
	said.clear()
	BackStack.go_back()
	eq(said, ["screen"] as Array[String], "...and it now answers before the one that was above it")
	BackStack.push(panel)
	BackStack.push(dialog)
	BackStack.pop(panel)
	said.clear()
	BackStack.go_back()
	eq(said, ["dialog"] as Array[String], "pop takes a handler from the middle and leaves the order of the rest")
	eq(BackStack.recorded, ["handled", "handled", "handled", "handled", "handled", "handled"] as Array[String], "every press so far was handled")
	BackStack.clear()
	eq(BackStack.depth(), 0, "clear forgets them all")

	section("the root: the game's own question, else quit")
	BackStack.recorded.clear()
	check(not BackStack.go_back(), "nothing on the stack and no at_root: it quits")
	eq(BackStack.recorded, ["quit"] as Array[String], "...(recorded, not done, while a test asks)")
	BackStack.push(passes)
	BackStack.recorded.clear()
	said.clear()
	check(not BackStack.go_back(), "every handler passing is the same as none")
	eq(said, ["passes"] as Array[String], "...after it was asked")
	eq(BackStack.recorded, ["quit"] as Array[String], "...and it quits")
	BackStack.clear()
	BackStack.at_root = func() -> bool:
		said.append("quit?")
		return true
	said.clear()
	BackStack.recorded.clear()
	check(BackStack.go_back(), "at_root answers: the title asks before quitting")
	eq(said, ["quit?"] as Array[String], "...it was asked")
	eq(BackStack.recorded, ["root"] as Array[String], "...and nothing quits")
	BackStack.push(screen)
	said.clear()
	BackStack.go_back()
	eq(said, ["screen"] as Array[String], "a handler is asked before at_root")
	BackStack.pop(screen)
	var gone := Node.new()
	BackStack.push(gone.get_child_count.bind())
	gone.free()
	check(BackStack.go_back() and BackStack.depth() == 0, "a handler whose object was freed is skipped and dropped")

	section("the platform's notification")
	BackStack.clear()
	var holder := Node.new()
	check(BackStack.install(holder) == null, "install with an anchor outside the tree does nothing")
	tree.root.add_child(holder)
	var node := BackStack.install(holder)
	await tree.process_frame
	check(not tree.is_quit_on_go_back(), "install turns Godot's own quit-on-back off")
	check(node != null and node.is_inside_tree() and node.get_parent() == tree.root, "the listener is under the root")
	check(BackStack.install(holder) == node, "a second install returns the same listener")
	BackStack.push(screen)
	said.clear()
	tree.root.propagate_notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	eq(said, ["screen"] as Array[String], "NOTIFICATION_WM_GO_BACK_REQUEST reaches the handler, once")
	said.clear()
	check(BackStack.go_back(holder), "go_back(), as a key would call it")
	eq(said, ["screen"] as Array[String], "...does what the gesture does")
	tree.set_quit_on_go_back(true)
	holder.queue_free()
	node.queue_free()
	await tree.process_frame
	await tree.process_frame
	eq(BackStack.depth(), 0, "the listener leaving the tree lets go of every handler")
	BackStack.record = false
	finished = true
