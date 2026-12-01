extends RefCounted

const Course := preload("res://scenes/main.tscn")
const Economy := preload("res://scripts/core/economy_service.gd")
const Parts := preload("res://scripts/ui/ui_parts.gd")
const Pickup := preload("res://scripts/items/doping_pickup.gd")
const Fixture := preload("res://harness/runner_smoke.gd")
const BOOK_KNIGHTS := ["knight_ember_gale", "knight_sky_assault"]

class CountedDraft extends Economy:
	var draws := 0

	func draw(excluded: String = "") -> String:
		draws += 1
		return super.draw(excluded)


class ObservedCourse extends "res://scripts/level/life_tunnel.gd":
	var warm_requests := 0

	func warm_combat_visuals(profile: Dictionary) -> void:
		warm_requests += 1
		super.warm_combat_visuals(profile)

var tree: SceneTree
var fixture: Fixture
var failures: PackedStringArray = []
var course
var ui
var directory: String
var reveals := 0


func expect(ok: bool, message: String) -> void:
	if not ok:
		failures.append(message)


func paint() -> void:
	await tree.create_timer(0.0, false).timeout


func press_r() -> void:
	fixture.key(KEY_R, true)
	await fixture.ticks(1)
	fixture.key(KEY_R, false)
	await paint()


func reach_gate() -> void:
	# Endpoint fixture exercises the real Area3D/reward/UI path; TUNNEL-03 covers all 1440m.
	var player = course.player
	player.position = Vector3(0, 0.03, -course.length + 0.8)
	player.velocity = Vector3.ZERO
	player.falling = false
	player.elapsed = 210.0
	for tick in 60:
		await fixture.ticks(1)
		if course.status != "running":
			break
	await paint()


# Send real Control events within the test viewport, including on the headless display.
func click_button(button: Button, clicks: int = 1) -> void:
	await paint()
	var list_scroll := button.get_parent().get_parent() as ScrollContainer
	if list_scroll:
		list_scroll.ensure_control_visible(button)
		await paint()
	var point := button.get_global_rect().get_center()
	var received := [0]
	var observe := func(): received[0] += 1
	button.pressed.connect(observe)
	for click in clicks:
		for pressed in [true, false]:
			var event := InputEventMouseButton.new()
			event.button_index = MOUSE_BUTTON_LEFT
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
			event.position = point
			event.global_position = point
			event.pressed = pressed
			tree.root.push_input(event, true)
	button.pressed.disconnect(observe)
	expect(received[0] == 1, "One viewport click must reach " + button.text)


func check_book_sorties(remaining: int) -> void:
	var session := Economy.new(directory.path_join("book-%d.json" % remaining))
	var initial := session.chronicle.data.duplicate(true)
	initial.runs = 2
	initial.clears = 2
	initial.rewarded_run = 2
	for id in BOOK_KNIGHTS:
		initial.hall[id] = {"level": 1, "exp": 0, "clears": 1, "best_grade": ""}
	expect(session.chronicle.save(initial) == OK, "Book fixture owns two knights")
	session.rng.seed = 26404
	var before_draws := reveals
	var before_sounds: int = ui.audio.rarity_calls
	var before_warm: int = course.warm_requests
	ui.open_lobby(session)
	for roll in 3 - remaining:
		await click_button(ui.lobby.reroll_button)
	var draw_count := 1 + (3 - remaining)
	expect(reveals - before_draws == draw_count and ui.audio.rarity_calls - before_sounds == draw_count and course.warm_requests - before_warm == draw_count, "Each new draw reveals and warms exactly once")
	var candidate := session.selected
	var expected_id := "mage_abyss_assault" if remaining == 0 else "knight_ember_guard"
	expect(candidate == expected_id, "Known draw seed produces the original candidate")
	var rng_state := session.rng.state
	for attempt in 2:
		var account := session.chronicle.data.duplicate(true)
		var disk := FileAccess.get_sha256(session.chronicle.path)
		var shown_before := reveals
		var sounds: int = ui.audio.rarity_calls
		var warmups: int = course.warm_requests
		await click_button(ui.lobby.hof_button)
		expect(session.mode == "random" and session.selected == candidate and session.rerolls_left == remaining, "Opening the book keeps the draft")
		for id in [BOOK_KNIGHTS[0], BOOK_KNIGHTS[1], BOOK_KNIGHTS[1]]:
			await click_button(ui.lobby.cells[id])
			expect(ui.lobby.preview.identity == id and ui.lobby.title.text.contains("열람 중") and ui.lobby.title.text.contains(session.chronicle.catalog[id].name), "Detail names the inspected knight")
			expect(ui.lobby.start_button.is_visible_in_tree() and ui.lobby.start_button.text.contains("R") and ui.lobby.start_button.text.contains(session.chronicle.catalog[candidate].name) and ui.lobby.reroll_button.text.contains("%d / 3" % remaining), "Pinned R target and real remaining rerolls stay visible")
		await click_button(ui.lobby.random_button)
		await click_button(ui.lobby.cells[BOOK_KNIGHTS[0]])
		var target_while_reading := session.selected
		var mode_while_reading := session.mode
		var rolls_while_reading := session.rerolls_left
		var sound_delta: int = ui.audio.rarity_calls - sounds
		var warm_delta: int = course.warm_requests - warmups
		expect(target_while_reading == candidate and mode_while_reading == "random" and rolls_while_reading == remaining and not session.hidden_challenge, "Reading cards must retain the draft and mode")
		expect(session.rng.state == rng_state and session.chronicle.data == account and FileAccess.get_sha256(session.chronicle.path) == disk, "Reading does not draw, start or save")
		expect(reveals == shown_before and sound_delta == 0 and warm_delta == 0, "Reading does not emit a reveal, play its sound or prepare a sortie weapon")
		await press_r()
		print("HOF-01 BROWSE budget=%d attempt=%d draft=%s R=%s/%s left=%d sounds=%d warmups=%d" % [remaining, attempt + 1, candidate, mode_while_reading, session.character.get("id", ""), rolls_while_reading, sound_delta, warm_delta])
		expect(ui.state == "RUNNING" and session.character.get("id", "") == candidate and session.mode == "random" and session.run_id == int(account.runs) + 1, "R starts the pinned random character once")
		var at_start := session.chronicle.data.duplicate(true)
		await press_r()
		expect(ui.state == "LOBBY" and session.selected == candidate and session.rerolls_left == remaining and session.rng.state == rng_state and session.chronicle.data == at_start, "Manual return preserves draft and pays no reward")

	await click_button(ui.lobby.cells[BOOK_KNIGHTS[0]])
	expect(ui.lobby.deploy_note.is_visible_in_tree() and ui.lobby.deploy_note.text.contains("전당 EXP") and ui.lobby.deploy_button.text == "이 캐릭터로 출격", "Owned card labels its explicit HoF action and reward")
	var runs_before: int = session.chronicle.data.runs
	var warm_before: int = course.warm_requests
	await click_button(ui.lobby.deploy_button, 2)
	var disk_session := Economy.new(session.chronicle.path)
	expect(ui.state == "RUNNING" and course.player.profile.id == BOOK_KNIGHTS[0] and session.mode == "hof" and not session.hidden_challenge, "One explicit button launches the inspected knight in HoF")
	expect(session.run_id == runs_before + 1 and disk_session.chronicle.data.runs == session.run_id and disk_session.chronicle.data.last_character == BOOK_KNIGHTS[0] and course.warm_requests == warm_before + 1, "Double click records and prepares one sortie")
	print("HOF-01 DEPLOY budget=%d clicks=2 saved_runs=%d id=%s" % [remaining, int(disk_session.chronicle.data.runs) - runs_before, session.character.id])
	await press_r()
	expect(session.selected == candidate and session.rerolls_left == remaining and session.rng.state == rng_state and session.chronicle.data.clears == 2, "HoF abort restores the original random draft")
	if remaining == 0:
		var locked_id := "hunter_ember_guard"
		await click_button(ui.lobby.cells[locked_id])
		expect(ui.lobby.inspected_id == locked_id and not ui.lobby.deploy_button.is_visible_in_tree() and session.begin_run(locked_id) != OK and session.begin_run(Economy.HIDDEN_ID) != OK, "An unowned ordinary card opens for reading only; unowned and undiscovered book sorties stay blocked")
		# A second writer changes only the isolated save while this lobby is open.
		var changed := disk_session.chronicle.data.duplicate(true)
		changed.combo_hint_seen = true
		expect(disk_session.chronicle.save(changed) == OK, "Competing save fixture must commit")
		var saved := FileAccess.get_sha256(session.chronicle.path)
		await click_button(ui.lobby.cells[BOOK_KNIGHTS[0]])
		await click_button(ui.lobby.deploy_button)
		expect(ui.state == "LOBBY" and course.player == null and not ui.lobby.error_label.text.is_empty() and session.mode == "random" and session.selected == candidate and session.rerolls_left == remaining, "Failed save keeps the previous R target and inspected card available")
		expect(FileAccess.get_sha256(session.chronicle.path) == saved and not session.active and session.rng.state == rng_state, "Failed launch cannot overwrite the competing save or draw")
		expect(ui.lobby.preview.identity == BOOK_KNIGHTS[0] and not ui.lobby.deploy_button.disabled, "A rejected sortie leaves the inspected knight in place")


