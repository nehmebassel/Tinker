class_name Pneumatics
extends RefCounted
## Syringes (item 12, Boyle's law). Each syringe pairs with the nearest other syringe within
## HOSE_PX (creation order): a hose joins them and they share one body of gas. Per tick:
##   V = sum of gas lengths (px, times the barrel area, which is the same for every syringe)
##   P / P0 = V0 / V                                  Boyle: P V = constant at fixed temperature
##   push on each plunger = PA0 (P/P0 - 1), outward along its barrel
## Press one plunger in and the other comes out. A lone syringe is a gas spring.

const HOSE_PX := 288.0
const PA0 := 6000.0  # atmospheric pressure times barrel area, in force units
const MIN_GAS := 8.0

var groups: Array = []  # [[syringe, ...], V0]


static func build(sim: Node) -> Pneumatics:
	var syr: Array = []
	for p in sim.parts:
		if p.is_in_group("syringe") and p.plunger != null:
			syr.append(p)
	if syr.is_empty():
		return null
	var pn := Pneumatics.new()
	var used := {}
	for i in syr.size():
		if used.has(i):
			continue
		used[i] = true
		var best := -1
		var bd := HOSE_PX
		for j in range(i + 1, syr.size()):
			if used.has(j):
				continue
			var d: float = syr[i].global_position.distance_to(syr[j].global_position)
			if d <= bd:
				bd = d
				best = j
		var g := [syr[i]]
		if best >= 0:
			used[best] = true
			g.append(syr[best])
			syr[i].hose_to = syr[best]
		var v0 := 0.0
		for s in g:
			v0 += s.gas_length()
		pn.groups.append([g, v0])
		for s in g:
			s.set_ratio(1.0)
	return pn


func step() -> void:
	for grp in groups:
		var v := 0.0
		for s in grp[0]:
			v += maxf(s.gas_length(), MIN_GAS)
		var ratio: float = grp[1] / v
		for s in grp[0]:
			s.set_ratio(ratio)
			s.push(PA0 * (ratio - 1.0))
