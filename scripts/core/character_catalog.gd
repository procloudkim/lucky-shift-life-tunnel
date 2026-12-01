extends RefCounted

# Initial tuning values; the 5 x 4 x 3 identity matrix is fixed.
const SPECIAL_COOLDOWNS := {"blade": 6.0, "bow": 4.0, "staff": 6.0, "launcher": 7.0, "rift": 5.0}
const BASES := [
	{"id": "knight", "name": "기사", "weapon": "blade", "mass": 100.0, "balance": 1.15, "damage": 50.0, "interval": 0.5, "range": 3.0, "speed": 8.0, "health": 120.0, "recoil": 0.7, "reward": "damage", "b0": 2.0, "matchups": {"swarm": 0.9, "armored": 1.2, "occluder": 1.0}},
	{"id": "mage", "name": "마도사", "weapon": "staff", "mass": 65.0, "balance": 0.9, "damage": 34.0, "interval": 0.45, "range": 30.0, "speed": 8.0, "health": 85.0, "recoil": 0.8, "reward": "vision", "b0": 2.0, "matchups": {"swarm": 1.1, "armored": 0.8, "occluder": 1.2}},
	{"id": "hunter", "name": "사냥꾼", "weapon": "bow", "mass": 75.0, "balance": 1.05, "damage": 16.0, "interval": 0.16, "range": 45.0, "speed": 8.5, "health": 90.0, "recoil": 0.45, "reward": "speed", "b0": 1.0, "matchups": {"swarm": 1.2, "armored": 0.75, "occluder": 1.0}},
	{"id": "bomber", "name": "폭파광", "weapon": "launcher", "mass": 110.0, "balance": 0.95, "damage": 70.0, "interval": 0.9, "range": 24.0, "speed": 7.5, "health": 110.0, "recoil": 2.0, "reward": "shift_cooldown", "b0": 1.5, "matchups": {"swarm": 1.15, "armored": 1.4, "occluder": 0.9}},
	{"id": "wanderer", "name": "차원방랑자", "weapon": "rift", "mass": 70.0, "balance": 1.0, "damage": 42.0, "interval": 0.6, "range": 55.0, "speed": 8.0, "health": 95.0, "recoil": 0.6, "reward": "balance", "b0": 1.5, "matchups": {"swarm": 1.0, "armored": 1.0, "occluder": 1.35}}
]
const ELEMENTS := [
	{"id": "ember", "name": "홍련", "mass": 1.05, "balance": 0.95, "buff": 1.0},
	{"id": "sky", "name": "창공", "mass": 0.9, "balance": 1.05, "buff": 1.05},
	{"id": "abyss", "name": "심연", "mass": 1.1, "balance": 1.1, "buff": 1.1},
	{"id": "radiance", "name": "성광", "mass": 0.95, "balance": 1.0, "buff": 1.15}
]
const SCHOOLS := [
	{"id": "assault", "name": "맹공", "mass": 1.05, "balance": 0.85, "damage": 1.2, "speed": 0.95, "interval": 1.0, "recoil": 1.25, "health": 1.0, "buff": 1.0},
	{"id": "gale", "name": "질풍", "mass": 0.85, "balance": 0.95, "damage": 0.9, "speed": 1.15, "interval": 0.85, "recoil": 1.05, "health": 0.9, "buff": 0.9},
	{"id": "guard", "name": "수호", "mass": 1.2, "balance": 1.25, "damage": 0.95, "speed": 0.9, "interval": 1.1, "recoil": 0.75, "health": 1.2, "buff": 1.1}
]


