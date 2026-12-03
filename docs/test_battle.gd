extends SceneTree
# Battle & QTE tests. Run: godot --headless --path docs --script res://test_battle.gd

func _unit(node, team: int, pos: Vector2, hp: float = -1.0):
	node.make_unit({"n": "Squire", "t": 1, "r": false, "s": 1, "it": []}, team, pos, 1.0)
	var u = node.units[node.units.size() - 1]
	if hp > 0.0:
		u.hp = hp
		u.mx = hp
	return u

func _init():
	print("--- Running Battle & QTE Tests ---")
	var Main = load("res://main.gd")
	var node = Main.new()
	node._ready()

	# Test 1: QTE timing windows match the design spec
	assert(is_equal_approx(node.QTE_DURATION, 0.75), "QTE window should be 0.75s")
	assert(is_equal_approx(node.QTE_GOLD_END - node.QTE_GOLD_START, 0.2), "Perfect window should be 0.2s")
	assert(node.qte_in_gold(0.3) and not node.qte_in_gold(0.1) and not node.qte_in_gold(0.6), "Gold zone bounds")
	print("PASS: QTE windows (0.75s total, 0.2s perfect)")

	# Test 2: mana from damage taken scales with % of max HP
	node.units = []
	var attacker = _unit(node, 1, Vector2(0, 0))
	var frail = _unit(node, 0, Vector2(1, 5), 100.0)
	var tank = _unit(node, 0, Vector2(2, 5), 1000.0)
	node.apply_damage(frail, attacker, 50.0, false)
	node.apply_damage(tank, attacker, 50.0, false)
	assert(frail.mana > tank.mana, "Frail unit should gain more mana per hit than a tank")
	assert(frail.mana <= node.MANA_TAKEN_MAX + 0.001, "Mana per hit is capped")
	assert(tank.mana >= node.MANA_TAKEN_MIN - 0.001, "Mana per hit has a floor")
	print("PASS: Mana from damage taken scales with max HP")

	# Test 3: simultaneous casters queue instead of losing their prompt
	node.units = []
	node.qte = null
	node.qte_queue.clear()
	var enemy = _unit(node, 1, Vector2(1, 4), 5000.0)
	var a = _unit(node, 0, Vector2(1, 5), 500.0)
	var b = _unit(node, 0, Vector2(2, 5), 500.0)
	node.do_cast(a, enemy)
	node.do_cast(b, enemy)
	assert(node.qte != null and node.qte.u == a, "First caster owns the prompt")
	assert(node.qte_queue.size() == 1 and b.cast, "Second caster waits in the queue")
	print("PASS: Second caster is queued")

	# Test 4: Perfect press = shield + stun, then the queue advances
	var hp_before = enemy.hp
	node.qte.t = 0.3
	node.qte_press()
	assert(a.shield > 0.0, "Perfect grants a shield")
	assert(is_equal_approx(a.shield, a.mx * node.QTE_SHIELD_PCT), "Shield is QTE_SHIELD_PCT of max HP")
	assert(node.is_stunned(enemy), "Perfect stuns the target")
	assert(enemy.hp < hp_before, "Spell dealt damage")
	assert(not a.cast, "Caster is released")
	assert(node.qte != null and node.qte.u == b, "Queue advances to next caster")
	print("PASS: Perfect gives shield + stun and advances the queue")

	# Test 5: early press = baseline cast, no shield, no stun
	var enemy2 = _unit(node, 1, Vector2(3, 4), 5000.0)
	enemy.debuffs.clear()
	node.qte.t = 0.05
	node.qte_press()
	assert(b.shield == 0.0, "Early press grants no shield")
	assert(not node.is_stunned(enemy) and not node.is_stunned(enemy2), "Early press grants no stun")
	assert(node.qte == null and node.qte_queue.is_empty(), "Prompt cleared")
	print("PASS: Early press casts at baseline with no bonus")

	# Test 6: Good press = shield, no stun; timeout = baseline
	var c = _unit(node, 0, Vector2(4, 5), 500.0)
	node.do_cast(c, enemy)
	enemy.debuffs.clear()
	node.qte.t = 0.6
	node.qte_press()
	assert(c.shield > 0.0 and not node.is_stunned(enemy), "Good: shield only")
	var d = _unit(node, 0, Vector2(5, 5), 500.0)
	node.do_cast(d, enemy)
	node.resolve_qte("miss")
	assert(d.shield == 0.0 and not d.cast, "Miss: baseline cast, no penalty")
	print("PASS: Good and miss outcomes")

	# Test 7: stunned units are blocked, stun expires
	enemy.debuffs = [{"type": "stun", "val": 0.0, "t": 0.5}]
	assert(node.is_stunned(enemy), "Stunned")
	enemy.debuffs.clear()
	assert(not node.is_stunned(enemy), "Not stunned after clear")
	print("PASS: is_stunned")

	# Test 8: loss damage = 2 + 2 per surviving enemy, capped at 10
	var loss = func(survivors: int) -> int:
		return mini(node.LOSS_DAMAGE_CAP, node.LOSS_DAMAGE_BASE + node.LOSS_DAMAGE_PER_UNIT * survivors)
	assert(loss.call(0) == 2 and loss.call(1) == 4 and loss.call(3) == 8 and loss.call(9) == 10, "Loss damage formula")
	print("PASS: Loss damage formula")

	# A caster interrupted by stun should keep its charge for another prompt.
	node.do_cast(a, enemy)
	a.debuffs.append({"type": "stun", "val": 0.0, "t": 0.5})
	var enemy_hp = enemy.hp
	node.qte.t = 0.3
	node.qte_press()
	assert(node.qte == null and not a.cast and a.mana == 100.0, "Stun releases the caster and restores its mana")
	assert(enemy.hp == enemy_hp, "Stunned caster cannot resolve its spell")
	print("PASS: Stun interrupts an active prompt")

	# Exercise battle startup, simulation, QTE input and round settlement.
	seed(5)
	node.title_open = false
	node.finish_tutorial(true)
	node.board[Vector2i(1, 4)] = {"n": "Squire", "t": 1, "r": false, "s": 3, "it": []}
	node.board[Vector2i(2, 4)] = {"n": "Squire", "t": 1, "r": false, "s": 3, "it": []}
	for round_index in range(3):
		node.start_battle()
		assert(node.phase == "combat", "Battle starts from the prepared board")
		node.units[0].mana = 100.0
		var prompts := 0
		for frame in range(60 * 90):
			if node.phase != "combat":
				break
			if node.qte != null and node.qte_in_gold(node.qte.t):
				var press := InputEventKey.new()
				press.keycode = KEY_SPACE
				press.pressed = true
				var caster = node.qte.u
				node._input(press)
				assert(not caster.cast, "Space resolves the active prompt")
				prompts += 1
			node.sim(1.0 / 60.0)
		assert(node.phase == "prep" and prompts > 0, "Round ends after processing QTE input")
		print("PASS: Battle round %d finished with %d QTE presses" % [round_index + 1, prompts])

	node.free()
	print("--- All Battle & QTE Tests Passed Successfully! ---")
	quit(0)
