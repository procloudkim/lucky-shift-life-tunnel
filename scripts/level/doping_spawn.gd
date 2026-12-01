extends RefCounted

const TEST_SEED := 260816
const KINDS := ["HASTE_ELIXIR", "INVINCIBLE_STAR", "TITAN_HEART", "GRAVITY_ANCHOR"]

static func width_at(distance: float, length: float) -> float:
	return 12.0 - 7.2 * pow(clampf(distance / length, 0.0, 1.0), 1.3)

static func context_weights(distance: float, length: float, waves: Array) -> Dictionary:
	var armor := false
	for wave in waves:
		if wave.kind == "armored" and wave.distance - distance >= 4.0 and wave.distance - distance <= 36.0:
			armor = true
	if distance / length >= 0.66:
		return {"context": "narrow", "weights": [1.0, 3.0, 3.0, 8.0]}
	if armor:
		return {"context": "armor", "weights": [1.0, 6.0, 7.0, 2.0]}
	return {"context": "swarm", "weights": [7.0, 2.0, 2.0, 1.0]}

static func generate(run_seed: int, length: float, waves: Array) -> Array[Dictionary]:
	var rng := RandomNumberGenerator.new()
	rng.seed = run_seed
	var result: Array[Dictionary] = []
	var distance := rng.randf_range(35.0, 65.0)
	var clusters := 0
	while distance < length - 35.0:
		var count := rng.randi_range(2, 3) if rng.randf() < 0.55 or (clusters == 0 and distance > length * 0.65) else 1
		var side := -1.0 if rng.randf() < 0.5 else 1.0
		if count > 1: clusters += 1
		for index in count:
			if distance >= length - 24.0: break
			var context := context_weights(distance, length, waves)
			var ticket: float = rng.randf() * context.weights.reduce(func(a, b): return a + b, 0.0)
			var kind: String = KINDS.back()
			for slot in KINDS.size():
				ticket -= float(context.weights[slot])
				if ticket < 0.0:
					kind = KINDS[slot]
					break
			result.append({"distance": distance, "side": side, "kind": kind, "context": context.context, "cluster": count > 1})
			if index < count - 1: distance += rng.randf_range(3.5, 8.0)
		# Long gaps and short clusters are sampled independently of the encounter cadence.
		distance += 35.0 + 110.0 * pow(rng.randf(), 0.65)
	var order: Array[int] = []
	for i in result.size(): order.append(i)
	for i in range(order.size() - 1, 0, -1):
		var other := rng.randi_range(0, i)
		var saved := order[i]
		order[i] = order[other]
		order[other] = saved
	var edge_count := ceili(result.size() * 0.75)
	for i in order.size():
		var item := result[order[i]]
		item.edge = i < edge_count
		item.x = item.side * width_at(item.distance, length) * (rng.randf_range(0.38, 0.46) if item.edge else rng.randf_range(0.04, 0.18))
	return result

static func distribution(plan: Array, length: float) -> Dictionary:
	var gaps: Array[float] = []
	var edges := 0
	var cluster_gaps := 0
	var droughts := 0
	for i in plan.size():
		if absf(plan[i].x) >= 0.35 * width_at(plan[i].distance, length): edges += 1
		if i > 0:
			var gap: float = plan[i].distance - plan[i - 1].distance
			gaps.append(gap)
			if gap < 10.0: cluster_gaps += 1
			if gap > 100.0: droughts += 1
	var mean: float = gaps.reduce(func(a, b): return a + b, 0.0) / maxi(1, gaps.size())
	var variance := 0.0
	for gap in gaps: variance += pow(gap - mean, 2.0)
	return {"count": plan.size(), "edge_ratio": float(edges) / maxi(1, plan.size()), "gap_sd": sqrt(variance / maxi(1, gaps.size())), "clusters": cluster_gaps, "droughts": droughts, "gaps": gaps}