func check_draft_retries(remaining: int) -> void:
	var session := Economy.new(directory.path_join("retry-%d.json" % remaining))
	session.rng.seed = 26404
	var won := remaining == 0
	session.chronicle.data.hidden_discovered = won
	ui.open_lobby(session)
	for roll in 3 - remaining:
		ui.lobby.reroll_button.pressed.emit()
	var candidate := session.selected
	var draw_state := session.rng.state
	for attempt in range(1, 3):
		await press_r()
		expect(ui.state == "RUNNING" and session.character.id == candidate and session.run_id == attempt, "R must start one attempt with the retained candidate")
		var at_start := session.chronicle.data.duplicate(true)
		await press_r()
		print("R-DRAFT abandon %d: %s/%d -> %s/%d, clears=%d" % [attempt, candidate, remaining, session.selected, session.rerolls_left, session.chronicle.data.clears])
		expect(ui.state == "LOBBY" and session.drafting and not session.active and session.rng.state == draw_state, "Manual abandon must return to the draft without drawing")
		expect(session.selected == candidate and ui.lobby.preview.identity == candidate and session.rerolls_left == remaining, "Manual abandon must retain the candidate and reroll balance")
		expect(ui.lobby.reroll_button.text.contains("%d / 3" % remaining) and ui.lobby.reroll_button.disabled == (remaining == 0), "Lobby must show the retained reroll budget")
		expect(session.chronicle.data == at_start, "Manual abandon must leave the reward ledger untouched")

	await press_r()
	if won:
		await reach_gate()
	else:
		course.player.receive_contact(100000, 0)
		await paint()
	expect(ui.state == "RESULT" and session.last_result.won == won and session.chronicle.data.clears == int(won), "Only a real clear pays one reward; a death pays none")
	expect(session.rng.state == draw_state, "Settlement must leave the next draw until lobby entry")
	var settled := session.chronicle.data.duplicate(true)
	var next_draw := Economy.new(session.chronicle.path)
	next_draw.rng.seed = session.rng.seed
	next_draw.rng.state = session.rng.state
	var expected_candidate := next_draw.draw()
	await press_r()
	ui.result.return_button.pressed.emit()
	expect(ui.state == "LOBBY" and session.selected == expected_candidate and session.rng.state == next_draw.rng.state, "Returning from a result must draw exactly once")
	expect(session.rerolls_left == 3 and ui.lobby.reroll_button.text.contains("3 / 3") and not ui.lobby.reroll_button.disabled, "A settled run must open a full new draft")
	expect(session.chronicle.data == settled, "Returning to the lobby twice must not repeat a reward")
	print("R-DRAFT result won=%s next=%s/%d clears=%d" % [won, session.selected, session.rerolls_left, session.chronicle.data.clears])

	if won:
		ui.lobby.reroll_button.pressed.emit()
		var ordinary := session.selected
		draw_state = session.rng.state
		for id in [candidate, Economy.HIDDEN_ID]:
			ui.lobby.cells[id].pressed.emit()
			expect(session.selected == ordinary and not session.hidden_challenge, "Inspecting a special sortie preserves the ordinary draft")
			ui.lobby.deploy_button.pressed.emit()
			expect(ui.state == "RUNNING" and session.character.id == id and (session.mode == "hof" if id == candidate else session.hidden_challenge), "HoF and the discovered challenge must launch the selected character")
			var before_abort := session.chronicle.data.duplicate(true)
			await press_r()
			expect(session.mode == "random" and not session.hidden_challenge and session.selected == ordinary and session.rerolls_left == 2 and session.rng.state == draw_state, "Special sorties must return to the cached ordinary candidate and budget")
			expect(session.chronicle.data == before_abort, "Abandoning a special sortie must preserve ownership, discovery and rewards")


