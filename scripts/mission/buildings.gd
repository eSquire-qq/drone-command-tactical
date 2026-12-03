class_name Buildings
extends RefCounted
## Fight in buildings: a building is a set of positions, not a
## modelled interior. A man at a WINDOW POST fires out and is seen only
## through that window (TerrainGrid.win_cell), with good cover; men deeper
## inside are hidden from outside. Doors and wall breaches are the ways in.
## Data: MapManager.buildings (see _reg_building). Orders: Squad "occupy" and
## "clear_bld". Numbers — AIConfig.BLD_*.


static func at(p: Vector3):
	return W.map.building_at(p) if W.map else null


## Puts a man on a window post (frees his old one).
static func claim(u, w: Dictionary) -> void:
	release(u)
	var o = w["occupant"]
	if o != null and is_instance_valid(o) and o != u and o.is_active():
		return
	w["occupant"] = u
	u.post = w
	u.post_pending = null
	u.global_position = w["post"]
	# face out of the window
	var d: Vector3 = w["dir"]
	u.yaw = atan2(-d.x, -d.z)
	u.rotation.y = u.yaw


static func release(u) -> void:
	if u.post != null:
		if u.post["occupant"] == u:
			u.post["occupant"] = null
		u.post = null


static func free_posts(b: Dictionary) -> Array:
	var out: Array = []
	for w in b["windows"]:
		if w["occupant"] == null or not is_instance_valid(w["occupant"]) or not w["occupant"].is_active():
			out.append(w)
	return out


## How useful a window post is against the known enemies: does it face them,
## can they be seen from it, how high it is. `threats` are positions.
static func post_score(w: Dictionary, threats: Array, toward: Vector3) -> float:
	var p: Vector3 = w["post"]
	var dir := toward - p
	dir.y = 0.0
	var s := 0.0
	if dir.length() > 0.5:
		s += (w["dir"] as Vector3).dot(dir.normalized()) * AIConfig.WIN_FACE_W
	if not threats.is_empty():
		var eye := p + Vector3(0, AIConfig.BLD_EYE, 0)
		var seen := 0
		for t in threats:
			if W.grid.visibility(eye, (t as Vector3) + Vector3(0, 1.2, 0)) >= 0.2:
				seen += 1
		s += float(seen) / threats.size() * AIConfig.WIN_SEE_W
	s += int(w.get("floor", 0)) * AIConfig.WIN_FLOOR_W
	return s


## The best posts for `n` men: the most useful first, but not all at the
## neighbouring windows of one floor or in one column up the wall.
## `near` = {"p": point, "n": wall normal} where the player points: the windows
## around it come first. `own` — a squad whose own posts count as free.
static func pick_posts(b: Dictionary, n: int, threats: Array, toward: Vector3, near = null, own = null) -> Array:
	var cands: Array = []
	var posts: Array = free_posts(b)
	if own != null:
		for m in own.members:
			if m.post != null and m.post["b"] == b["id"] and not posts.has(m.post):
				posts.append(m.post)
	for w in posts:
		var sc: float
		if near != null:
			sc = (w["dir"] as Vector3).dot(near["n"]) * AIConfig.WIN_FACE_W - (w["post"] as Vector3).distance_to(near["p"]) * AIConfig.WIN_NEAR_W
		else:
			sc = post_score(w, threats, toward)
		cands.append([sc, w])
	var out: Array = []
	while out.size() < n and not cands.is_empty():
		var bi := -1
		var bs := -INF
		for i in cands.size():
			var s: float = cands[i][0]
			var w: Dictionary = cands[i][1]
			for o in out:
				var op: Vector3 = o["post"]
				var wp: Vector3 = w["post"]
				if absi(int(o.get("floor", 0)) - int(w.get("floor", 0))) <= 1 and Vector2(op.x - wp.x, op.z - wp.z).length() < AIConfig.WIN_SPACING:
					s -= AIConfig.WIN_SPACING_PEN
			if s > bs:
				bs = s
				bi = i
		out.append(cands[bi][1])
		cands.remove_at(bi)
	return out


