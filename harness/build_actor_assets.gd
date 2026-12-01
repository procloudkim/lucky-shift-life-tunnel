extends "res://harness/build_visual_assets.gd"
const Actors := preload("res://scripts/visual/actor_meshes.gd")
func run():
	for base in ["knight","mage","hunter","bomber","wanderer"]:
		save_model(Actors.armor(base),"res://assets/prop/armor_%s.glb"%base)
	for kind in ["swarm","armored","occluder"]:
		var model=Actors.monster(kind)
		root.add_child(model)
		save_model(model,"res://assets/char/enemy_%s.glb"%kind)
	print("VISUAL-08 exported five modular armor kits and three non-human monsters")
	quit()