func viewport_key(keycode: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = keycode
		event.physical_keycode = keycode
		event.pressed = down
		tree.root.push_input(event, true)


func tab_activate(button: Button) -> void:
	# The dummy display skips production focus requests; seed only its local GUI focus. Web tests the real default.
	if DisplayServer.get_name() == "headless" and tree.root.gui_get_focus_owner() == null:
		var initial: Button = ui.result.return_button if ui.state == "RESULT" else ui.lobby.start_button
		initial.grab_focus()
	for step in ui.lobby.cells.size() + 24:
		if tree.root.gui_get_focus_owner() == button:
			viewport_key(KEY_ENTER)
			await paint()
			return
		viewport_key(KEY_TAB)
	expect(false, "Keyboard cannot reach " + button.text)


func check_registration_return(route: String, fail_save: bool = false) -> void:
	var session := CountedDraft.new(directory.path_join("registration-" + route + ".json"))
	session.rng.seed = 26404
	ui.open_lobby(session)
	var id := session.selected
	if route == "card":
		await pick_filter(ui.lobby.weapon_filter, 2, true)
		await pick_filter(ui.lobby.ownership_filter, 2, true)
	await press_r()
	expect(session.active and session.character.id == id and session.draws == 1, "R deploys the first random candidate")
	var blocked_path := session.chronicle.path + ".tmp"
	var print_errors := Engine.print_error_messages
	if fail_save:
		expect(DirAccess.make_dir_absolute(blocked_path) == OK, "The transient write fault fixture must be ready")
		Engine.print_error_messages = false
	await reach_gate()
	Engine.print_error_messages = print_errors
	if fail_save:
		expect(course.status == "reward_pending" and session.chronicle.data.hall.is_empty() and session.last_result.is_empty(), "Uncommitted registration keeps the run pending")
		expect(ui.result.return_button.text.contains("저장 재시도") and not ui.result.card_button.is_visible_in_tree(), "Save failure offers a retry only")
		ui.result.card_button.pressed.emit()
		expect(course.status == "reward_pending" and session.draws == 1, "Stale new-card request cannot retry or draw")
		expect(DirAccess.remove_absolute(blocked_path) == OK, "The same save must become writable again")
		await press_r()
	var receipt := session.last_result
	expect(course.status == "cleared" and receipt.get("new_unlock", false) and session.draws == 1, "Saved registration pays before drawing the next candidate")
	expect(ui.result.return_button.text == "다음 환생 (R)" and ui.result.card_button.is_visible_in_tree() and ui.result.card_button.text == "새 카드 보기", "A saved first unlock has two named result actions")
	expect(ui.result.level_label.text.contains("수집 0/60 → 1/60") and ui.result.level_label.text.contains("전당 Lv.1") and ui.result.reward_label.text.contains(session.character.name), "Registration names the character, collection change and new HoF level")
	expect(ui.result.bonus_label.text.contains("+0.000%% → +%.3f%%" % session.character.b0) and ui.result.identity_label.text.contains(session.character.rarity), "Actual account bonus and rarity are readable immediately")
	var paid := session.chronicle.data.duplicate(true)
	var disk := FileAccess.get_sha256(session.chronicle.path)
	var next_draw := Economy.new(session.chronicle.path)
	next_draw.rng.seed = session.rng.seed
	next_draw.rng.state = session.rng.state
	var expected := next_draw.draw()
	var reveals_before := reveals
	var draws_before := session.draws
	if route == "r":
		await press_r()
	elif route == "enter":
		await tab_activate(ui.result.return_button)
	else:
		await tab_activate(ui.result.card_button)
	if ui.state != "LOBBY":
		expect(false, route + " did not return to the lobby")
		return
	expect(ui.state == "LOBBY" and session.draws == draws_before + 1 and reveals == reveals_before + 1 and session.selected == expected and session.rng.state == next_draw.rng.state and session.rerolls_left == 3, "Either exit opens exactly one new random draft")
	expect(expected != id and ui.lobby.start_button.text.contains(session.chronicle.catalog[expected].name), "The new visible R target is the actual next draw")
	if route == "card":
		expect(ui.lobby.card_scroll.get_global_rect().encloses(ui.lobby.reward.get_global_rect()), "Owned character level and shared passive fit the initial card viewport")
		expect(ui.lobby.inspected_id == id and ui.lobby.preview.identity == id and ui.lobby.weapon_filter.get_selected_metadata() == "staff" and ui.lobby.ownership_filter.selected == 0, "Open the registered card and retain compatible filters")
		await tab_activate(ui.lobby.random_button)
		await tab_activate(ui.lobby.cells[id])
		expect(ui.lobby.browsing and ui.lobby.inspected_id == id, "Closing and reopening the same card stays within this lobby")
	else:
		expect(not ui.lobby.browsing and ui.lobby.preview.identity == expected, "Default return shows the next candidate")
	ui.result.return_button.pressed.emit()
	ui.result.card_button.pressed.emit()
	session.finish_run(true)
	var persisted := Economy.new(session.chronicle.path)
	expect(session.draws == draws_before + 1 and session.selected == expected and session.rerolls_left == 3 and session.chronicle.data == paid and FileAccess.get_sha256(session.chronicle.path) == disk and int(persisted.chronicle.data.rewarded_run) == session.run_id and int(persisted.chronicle.data.hall[id].clears) == 1, "Browsing or repeated return/settlement requests cannot draw or write another reward")
	print("HOF04 RETURN route=%s retry=%s registered=%s next=%s draws=%d reveals=%d rerolls=%d clears=%d extra_clears=%d disk_equal=%s" % [route, str(fail_save), id, expected, session.draws - draws_before, reveals - reveals_before, session.rerolls_left, persisted.chronicle.data.clears, int(persisted.chronicle.data.clears) - int(paid.clears), str(FileAccess.get_sha256(session.chronicle.path) == disk)])
	await press_r()
	expect(ui.state == "RUNNING" and session.mode == "random" and session.character.id == expected, "R deploys the new candidate even from the registered card")
	ui.result.return_button.pressed.emit()
	expect(ui.state == "RUNNING", "A delayed result button cannot abandon the new run")
	await press_r()


func pick_filter(menu: OptionButton, index: int, keyboard: bool = false) -> void:
	if menu.selected == index:
		return
	if keyboard:
		await tab_activate(menu)
	else:
		await click_button(menu)
	var popup := menu.get_popup()
	expect(popup.visible, "The filter menu opens through its active input")
	if not popup.visible:
		return
	for step in menu.item_count + 1:
		if popup.get_focused_item() == index:
			break
		viewport_key(KEY_DOWN)
	viewport_key(KEY_ENTER)
	await paint()
	expect(menu.selected == index and not popup.visible, "Keyboard confirms filter option " + menu.get_item_text(index))


func visible_book_ids() -> Dictionary:
	var book = ui.lobby
	var ids := {}
	for id in book.cells:
		var button: Button = book.cells[id]
		if button.get_parent() == book.grid and button.is_visible_in_tree():
			ids[id] = true
	return ids


func check_filter_matrix(session: Economy) -> int:
	var book = ui.lobby
	var owners := ["", "owned", "unowned"]
	var tiers := ["", "Normal", "Rare", "SR", "SSR"]
	if session.hidden_found():
		tiers.append("SSSR")
	var weapons := ["", "blade", "staff", "bow", "launcher", "rift"]
	var expected := {}
	for id in session.chronicle.catalog:
		if id == Economy.HIDDEN_ID and not session.hidden_found():
			continue
		var card: Dictionary = session.chronicle.catalog[id]
		for owner_key in ["", "owned" if session.chronicle.data.hall.has(id) else "unowned"]:
			for tier_key in ["", card.rarity]:
				for weapon_key in ["", card.weapon]:
					var key := "%s/%s/%s" % [owner_key, tier_key, weapon_key]
					if not expected.has(key):
						expected[key] = {}
					expected[key][id] = true
	var checked := 0
	for o in owners.size():
		await pick_filter(book.ownership_filter, o)
		for t in tiers.size():
			await pick_filter(book.rarity_filter, t)
			for w in weapons.size():
				await pick_filter(book.weapon_filter, w)
				var key := "%s/%s/%s" % [owners[o], tiers[t], weapons[w]]
				var ids: Dictionary = expected.get(key, {})
				var anonymous: Button = book.cells[Economy.HIDDEN_ID]
				expect(visible_book_ids() == ids and book.result_count.text == "검색 결과 %d명" % ids.size() and book.empty_result.visible == ids.is_empty(), "Exact public results and count for " + key)
				expect(session.hidden_found() or (anonymous.is_visible_in_tree() and anonymous.get_parent() != book.grid), "Anonymous slot stays pinned outside results for " + key)
				checked += 1
	return checked


func check_disclosure(session: Economy) -> void:
	var book = ui.lobby
	var slots := 0
	var visible_text := PackedStringArray()
	for control: Control in book.find_children("*", "Control", true, false):
		if not control.is_visible_in_tree():
			continue
		visible_text.append_array([control.tooltip_text, control.accessibility_name, control.accessibility_description])
		if control is Button or control is Label:
			visible_text.append(control.text)
		if control is Button and control.text.contains("???"):
			slots += 1
		if control is OptionButton:
			for i in control.item_count:
				visible_text.append(control.get_item_text(i))
	var known := session.hidden_found()
	var hidden: Button = book.cells[Economy.HIDDEN_ID]
	expect(slots == (0 if known else 1) and book.rarity_filter.item_count == (6 if known else 5), "Single anonymous or revealed slot and only disclosed rarity choices")
	if known:
		expect(hidden.tooltip_text.contains("Lv.1" if session.chronicle.data.hall.has(Economy.HIDDEN_ID) else "재도전") and hidden.tooltip_text.contains(hidden.accessibility_description), "Owned level or challenge terms remain available in the visible and accessible hint")
		expect(hidden.get_parent() == book.grid and hidden.text.contains(session.chronicle.catalog[Economy.HIDDEN_ID].name) and not hidden.disabled and hidden.accessibility_name.contains("SSSR"), "Discovered or previously owned hidden card has one public identity")
		return
	var badge = hidden.get_child(0)
	expect(hidden.disabled and hidden.focus_mode == Control.FOCUS_NONE and hidden.text == "미확인\n???" and hidden.tooltip_text == "미확인 인물" and hidden.accessibility_name == "미확인 인물" and hidden.accessibility_description.is_empty(), "Anonymous text, tooltip, accessibility and focus expose no attributes")
	expect(badge.locked and badge.rank == 0 and badge.base == "" and badge.color == Color.WHITE, "No weapon, element or rarity reaches the anonymous icon")
	var text := "\n".join(visible_text)
	for clue in [session.chronicle.catalog[Economy.HIDDEN_ID].name, Economy.HIDDEN_ID, "SSSR", "히든 도전"]:
		expect(not text.contains(clue), "No direct hidden clue in visible UI or accessible controls")
	expect(book.preview.identity != Economy.HIDDEN_ID and book.preview.avatar.identity != Economy.HIDDEN_ID, "Undiscovered character cannot enter the active preview")


func check_codex_filters(owned: int, found: bool = false) -> void:
	var path := directory.path_join("filters-%d-%s.json" % [owned, str(found)])
	var session := Economy.new(path)
	var state := session.chronicle.data.duplicate(true)
	for id in session.chronicle.catalog:
		if owned == 60 or (owned == 3 and id in ["hunter_ember_gale", "hunter_sky_assault", "knight_sky_assault"]):
			state.hall[id] = {"level": 1, "exp": 0, "clears": 1, "best_grade": ""}
	state.runs = owned
	state.clears = owned
	state.rewarded_run = owned
	state.hidden_discovered = found
	if owned == 60:
		state.erase("hidden_discovered")
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(state))
	file.close()
	session = Economy.new(path)
	expect(session.chronicle.error == OK, "Load isolated collection fixture")
	session.rng.seed = 26404
	ui.open_lobby(session)
	await paint()
	var known := found or owned == 60
	var all_count := 60 if known else 59
	var book = ui.lobby
	var hidden: Button = book.cells[Economy.HIDDEN_ID]
	expect(book.collection.text.contains("%d / 60" % owned) and visible_book_ids().size() == all_count, "Collection and public results have separate counts")
	var names: Array[String] = []
	for button: Button in book.grid.get_children():
		names.append(button.text.get_slice("\n", 0))
	var sorted := names.duplicate()
	sorted.sort()
	expect(names == sorted and names.size() == all_count, "Name order has no slot or gap reserved for an undiscovered character")
	check_disclosure(session)
	for roll in (3 if owned == 0 else 2):
		await click_button(book.reroll_button)
	var candidate := session.selected
	var budget := session.rerolls_left
	var rng := session.rng.state
	var saved := FileAccess.get_sha256(path)
	var sounds: int = ui.audio.rarity_calls
	var warmups: int = course.warm_requests
	var shown := reveals
	var new_3d := [0]
	var observe := func(node: Node):
		if (node is Node3D or node is SubViewport) and book.is_ancestor_of(node):
			new_3d[0] += 1
	tree.node_added.connect(observe)
	var inspected := "hunter_abyss_assault" if candidate != "hunter_abyss_assault" else "hunter_radiance_assault"
	await click_button(book.cells[inspected])
	expect(book.preview.identity == inspected and new_3d[0] > 0, "Explicitly opening a different hunter creates the observed avatar parts")
	new_3d[0] = 0
	var scroll: ScrollContainer = book.grid.get_parent()
	var initial_scroll := scroll.scroll_vertical
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP if initial_scroll > 0 else MOUSE_BUTTON_WHEEL_DOWN
	wheel.position = scroll.get_global_rect().get_center()
	wheel.global_position = wheel.position
	for down in [true, false]:
		wheel.pressed = down
		tree.root.push_input(wheel, true)
	await paint()
	expect(scroll.scroll_vertical != initial_scroll, "A real wheel input scrolls the card list")
	var visited := {}
	for step in all_count + 30:
		viewport_key(KEY_TAB)
		var focused := tree.root.gui_get_focus_owner()
		if focused != null and focused.get_parent() == book.grid:
			visited[focused.get_instance_id()] = true
		expect(known or focused != hidden, "Keyboard navigation never lands on the anonymous slot")
	expect(visited.size() == all_count, "Keyboard can reach every public card")
	await pick_filter(book.rarity_filter, 2)
	await pick_filter(book.weapon_filter, 3)
	expect(visible_book_ids().size() == 4 and book.preview.identity == inspected and book.inspected_id == inspected, "Retaining the inspected Rare crossbow hunter keeps the same preview")
	await pick_filter(book.ownership_filter, 2)
	var match_count := visible_book_ids().size()
	expect(match_count == (4 if owned == 0 else (2 if owned == 3 else 0)), "Unowned Rare crossbows reflect real ownership")
	var checked := await check_filter_matrix(session)
	await click_button(book.reset_filters)
	var nodes_before_reopen: int = new_3d[0]
	await click_button(book.cells[inspected])
	var rebuilt: int = new_3d[0] - nodes_before_reopen
	expect(rebuilt == 0 and book.preview.identity == inspected, "Reopening the same card after a filter reset reuses the equipped model")
	await pick_filter(book.ownership_filter, 2 if owned == 60 else 1)
	await pick_filter(book.rarity_filter, 4)
	await pick_filter(book.weapon_filter, 1)
	expect(book.empty_result.is_visible_in_tree() and book.empty_result.text == "조건에 맞는 인물이 없어요" and book.reset_filters.is_visible_in_tree(), "The empty state explains how to clear the filters")
	expect(book.inspected_id.is_empty() and book.preview.identity.is_empty() and not book.preview.visible and not book.deploy_button.is_visible_in_tree(), "Filtering away an inspected card clears only its detail")
	expect(book.collection.text.contains("%d / 60" % owned) and book.start_button.text.contains(session.chronicle.catalog[candidate].name) and not book.start_button.disabled and session.rerolls_left == budget and session.rng.state == rng, "Empty results keep collection, pinned R and rerolls")
	expect(FileAccess.get_sha256(path) == saved and session.mode == "random", "Browsing leaves the saved bytes and sortie mode intact")
	tree.node_added.disconnect(observe)
	var sound_delta: int = ui.audio.rarity_calls - sounds
	var warm_delta: int = course.warm_requests - warmups
	expect(new_3d[0] == 0 and sound_delta == 0 and warm_delta == 0 and reveals == shown, "Filtering, scrolling and focus create no models, reveal, cue or weapon warmup")
	await press_r()
	expect(ui.state == "RUNNING" and session.character.id == candidate and session.mode == "random", "R launches the pinned candidate from zero results")
	await press_r()
	expect(session.selected == candidate and session.rerolls_left == budget and session.chronicle.data.clears == owned, "Manual return preserves the candidate and rerolls without a reward")
	await click_button(book.reset_filters)
	expect(visible_book_ids().size() == all_count and book.result_count.text == "검색 결과 %d명" % all_count and not book.empty_result.visible, "Reset restores all disclosed cards")
	if known:
		await pick_filter(book.rarity_filter, 5)
		expect(visible_book_ids().size() == 1 and hidden.is_visible_in_tree(), "Disclosed SSSR filter yields one real card")
		await click_button(hidden)
		expect(book.preview.identity == Economy.HIDDEN_ID and book.deploy_button.text == ("이 캐릭터로 출격" if owned == 60 else "히든 도전"), "Legacy owner and discovered challenger receive their own explicit action")
		await click_button(book.deploy_button)
		expect(ui.state == "RUNNING" and session.character.id == Economy.HIDDEN_ID and (session.mode == "hof" if owned == 60 else session.hidden_challenge), "The sole visible hidden card launches under its original rule")
		await press_r()
	print("HOF-02 owned=%d found=%s combinations=%d keyboard_cards=%d rare_unowned_bows=%d extra_3d=%d repeat_card_3d=%d reveal_sfx=%d warmups=%d empty_R=%s rerolls=%d" % [owned, str(found), checked, visited.size(), match_count, new_3d[0], rebuilt, sound_delta, warm_delta, candidate, budget])