# Fixed identities; rarity never changes during a draw or save reload.
const HIDDEN_ID := "wanderer_abyss_gale"
const RARITY_BY_ID := {
	"knight_ember_assault": "Normal",
	"knight_ember_gale": "Rare",
	"knight_ember_guard": "Normal",
	"knight_sky_assault": "Rare",
	"knight_sky_gale": "Normal",
	"knight_sky_guard": "SR",
	"knight_abyss_assault": "Rare",
	"knight_abyss_gale": "Normal",
	"knight_abyss_guard": "SR",
	"knight_radiance_assault": "Rare",
	"knight_radiance_gale": "SSR",
	"knight_radiance_guard": "Normal",
	"mage_ember_assault": "Normal",
	"mage_ember_gale": "Rare",
	"mage_ember_guard": "Normal",
	"mage_sky_assault": "Rare",
	"mage_sky_gale": "SSR",
	"mage_sky_guard": "Normal",
	"mage_abyss_assault": "SR",
	"mage_abyss_gale": "Normal",
	"mage_abyss_guard": "Rare",
	"mage_radiance_assault": "Normal",
	"mage_radiance_gale": "Rare",
	"mage_radiance_guard": "SR",
	"hunter_ember_assault": "Normal",
	"hunter_ember_gale": "Rare",
	"hunter_ember_guard": "Normal",
	"hunter_sky_assault": "Rare",
	"hunter_sky_gale": "SR",
	"hunter_sky_guard": "Normal",
	"hunter_abyss_assault": "Rare",
	"hunter_abyss_gale": "SR",
	"hunter_abyss_guard": "SSR",
	"hunter_radiance_assault": "Rare",
	"hunter_radiance_gale": "Normal",
	"hunter_radiance_guard": "Normal",
	"bomber_ember_assault": "Normal",
	"bomber_ember_gale": "Rare",
	"bomber_ember_guard": "SSR",
	"bomber_sky_assault": "SR",
	"bomber_sky_gale": "Normal",
	"bomber_sky_guard": "Rare",
	"bomber_abyss_assault": "Normal",
	"bomber_abyss_gale": "Rare",
	"bomber_abyss_guard": "Normal",
	"bomber_radiance_assault": "Rare",
	"bomber_radiance_gale": "SR",
	"bomber_radiance_guard": "Normal",
	"wanderer_ember_assault": "Normal",
	"wanderer_ember_gale": "Normal",
	"wanderer_ember_guard": "Rare",
	"wanderer_sky_assault": "Rare",
	"wanderer_sky_gale": "SR",
	"wanderer_sky_guard": "Normal",
	"wanderer_abyss_assault": "SR",
	"wanderer_abyss_gale": "SSSR",
	"wanderer_abyss_guard": "Rare",
	"wanderer_radiance_assault": "SSR",
	"wanderer_radiance_gale": "Normal",
	"wanderer_radiance_guard": "Rare"
}
# One trait per tier; bonuses replace each other rather than stacking.
const RARITY_TRAITS := {
	"Normal": {"hits": 3, "bonus": 0.15, "seconds": 0.0},
	"Rare": {"hits": 5, "bonus": 0.25, "seconds": 0.0},
	"SR": {"hits": 2, "bonus": 0.40, "seconds": 0.0},
	"SSR": {"hits": 6, "bonus": 0.60, "seconds": 4.0},
	"SSSR": {"hits": 2, "bonus": 1.00, "seconds": 0.0}
}
const RARITY_DPS_TARGET := {"Rare": 1.20, "SR": 1.60, "SSR": 2.10, "SSSR": 2.65}


static func generate() -> Dictionary:
	var result := {}
	for base in BASES:
		for element_index in ELEMENTS.size():
			var element: Dictionary = ELEMENTS[element_index]
			for school in SCHOOLS:
				var id := "%s_%s_%s" % [base.id, element.id, school.id]
				var affinities := {}
				for target in ELEMENTS.size():
					affinities[ELEMENTS[target].id] = 1.25 if target == (element_index + 1) % 4 else (0.8 if target == (element_index + 3) % 4 else 1.0)
				result[id] = {
					"id": id, "rarity": RARITY_BY_ID[id], "name": "%s %s %s" % [element.name, school.name, base.name],
					"base": base.id, "element": element.id, "school": school.id,
					"weapon": base.weapon, "weapon_id": "%s_%s_%s" % [element.id, base.weapon, school.id],
					"mass": base.mass * element.mass * school.mass,
					"balance": base.balance * element.balance * school.balance,
					"damage": base.damage * school.damage, "speed": base.speed * school.speed,
					"health": base.health * school.health, "interval": base.interval * school.interval,
					"range": base.range, "recoil": base.recoil * school.recoil,
					"shift_cooldown": 3.0, "vision": 30.0,
					"element_multipliers": affinities, "enemy_multipliers": base.matchups.duplicate(true),
					"reward": base.reward, "b0": snappedf(base.b0 * element.buff * school.buff, 0.01)
				}
	var normal_dps := {}
	for card in result.values():
		if card.rarity == "Normal":
			normal_dps[card.base] = maxf(float(normal_dps.get(card.base, 0.0)), float(card.damage) / float(card.interval))
	for card in result.values():
		card.rarity_damage_scale = 1.0 if card.rarity == "Normal" else float(normal_dps[card.base]) * float(RARITY_DPS_TARGET[card.rarity]) * float(card.interval) / float(card.damage)
	return result


static func matchup(character: Dictionary, enemy_element: String, enemy_role: String) -> float:
	return float(character.element_multipliers.get(enemy_element, 1.0)) * float(character.enemy_multipliers.get(enemy_role, 1.0))
