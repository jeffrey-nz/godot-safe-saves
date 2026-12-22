class_name BackStack
extends Node
## BackStack: Android's back gesture (and back button), answered by the screen that is showing
## instead of quitting the game.
##
##   BackStack.install(self)                      once, from the app's _ready
##   BackStack.push(_close_settings)              a panel opens: back closes it
##   BackStack.pop(_close_settings)               ...and it closed
##   BackStack.at_root = _ask_before_quitting     the title: the game's own "quit?" (optional)
##
## ── WHY ────────────────────────────────────────────────────────────────────────────────
##
## Godot quits on the back gesture by default (SceneTree.quit_on_go_back). On a phone that is the
## wrong answer everywhere but the title: a player swiping back out of Settings, or out of a
## pause card, loses the match and the app. Android's convention is that back goes back a step:
## it closes the panel on top, then leaves the screen, and only the first screen leaves the app.
##
## ── HOW ────────────────────────────────────────────────────────────────────────────────
##
## A STACK OF HANDLERS, newest first. Each is func() -> bool: true when it handled the back (it
## closed its panel, it went a screen back), false to let the one under it try. A handler bound to
## a freed object is skipped. A game that has no panels as objects pushes ONE handler that looks
## at its own state and answers.
##
## When nothing handles it, the back reaches the ROOT: `at_root` if the game set one (a game that
## asks before quitting shows its card there and returns true), else the game quits: `before_quit`
## first when set (awaited), otherwise SafePrefs.save(), then SceneTree.quit(). A game that wants
## a back press to do nothing at all on the title sets at_root to a func returning true.
##
## The notification (NOTIFICATION_WM_GO_BACK_REQUEST) reaches every node; install() adds this node
## under the tree's root to hear it and turns Godot's own quit off. go_back() is the same step for
## a key (Esc, a pad's B) or a test.

## func() -> bool, run when no handler took the back. Unset: quit.
static var at_root := Callable()
## Run before the quit a back press at the root causes: save what must be saved. It may be a
## coroutine; it is awaited. Unset: SafePrefs.save().
static var before_quit := Callable()
## Every back press, for the tests: "handled" (a handler took it), "root" (at_root took it) or
## "quit". While this is on, nothing quits.
static var record := false
static var recorded: Array[String] = []

static var _handlers: Array[Callable] = []
static var _node: BackStack = null
static var _quitting := false


## Listen for the back gesture under `anchor`'s tree, and stop Godot quitting on it. Safe to call
## more than once (the second call returns the same node).
static func install(anchor: Node) -> BackStack:
	var tree := anchor.get_tree() if anchor.is_inside_tree() else null
	if tree == null:
		push_warning("BackStack.install: the anchor is not in a tree yet")
		return null
	tree.set_quit_on_go_back(false)
	if _node != null and is_instance_valid(_node) and _node.is_inside_tree():
		return _node
	_node = BackStack.new()
	_node.name = "BackStack"
	_node.process_mode = Node.PROCESS_MODE_ALWAYS     # a paused game still answers back
	tree.root.add_child.call_deferred(_node)
	return _node


## A handler on top: back reaches it first. Pushing one already on the stack moves it to the top.
static func push(handler: Callable) -> void:
	_handlers.erase(handler)
	_handlers.append(handler)


## Take a handler off, wherever it is in the stack.
static func pop(handler: Callable) -> void:
	_handlers.erase(handler)


## Forget every handler and at_root (tests; a game resetting to its title).
static func clear() -> void:
	_handlers.clear()
	at_root = Callable()
	recorded.clear()


## How many handlers are waiting.
static func depth() -> int:
	return _handlers.size()


## One back press: the handlers newest first, then the root. True when something in the game
## answered it, false when it quit (or would have).
static func go_back(app: Node = null) -> bool:
	for i in range(_handlers.size() - 1, -1, -1):
		var h := _handlers[i]
		if not h.is_valid():
			_handlers.remove_at(i)
			continue
		if h.call() == true:
			_note("handled")
			return true
	if at_root.is_valid() and at_root.call() == true:
		_note("root")
		return true
	_note("quit")
	if record:
		return false                                    # a test asks what WOULD happen
	var anchor := app if app != null else _node
	if anchor != null and anchor.is_inside_tree():
		_quit(anchor)
	return false


## Save what must be saved (before_quit, awaited when it waits), then quit. Once: a second back
## press while the hook waits does nothing.
static func _quit(anchor: Node) -> void:
	if _quitting:
		return
	_quitting = true
	if before_quit.is_valid():
		# A plain hook returns at once and so does this await; a coroutine is waited for.
		await before_quit.call()
	else:
		SafePrefs.save()
	if is_instance_valid(anchor) and anchor.is_inside_tree():
		anchor.get_tree().quit()


static func _note(what: String) -> void:
	if record:
		recorded.append(what)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		go_back(self)


## The listener leaves the tree when the tree shuts down. A lambda kept in a static var would
## outlive the script that made it, so every hook held here is let go of first.
func _exit_tree() -> void:
	if _node == self:
		_node = null
		clear()
		before_quit = Callable()