func check_first_visit_cards(session: Economy) -> void:
	var book = ui.lobby
	var candidate: Dictionary = session.chronicle.catalog[session.selected]
	var first_bonus := "%s +%.2f%%" % [Parts.BONUS_NAMES[candidate.reward], candidate.b0]
	var screen: Rect2 = ui.root_control.get_global_rect()
	for control: Control in [book.first_goal, book.start_button, book.reroll_button]:
		expect(control.is_visible_in_tree() and screen.encloses(control.get_global_rect()), "First goal and both draft actions fit without scrolling")
	expect(book.first_goal.text.contains("1,440m") and book.first_goal.text.contains(candidate.name) and book.first_goal.text.contains(first_bonus) and book.first_goal.text.contains("전당"), "First finish promises this candidate and its account passive")
	expect(book.start_button.text.contains(candidate.name) and book.start_button.text.contains("이 후보로 출격 R") and book.reroll_button.text.contains("3 / 3"), "First sortie and remaining budget are explicit")

	var descriptions := {
		"knight_radiance_guard": ["대검과 방패", "3m", "베기", "방패 문장", "지상과 공중"],
		"mage_ember_assault": ["지팡이", "마법탄", "작게 폭발", "응축 폭발", "부딪힌 곳"],
		"hunter_ember_assault": ["석궁", "볼트", "첫 적", "집중 관통", "최대 둘"],
		"bomber_ember_assault": ["폭탄 발사기", "직격 폭발탄", "함께 타격", "점착 폭탄", "다시 우클릭해 기폭"],
		"wanderer_ember_assault": ["차원 칼날", "직선 빔", "관통", "공간 절단", "넓은 절단면"]
	}
	var avatar = book.preview.avatar
	var builds := [0]
	# Each real appearance configuration attaches this root once, for both licensed and fallback models.
	var observe := func(node: Node):
		if node.get_parent() == avatar and node.name == "ElementAndSchool":
			builds[0] += 1
	tree.node_added.connect(observe)
	var measured_actions := 0
	for id in descriptions:
		var last_id: String = book.preview.identity
		var before: int = builds[0]
		await click_button(book.cells[id])
		await paint()
		var words: Array = descriptions[id]
		var lines: PackedStringArray = book.details.text.split("\n")
		expect(book.weapon_label.text.contains(words[0]) and lines.size() == 2, "Weapon and two distinct actions on " + id)
		if lines.size() == 2:
			expect(lines[0].begins_with("좌클릭") and lines[0].contains(words[1]) and lines[0].contains(words[2]), "Actual primary action on " + id)
			expect(lines[1].begins_with("우클릭") and lines[1].contains(words[3]) and lines[1].contains(words[4]), "Actual secondary action on " + id)
			measured_actions += 2
		var clip: Rect2 = book.card_scroll.get_global_rect()
		var previous_y := -1.0
		for label: Label in [book.weapon_label, book.details, book.trait_label, book.reward]:
			var rect := label.get_global_rect()
			expect(label.is_visible_in_tree() and clip.encloses(rect) and rect.position.y >= previous_y, "Folded card order and visibility on " + id + ": " + label.text)
			previous_y = rect.end.y
		expect(not book.stats.is_visible_in_tree() and book.stats_button.is_visible_in_tree() and book.warning.text.contains("이 인물로 완주"), "Optional precision and unowned registration terms on " + id)
		var looks := 0
		for item in book.find_children("*", "Node3D", true, false):
			if item.get_script() == preload("res://scripts/player/character_appearance.gd"):
				looks += 1
		expect(looks == 1 and book.find_children("*", "SubViewport", true, false).size() == 1 and book.preview.is_visible_in_tree() and is_instance_valid(avatar.model) and avatar.identity == id and book.preview.identity == id, "One equipped appearance and viewport for " + id)
		expect(builds[0] - before == int(last_id != id), "Only a changed model is configured for " + id)
		if id == "knight_radiance_guard":
			expect(book.rarity_label.text.contains("Normal") and book.trait_label.text.contains("유효 공격 3회") and book.trait_label.text.contains("다음 명중 +15%") and book.reward.text.contains("전 캐릭터 공통 공격력 +2.53%"), "Normal Radiance Guard matches its real mastery and unlock")
			await click_button(book.stats_button)
			await paint()
			var profile := session.profile_for(id)
			expect(book.stats.is_visible_in_tree() and clip.encloses(book.stats.get_global_rect()) and book.stats.text.contains("질량 %.1fkg" % profile.mass) and book.stats.text.contains("발사 간격 %.3f초" % profile.interval) and book.stats.text.contains("중장갑 x%.2f" % profile.enemy_multipliers.armored) and book.stats.text.contains("공격 x%.3f" % (profile.damage / session.chronicle.catalog[id].damage)), "Expanded effective stats are visible and match the run profile")
			await click_button(book.stats_button)
			await paint()
			expect(not book.stats.visible and book.card_scroll.scroll_vertical == 0 and clip.encloses(book.reward.get_global_rect()), "Closing detail restores the essential card")
	var before_repeat: int = builds[0]
	await click_button(book.cells["wanderer_ember_assault"])
	await pick_filter(book.ownership_filter, 2)
	expect(builds[0] == before_repeat and avatar.identity == "wanderer_ember_assault", "Same card and a retaining filter configure zero appearances")
	await pick_filter(book.ownership_filter, 1)
	expect(book.empty_result.visible and not book.preview.visible and not book.stats_button.visible and book.first_goal.text.contains(candidate.name) and book.first_goal.is_visible_in_tree(), "An empty owned filter clears only card details and retains the named first goal")
	tree.node_added.disconnect(observe)
	await click_button(book.start_button)
	expect(ui.state == "RUNNING" and session.character.id == candidate.id and session.mode == "random", "First-time START from an empty book deploys the advertised candidate")
	await press_r()
	await click_button(book.reset_filters)
	print("HOF-03 first visit: candidate=%s, goal=1440m, shared=%s, rerolls=%d, actions=%d/10, viewports=1, avatars=1, configurations=%d, repeat/filter=%d" % [candidate.id, first_bonus, session.rerolls_left, measured_actions, before_repeat, builds[0] - before_repeat])


