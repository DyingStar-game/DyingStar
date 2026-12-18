extends GutTest
## A PausePage freed before it ever entered the tree frees its TopBar too. The dedicated server frees
## every player's UserInterface that way (Player._drop_server_ui), and the bar it built in _init stayed
## an orphan: 23 nodes per player, NPC and hand-over, for the server's lifetime (2026-12-02).


func test_freed_before_ready_leaves_no_orphan() -> void:
	var before: int = Node.get_orphan_node_ids().size()
	var page := PausePage.new()
	var bar: TopBar = page.bar
	assert_true(is_instance_valid(bar), "the bar is built with the page")
	page.free()
	assert_false(is_instance_valid(bar), "the bar goes with the page")
	assert_eq(Node.get_orphan_node_ids().size(), before, "nothing left behind")


func test_in_the_tree_the_bar_is_its_child() -> void:
	var page := PausePage.new()
	add_child_autofree(page)
	assert_eq(page.bar.get_parent(), page, "added in _ready, freed with the page as any child")