## The building under the cursor: the nearest one whose walls or roof the ray
## hits closer than `max_d`. {"b", "p": hit point, "n": face normal} or null.
static func ray_hit(from: Vector3, dir: Vector3, max_d: float):
	var best = null
	for b in W.map.buildings:
		var h: float = float(b["floors"]) * float(b["floor_h"]) + 0.5
		var basis := Basis(Vector3.UP, float(b["rot"]))
		var c: Vector3 = b["center"] + Vector3(0, h * 0.5, 0)
		var o: Vector3 = basis.inverse() * (from - c)
		var d: Vector3 = basis.inverse() * dir
		var half := Vector3(b["size"].x * 0.5, h * 0.5, b["size"].y * 0.5)
		var t0 := 0.0
		var t1 := max_d
		var axis := -1
		for k in 3:
			if absf(d[k]) < 0.00001:
				if absf(o[k]) > half[k]:
					t1 = -1.0
				continue
			var a: float = (-half[k] - o[k]) / d[k]
			var e: float = (half[k] - o[k]) / d[k]
			if minf(a, e) > t0:
				t0 = minf(a, e)
				axis = k
			t1 = minf(t1, maxf(a, e))
		if axis < 0 or t0 > t1 or t0 >= max_d:
			continue
		max_d = t0
		var n := Vector3.ZERO
		n[axis] = -signf(d[axis])
		best = {"b": b, "p": from + dir * t0, "n": basis * n}
	return best


## Enemy garrison placed on a slot inside a building: take the nearest free
## window (or stay inside).
static func garrison(u) -> void:
	var b = at(u.global_position)
	if b == null:
		return
	var best = null
	var bd := INF
	for w in free_posts(b):
		var p: Vector3 = w["post"]
		var d: float = Vector2(p.x - u.global_position.x, p.z - u.global_position.z).length() - float(w.get("floor", 0)) * 3.0
		if d < bd:
			bd = d
			best = w
	if best != null:
		claim(u, best)
		u.slot = u.global_position


## Active men of `side` inside the building's footprint.
static func men_inside(b: Dictionary, side: int) -> Array:
	var out: Array = []
	for u in W.units:
		if u.side == side and u.is_active() and u.vehicle == null:
			var i: int = W.grid.cidx(u.global_position.x, u.global_position.z)
			if W.map.building_cell.get(i, -1) == b["id"]:
				out.append(u)
	return out


## The way in nearest to `from`: a door, or a breached wall piece of this building.
static func entry(b: Dictionary, from: Vector3) -> Dictionary:
	var best: Dictionary = {}
	var bd := INF
	for d in b["doors"]:
		var dd: float = (d["out"] as Vector3).distance_to(from)
		if dd < bd:
			bd = dd
			best = d
	if W.field:
		for p in W.field.pieces:
			if p["kind"] == "wall" and int(p["state"]) == 2:
				var pp: Vector3 = p["pos"]
				if W.map.building_cell.get(W.grid.cidx(pp.x, pp.z), -1) != b["id"]:
					continue
				var c: Vector3 = b["center"]
				var n := (pp - c)
				n.y = 0.0
				n = n.normalized()
				var e := {"out": W.grid.ground(pp + n * 2.0), "in": W.grid.ground(pp - n * 1.2), "breach": true}
				var dd: float = (e["out"] as Vector3).distance_to(from)
				if dd < bd:
					bd = dd
					best = e
	return best


## Is a man inside under the roof (hidden from the drone above)?
static func under_roof(u) -> bool:
	var b = at(u.global_position)
	return b != null and bool(b["roof"])


## Buildings that still hold active men of `side` (nearest to `from` first).
static func held_by(side: int, from: Vector3) -> Array:
	var out: Array = []
	if W.map == null:
		return out
	for b in W.map.buildings:
		if not men_inside(b, side).is_empty():
			out.append(b)
	out.sort_custom(func(a, z): return (a["center"] as Vector3).distance_to(from) < (z["center"] as Vector3).distance_to(from))
	return out


## Both men inside the same building: they meet on the stairs and in the
## corridors (floors and rooms are not modelled) — they can see each other.
static func same(a, b) -> bool:
	var ba = at(a.global_position)
	if ba == null:
		return false
	var bb = at(b.global_position)
	return bb != null and bb["id"] == ba["id"]