func run(scene_tree: SceneTree) -> PackedStringArray:
	if DisplayServer.get_name() != "headless":
		return PackedStringArray(["Use the headless display for the lobby input smoke"])
	tree = scene_tree
	fixture = Fixture.new()
	fixture.tree = tree
	directory = "user://tunnel-04-smoke-%d" % OS.get_process_id()
	DirAccess.make_dir_absolute(directory)
	var session := Economy.new(directory.path_join("ui.json"))
	session.rng.seed = 26404
	course = Course.instantiate()
	course.set_script(ObservedCourse)
	course.auto_start = false
	course.spawn_seed_override = 260816
	tree.root.add_child(course)
	ui = course.get_node("UI")
	ui.lobby.revealed.connect(func(_tier: String): reveals += 1)
	ui.open_lobby(session)
	await paint()
	await paint()
	expect(ui.state == "LOBBY" and ui.lobby.visible and not ui.hud.visible and not ui.result.visible, "Initial state must show only the lobby")
	expect(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE and not ui.mouse_capture_requested, "Lobby must release the mouse")
	expect(ui.lobby.cells.size() == 60 and ui.collection_label.text.contains("0 / 60"), "Lobby must display the complete empty 60-character collection")
	expect(ui.totals_label.text == Parts.totals_text(session.chronicle.shared_bonuses()), "Shared board must reflect actual Chronicle values")
	var public_count := 0
	var weapon_names := {"blade":"대검과 방패", "staff":"지팡이", "bow":"석궁", "launcher":"폭탄 발사기", "rift":"차원 칼날"}
	for id in ui.lobby.cells:
		var cell: Button = ui.lobby.cells[id]
		if id == Economy.HIDDEN_ID:
			expect(cell.disabled and cell.text == "미확인\n???" and cell.tooltip_text == "미확인 인물", "The anonymous slot exposes no character details")
		elif not cell.disabled and cell.text.contains(session.chronicle.catalog[id].name) and not cell.get_child(0).locked:
			var card: Dictionary = session.chronicle.catalog[id]
			expect(cell.text.contains(weapon_names[card.weapon]) and cell.accessibility_name.contains(weapon_names[card.weapon]) and cell.get_child(0).base == card.base, "Public card exposes the correct weapon in text, badge and accessible name")
			public_count += 1
	print("HOF-02 first visit: public readable cards=", public_count, "/59")
	expect(public_count == 59, "First visit must have 59 readable names and weapon badges")
	expect(session.rerolls_left == 3 and ui.lobby.reroll_button.text.contains("3 / 3"), "A new draft must offer three free rerolls")
	await check_first_visit_cards(session)
	var previous: String = session.selected
	for remaining in [2, 1, 0]:
		ui.lobby.reroll_button.pressed.emit()
		expect(session.selected != previous and session.rerolls_left == remaining and ui.lobby.reroll_button.text.contains("%d / 3" % remaining), "Reroll button must draw a different character and spend one reroll")
		expect(ui.lobby.preview.identity == session.selected and ui.lobby.preview.avatar.identity == session.selected, "Rerolled profile must reach the shared TPS avatar")
		previous = session.selected
	expect(ui.lobby.reroll_button.disabled and not ui.audio.unlocked and ui.audio.chime_time >= 0, "Exhausted reroll must disable; headless UI audio must chime without opening a device")
	ui.lobby.hof_button.pressed.emit()
	expect(not ui.lobby.start_button.disabled and not ui.lobby.deploy_button.is_visible_in_tree() and ui.lobby.identity.text.contains("첫 인물"), "An empty book keeps the pinned random sortie available")
	await click_button(ui.lobby.cells["knight_ember_assault"])
	expect(ui.lobby.inspected_id == "knight_ember_assault" and ui.lobby.title.text.contains("홍련 맹공 기사") and not ui.lobby.deploy_button.is_visible_in_tree(), "First-time player can read an ordinary knight without acquiring a sortie")
	ui.lobby.random_button.pressed.emit()
	expect(session.selected == previous and session.rerolls_left == 0, "Mode switches must preserve the random candidate and consumed rerolls")
	await paint()
	expect(ui.lobby.start_button.get_global_rect().end.y <= ui.root_control.size.y + 1, "Lobby start button must fit the viewport")
	expect(ui.collection_label.get_global_rect().end.x <= ui.root_control.size.x + 1, "Shared collection board must fit the viewport")
	print("TUNNEL-04 lobby: 59 public cards and one anonymous slot, shared totals, 3 distinct rerolls, empty-HoF guard; viewport %s / lobby minimum %s" % [str(ui.root_control.size), str(ui.lobby.get_combined_minimum_size())])

	var hero: String = session.selected
	var expected_profile := session.profile_for(hero)
	var promised_bonus: float = expected_profile.b0
	expect(ui.lobby.first_goal.text.contains(expected_profile.name) and ui.lobby.first_goal.text.contains("%s +%.2f%%" % [Parts.BONUS_NAMES[expected_profile.reward], promised_bonus]), "First goal follows the last reroll and promises the correct reward")
	ui.lobby.start_button.pressed.emit()
	await fixture.ticks(30)
	await paint()
	expect(ui.state == "RUNNING" and ui.hud.visible and not ui.lobby.visible and ui.mouse_capture_requested, "Start must enter running HUD and request captured input")
	expect(course.player.profile == expected_profile and course.economy == session and session.mode == "random", "Chosen ID/mode/final stats must enter the actual level/player unchanged")
	expect(course.player.sfx == ui.audio and not course.player.has_node("SFX"), "Lobby and combat must share one audio generator")
	expect(course.player.elapsed > 0 and ui.hud.route_progress > 0 and is_equal_approx(ui.hud.route_progress, course.progress) and ui.hud.route_section == 0 and not ui.account_board.visible, "Live section and progress must update with combat sightlines clear of the lobby board")
	expect(ui.hud.debug_label.visible == ("--debug-hud" in OS.get_cmdline_user_args()), "Physical telemetry is opt-in")
	var normal_mode: bool = not ui.hud.debug_label.visible
	ui.hud.debug_label.show()
	ui.hud.refresh()
	for metric in ["DEBUG", "기울기", "측면", "전진", "m/s", "1440m", "RMB", "ALT"]: expect(ui.hud.debug_label.text.contains(metric), "Debug telemetry: "+metric)
	ui.hud.debug_label.visible = not normal_mode
	expect(ui.hud.skill.glyph==expected_profile.weapon and ui.lobby.details.text.contains(ui.hud.skill.accessibility_name) and ui.hud.flip.glyph=="flip", "Lobby, special and flip identify the selected loadout")
	var sight: Control = ui.hud.find_child("Reticle",true,false)
	expect(sight!=null and sight.is_visible_in_tree() and sight.get_global_rect().get_center().distance_to(ui.hud.size*.5)<0.01, "Hunter and HUD share the visible centered reticle")
	for slot in [ui.hud.skill,ui.hud.flip]:
		var caption: Label = slot.get_child(0)
		expect(caption.get_global_rect().position.y>=slot.get_global_rect().end.y-1 and caption.get_global_rect().end.y<=ui.hud.size.y, "Physical skill key caption fits below its glyph")
	for icon in [ui.hud.skill,ui.hud.flip,ui.hud.trait_icon]: expect(icon.size.x<=36 and icon.size.y<=36, "Compact footer badge")
	ui.focus_paused = true
	expect(ui.focus_notice.visible and ui.hud.skill.glyph==expected_profile.weapon, "Focus notice does not replace the combat skill")
	ui.focus_paused = false
	expect(not ui.focus_notice.visible, "Focus recovery dismisses only the notice")
	expect(absf(ui.hud.balance.ratio - course.player.balance_ratio) < 0.001, "Balance gauge must read the actual width-normalized player position")
	course.player.position.x = course.player.bridge_width * 0.5 + 0.02
	course.player.position.y = course.player.floor_height(course.player.position.x) + 0.02
	await fixture.ticks(1)
	await paint()
	expect(ui.hud.clutch_warning and ui.hud.clutch_prompt.visible and ui.hud.clutch_prompt.text == "SHIFT" and ui.hud.balance.edge_side == 1, "Right edge grace must show SHIFT beside the right end of the balance strip")
	fixture.key(KEY_SHIFT, true)
	await fixture.ticks(1)
	fixture.key(KEY_SHIFT, false)
	await paint()
	expect(course.player.rescues == 1 and absf(course.player.position.x) < 0.1 and not ui.hud.clutch_warning, "Real Shift clutch must return to center and clear the HUD warning")
	for kind in course.player.DOPING_SECONDS:
		var pickup := Pickup.new()
		pickup.kind = kind
		pickup.position = course.player.position + Vector3(0, 1, -0.6)
		course.add_child(pickup)
		for tick in 12:
			await fixture.ticks(1)
			if course.player.has_doping(kind):
				break
	await paint()
	for kind in ui.hud.doping_icons:
		var icon = ui.hud.doping_icons[kind]
		expect(icon.visible and icon.glyph == kind and is_equal_approx(icon.fill, course.player.doping[kind] / course.player.DOPING_SECONDS[kind]), "Each physical pickup shows its own remaining duration ring")
	var original_x: float = course.player.position.x
	course.player.position.x = course.player.bridge_width*.5
	ui.hud.refresh()
	expect(course.player.can_clutch() and course.player.has_doping("INVINCIBLE_STAR") and not ui.hud.clutch_prompt.visible and ui.hud.balance.edge_side==0, "Star-protected edge has no false rescue prompt")
	course.player.position.x = original_x
	ui.hud.refresh()
	var before_timer: float = ui.hud.doping_icons["GRAVITY_ANCHOR"].fill
	await fixture.ticks(6)
	await paint()
	expect(ui.hud.doping_icons["GRAVITY_ANCHOR"].fill < before_timer, "Visible doping timers must count down")
	expect(ui.hud.balance.get_global_rect().end.y < ui.root_control.size.y, "Balance display must fit below the gameplay view")
	course.player.trait_ready = true
	await reach_gate()
	expect(not course.player.trait_ready and course.player.trait_hits == 0 and course.player.trait_active_left == 0.0, "Gate completion clears all trait state")
	expect(ui.state == "RESULT" and ui.result.visible and not ui.hud.visible and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Real gate completion must show a mouse-accessible result")
	expect(session.last_result.new_unlock and ui.result.heading.text == "[NEW HALL OF FAME!]" and session.chronicle.data.hall.has(hero), "Random completion must show the actual new HoF unlock")
	await fixture.ticks(84)
	await paint()
	expect(ui.result.bonus_label.text.contains("%.3f" % float(session.last_result.bonuses_after[session.character.reward])), "Random bonus animation must finish at the saved common total")
	expect(is_equal_approx(session.last_result.bonus_delta, promised_bonus), "The actual new registration pays the passive advertised in the lobby")
	expect(not ui.result.exp_bar.visible and session.last_result.exp_gained == 0, "Random result must not award HoF EXP")
	print("TUNNEL-04 Random: %s, real HUD/clutch/four pickups, gate -> NEW HALL OF FAME, bonus +%.3f%%" % [hero, session.last_result.bonus_delta])

	await press_r()
	expect(ui.state == "LOBBY" and course.player == null and ui.collection_label.text.contains("1 / 60") and not ui.lobby.cells[hero].disabled, "R from result must reset the stage and expose the newly unlocked character")
	var next_candidate := session.selected
	ui.lobby.cells[hero].pressed.emit()
	expect(session.mode == "random" and session.selected == next_candidate and ui.lobby.warning.text.contains("신규 캐릭터 획득 불가") and ui.lobby.reward.text.contains("전당 Lv.1") and ui.lobby.reward.text.contains("성적(S~F)에 따라 전당 EXP"), "Inspecting an owned card shows its HoF terms and retains the next candidate")
	expect(ui.lobby.preview.identity == hero and ui.lobby.preview.avatar.identity == hero, "HoF selection must show the same equipped avatar as TPS")
	expected_profile = session.profile_for(hero)
	ui.lobby.deploy_button.pressed.emit()
	await fixture.ticks(2)
	expect(course.player.profile == expected_profile and course.economy.mode == "hof", "HoF sortie must apply the new common passive exactly once")
	await reach_gate()
	expect(not ui.result.card_button.is_visible_in_tree(), "HoF EXP result has no new-card action")
	expect(ui.state == "RESULT" and ui.result.grade_label.text == "S" and session.last_result.exp_gained == 100 and session.last_result.level_after == 2, "HoF S clear must display +100 EXP and the canonical Lv2 result")
	await fixture.ticks(90)
	await paint()
	expect(ui.result.exp_label.text.contains("EXP 50 / 127") and ui.result.level_label.text.contains("Lv.1 → Lv.2") and absf(ui.result.exp_bar.value - 50.0 / 127.0 * 100) < 0.001, "EXP animation must cross the real level threshold and end at 50/127")
	expect(ui.result.bonus_label.text.contains("%.3f" % float(session.last_result.bonuses_after[session.character.reward])) and session.chronicle.data.hall.size() == 1, "Level-up result must show strengthened shared buffs without a new character")
	print("TUNNEL-04 HoF: S / +100 EXP / Lv1 -> Lv2 / 50 of 127 EXP; common bonus %.3f -> %.3f%%" % [session.last_result.bonuses_before[session.character.reward], session.last_result.bonuses_after[session.character.reward]])

	await press_r()
	var clears: int = session.chronicle.data.clears
	await press_r()
	expect(ui.state == "RUNNING", "R in lobby must support quick sortie without refilling rerolls")
	course.player.position = Vector3(course.player.bridge_width * 0.5 + 1, -5, -2)
	await fixture.ticks(1)
	await paint()
	expect(not ui.result.card_button.is_visible_in_tree(), "Fall failure has no new-card action")
	expect(ui.state == "RESULT" and ui.result.grade_label.text == "FAILED" and ui.result.reward_label.text.contains("절벽 추락") and session.chronicle.data.clears == clears, "Falling must show distance/cause and no clear reward")
	ui.result.return_button.pressed.emit()
	await paint()
	expect(ui.state == "LOBBY", "Result lobby button must restore the collection")
	await press_r()
	course.player.receive_contact(100000, 0)
	await paint()
	expect(ui.state == "RESULT" and ui.result.reward_label.text.contains("체력 소진"), "Health failure must report the correct cause")
	await press_r()
	await press_r()
	expect(ui.state == "RUNNING", "R retry must start another actual run")
	await press_r()
	expect(ui.state == "LOBBY" and not session.active and course.status == "idle", "R during a run must abort without rewards and return to lobby")
	var reloaded := Economy.new(session.chronicle.path)
	expect(reloaded.chronicle.data.hall[hero].level == 2 and reloaded.chronicle.data.hall.size() == 1, "UI loop rewards must survive reload")
	print("TUNNEL-04 failure/retry: fall and health results, result button, R in all 3 states, persisted Lv2; headless audio device count 0")

	for remaining in [0, 1]:
		await check_book_sorties(remaining)
		await check_draft_retries(remaining)

	for route in ["r", "enter", "card"]:
		var test_save_retry: bool = route == "card" and "--hof04-save-fault" in OS.get_cmdline_user_args()
		await check_registration_return(route, test_save_retry)

	await check_codex_filters(0)
	await check_codex_filters(0, true)
	await check_codex_filters(3)
	await check_codex_filters(60)

	var collected := Economy.new(directory.path_join("collected.json"))
	collected.chronicle.data.runs = 60
	collected.chronicle.data.clears = 60
	collected.chronicle.data.rewarded_run = 60
	for id in collected.chronicle.catalog:
		collected.chronicle.data.hall[id] = {"level": 1, "exp": 0, "clears": 1, "best_grade": ""}
	ui.open_lobby(collected)
	expect(not ui.lobby.first_goal.visible and ui.lobby.reward.text.contains("추가 패시브 0%, 전당 EXP 0"), "An owned random candidate promises no additional passive or EXP")
	ui.lobby.cells["wanderer_radiance_guard"].pressed.emit()
	await paint()
	await paint()
	expect(ui.collection_label.text.contains("60 / 60") and ui.lobby.get_combined_minimum_size().x <= ui.root_control.size.x, "A complete collection and the longest names must fit without horizontal overflow")
	for id in ui.lobby.cells:
		expect(not ui.lobby.cells[id].disabled, "Every owned collection entry must be selectable")
	expect(ui.lobby.stats.text.contains("공속 x") and ui.lobby.identity.text.contains("차원방랑자"), "Selected profile must show all identity axes and effective attack-speed multiplier")
	await click_button(ui.lobby.stats_button)
	var grown := collected.profile_for("wanderer_radiance_guard")
	var base: Dictionary = collected.chronicle.catalog[grown.id]
	expect(ui.lobby.stats.visible and grown.interval < base.interval and ui.lobby.stats.text.contains("발사 간격 %.3f초" % grown.interval) and ui.lobby.stats.text.contains("균형 %.3f" % grown.balance), "Owned-account precision uses effective attack interval and balance")
	await press_r()
	await reach_gate()
	expect(ui.state == "RESULT" and not collected.last_result.new_unlock and not ui.result.card_button.is_visible_in_tree() and collected.last_result.exp_gained == 0 and is_zero_approx(collected.last_result.bonus_delta), "Owned Random clear shows no new card, EXP or additional passive")
	ui.result.card_button.pressed.emit()
	expect(ui.state == "RESULT", "A duplicate unlock result cannot open a card")
	await press_r()
	var corrupt_path := directory.path_join("corrupt.json")
	var corrupt_file := FileAccess.open(corrupt_path, FileAccess.WRITE)
	corrupt_file.store_string("{broken")
	corrupt_file.close()
	var broken := Economy.new(corrupt_path)
	ui.open_lobby(broken)
	expect(ui.lobby.start_button.disabled and not ui.lobby.error_label.text.is_empty(), "An unreadable save must disable sortie and show an error without resetting it")
	expect(FileAccess.get_file_as_string(corrupt_path) == "{broken", "Opening an error lobby must preserve corrupt save bytes")
	print("TUNNEL-04 layout/storage: full 60/60 collection fits, 3 identity axes, effective stat multipliers, corrupt-save sortie blocked without overwrite")

	course.free()
	course = null
	ui = null
	await fixture.ticks(2)
	fixture.key(KEY_R, false)
	for file in DirAccess.get_files_at(directory):
		DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)
	return failures
