class_name Squad
extends Node
## SquadController: shared knowledge of the enemy, orders, formation slots,
## bounding overwatch for assaults, mount/dismount, help requests, morale.

var side = 0
var sname = ""
var short = ""
var kind = ""
var members: Array = []
var order = "hold"
var order_pos = Vector3.ZERO
var order_dir = Vector3(0, 0, -1)
var rally = Vector3.ZERO
var known = {}
var danger_spots: Array = []   # [position, until] where a member fell
var leaderless_t := 0.0        # the leader is down: no command until this runs out
var acting = null              # who took over command
var pending_order = null       # an order given while there was no command: [type, pos, line_end]
var _reassault_n := 0      # how many times an "assault finished" was turned back into clearing
var clear_ext := 0       # times a clear order was extended along the trench
var occupy_near = null   # {"p", "n"}: the place on the wall the player pointed at (for the next _occupy)
var bld = null           # building of an "occupy" / "clear_bld" order
var force_bound := false # "перебіжками": the assault machinery bounds even without contact
var follow_v = null      # order "follow_veh": the vehicle to walk behind
var _follow_t := 0.0
var sup_pos = null       # suppression order: fire at this point until sup_until
var sup_until := -1.0
var bld_phase := 0       # clear_bld: 0 stack at the entry, 1 grenade, 2 entry, 3 search
var bld_t := 0.0
var bld_entry: Dictionary = {}
var bld_quiet := 0.0
var corners = {}        # trench corners already cleared: key -> time
var vehicle = null
var mounted = false
var selected = false
var help_cd = 10.0
var losses_reported = 0
var help_time = -999.0
var half_lost = false
# assault
var assault_path = PackedVector3Array()
var assault_progress = 0.0
var assault_len = 0.0
var bound_team = 0
var bound_t = 0.0
var final_slots: Array = []
var contact_mode = false
var _pinned_msg_t := -99.0
var nade_claims := {}     # grenade target spot -> time (one grenade per spot at a time)
var nade_log: Array = []  # times of the squad's recent grenades
# assault pacing
var assault_start_n := 0
var loss_times: Array = []
var _down_seen := 0
var assault_pause_t := 0.0
# enemy data
var defend_slots: Array = []
var alt_slots: Array = []
var fallback_slots: Array = []
var is_reserve = false
var team_name = ""


func _ready() -> void:
	Events.unit_state_changed.connect(_on_member_down)


## After the spell without a leader: the most experienced man left takes over
## (rank, then steadiness), says so, and a waiting order is carried out.
func _take_command() -> void:
	var best = null
	var bs := -INF
	for m in active_members():
		var sc: float = (1.0 if m.rank_short != "" else 0.0) * 2.0 + m.discipline + m.grit + (0.5 if m.role in ["mg", "rifleman"] else 0.0) - m.supp_level * 0.3
		if sc > bs:
			bs = sc
			best = m
	acting = best
	if best == null:
		return
	if side == 0:
		radio("order", Loc.t("%s прийняв командування.") % best.display_name(), "info")
	if pending_order != null:
		var po: Array = pending_order
		pending_order = null
		issue_order(po[0], po[1], po[2])


func _process(delta: float) -> void:
	if not Prof.on:
		_process_body(delta)
		return
	var t0 := Time.get_ticks_usec()
	_process_body(delta)
	Prof.add("squad", t0)


func _process_body(delta: float) -> void:
	if not W.running():
		return
	help_cd -= delta
	_expire_knowledge()
	if side == 0:
		var td := Time.get_ticks_usec() if Prof.on else 0
		_update_drag(delta)
		if Prof.on:
			Prof.add("squad.drag", td)
		_update_demo(delta)
		td = Time.get_ticks_usec() if Prof.on else 0
		_update_resupply(delta)
		if Prof.on:
			Prof.add("squad.resup", td)
	_update_solo_mount()
	if leaderless_t > 0.0:
		leaderless_t -= delta
		if leaderless_t <= 0.0:
			_take_command()
		elif order == "assault":
			return   # no new bounds without a leader: the men hold where they are
	if order == "assault":
		_update_assault(delta)
	elif order == "mount":
		_update_mount()
	elif order == "clear_bld":
		_update_clear_bld(delta)
	elif order == "occupy":
		_update_occupy(delta)
	elif order == "follow_veh":
		_update_follow(delta)
	elif order == "clear":
		if _all_arrived(3.0):
			# a known enemy further along the same trench: keep clearing
			var nxt = _clear_next()
			if nxt != null and clear_ext < 3:
				var ext := clear_ext + 1
				if side == 0:
					radio("order", Loc.t("противник далі по траншеї — продовжуємо зачистку."), "info")
				issue_order("clear", nxt)
				clear_ext = ext
				return
			order = "hold"
			for m in members:
				m.follow_ahead = null
			if side == 0:
				radio("order", Loc.t("ділянку окопу зачищено, закріплюємось."), "good")
				if W.blog:
					W.blog.add("order", Loc.t("%s: ділянку окопу зачищено") % short, center())
	elif order == "move" or order == "retreat":
		if not mounted and _all_arrived(3.0):
			order = "hold"
	_check_morale_and_help()


# ------------------------------------------------------------------ queries
# ------------------------------------------------------------------ demolition
## A man of ours next to an enemy ammunition depot or EW station with no
## enemy around it plants a charge; it goes off after a fuse while the squad
## walks away.
var _demo_t := 0.0
var demo_charge = null           # the depot with our charge on it


func _update_demo(delta: float) -> void:
	_demo_t -= delta
	if _demo_t > 0.0 or demo_charge != null:
		return
	_demo_t = 2.0
	var targets: Array = []
	for b in W.bunkers:
		if b.side == 1 and b.kind == "depot" and not b.destroyed:
			targets.append(b)
	if W.ew:
		for st in W.ew.stations:
			if not st.destroyed:
				targets.append(st)
	for b in targets:
		var bp: Vector3 = b.global_position
		var m = null
		for u in active_members():
			if u.action == "" and u.dragging == null and u.resup_v == null and u.global_position.distance_to(bp) < AIConfig.DEMO_REACH:
				m = u
				break
		if m == null:
			continue
		var clear := true
		for e in W.units:
			if e.side == 1 and e.is_active() and e.global_position.distance_to(bp) < AIConfig.DEMO_CLEAR:
				clear = false
				break
		if not clear:
			continue
		m.start_action("demo", AIConfig.DEMO_PLANT_T, b)
		b.ever_seen = true
		radio("order", (Loc.t("%s закладає заряд на склад боєприпасів.") if b is Bunker else Loc.t("%s закладає заряд на станцію РЕБ.")) % m.display_name(), "info")
		return


## Called by the man when the charge is on: everybody of ours near it walks
## off, the charge goes off after the fuse.
func demo_planted(m, b) -> void:
	if b == null or not is_instance_valid(b) or b.destroyed:
		return
	demo_charge = b
	radio("order", Loc.t("заряд закладено — відходимо! Вибух через %d с.") % int(AIConfig.DEMO_FUSE), "warn")
	var bp: Vector3 = b.global_position
	var r: float = AIConfig.DEPOT_BLAST_R if b is Bunker else 4.0
	for u in W.units:
		if u.side == 0 and u.is_active() and u.global_position.distance_to(bp) < r + 12.0:
			var away: Vector3 = u.global_position - bp
			away.y = 0.0
			if away.length() < 0.5:
				away = Vector3(0, 0, 1)
			u.move_to(W.grid.free_point(bp + away.normalized() * (r + 14.0)), true)
	get_tree().create_timer(AIConfig.DEMO_FUSE).timeout.connect(func() -> void:
		if is_instance_valid(b) and not b.destroyed and W.running():
			if b is Bunker:
				b.take_damage(9999.0, m if is_instance_valid(m) else null)
			else:
				b.take_damage(9999.0, m if is_instance_valid(m) else null, "direct", 0.0)
				W.fx.explosion(b.global_position + Vector3(0, 0.6, 0), 4.0)
		demo_charge = null)


# ------------------------------------------------------------------ resupply
## A squad holding near one of our vehicles sends the men short of magazines
## to its rear door, two at a time; aboard, the men top up from the stock as
## the vehicle drives. The "ammo" button walks the squad to the nearest
## vehicle with a stock and tops up everybody.
var resup_call = null            # the vehicle the "ammo" order walks us to
var _resup_t := 0.0
var _resup_onb := 0.0
var resup_men := {}              # man -> seconds on the way
var resup_done := 0              # men topped up (tests, soak)
var _resup_told := false
var _resup_call_t := 0.0


func _update_resupply(delta: float) -> void:
	for m in resup_men.keys():
		resup_men[m] = float(resup_men[m]) + delta
		_resup_step(m)
	if mounted:
		_resup_aboard(delta)
		return
	_resup_t -= delta
	if _resup_t > 0.0:
		return
	_resup_t = AIConfig.RESUP_CHECK_T
	if resup_call != null:
		_resup_call_t += AIConfig.RESUP_CHECK_T
		if not is_instance_valid(resup_call) or resup_call.state == "destroyed" or (resup_call.stock_rounds <= 0 and resup_call.stock_nades <= 0):
			resup_call = null
		elif order != "hold":
			resup_call = null   # another order came in
		elif _resup_call_t > 90.0 or (_all_arrived(3.0) and resup_call.global_position.distance_to(center()) > AIConfig.RESUP_R + 20.0):
			# it could not be done (the vehicle drove off, the enemy is at it): give it up
			resup_call = null
			if side == 0:
				radio("ammo", Loc.t("поповнити набої не вдалося."), "warn")
	if order != "hold" or leaderless_t > 0.0 or resup_men.size() >= AIConfig.RESUP_RUNNERS:
		return
	var need_n: int = 1 if resup_call != null else AIConfig.RESUP_NEED
	var any_short := false
	for m in active_members():
		if resup_men.size() >= AIConfig.RESUP_RUNNERS:
			break
		if m.escort != null:
			continue   # taking a prisoner to the rear: the others do not wait for him
		if resup_men.has(m) or not _resup_short(m, need_n):
			continue
		any_short = true
		if m.supp_level >= 2 or m.broken or m.action != "" or m.dragging != null or m.solo != "" or m.bunker != null or m.post != null:
			continue
		var v = _resup_vehicle(m.global_position, AIConfig.RESUP_R)
		if v == null:
			continue
		m.resup_v = v
		m.aid_target = null
		m.move_to(W.grid.free_point(v.rear_point()), true)
		resup_men[m] = 0.0
		if not _resup_told:
			_resup_told = true
			radio("ammo", Loc.t("поповнюємо набої з %s.") % v.vname, "info")
	if not any_short and resup_men.is_empty():
		_resup_told = false
		if resup_call != null:
			resup_call = null
			radio("ammo", Loc.t("набої поповнено."), "good")


## Short of ammunition: missing this many magazines or more, or grenades.
func _resup_short(m, need_n: int) -> bool:
	if m.mags_left >= 0 and m.mags_start > 0 and m.mags_start - m.mags_left >= need_n:
		return true
	return m.nades_start - m.grenades >= need_n + 1 or (need_n == 1 and m.grenades < m.nades_start)


## The nearest of our vehicles that can hand out ammunition within r of p,
## not next to the enemy.
func _resup_vehicle(p: Vector3, r: float):
	var best = null
	var bd := r
	for v in W.vehicles:
		if not is_instance_valid(v) or v.side != side or not v.can_resupply():
			continue
		var d: float = v.global_position.distance_to(p)
		if d > bd:
			continue
		var thr = nearest_threat(v.global_position)
		if thr != null and (thr as Vector3).distance_to(v.global_position) < AIConfig.RESUP_SAFE:
			continue
		best = v
		bd = d
	return best


func _resup_step(m) -> void:
	var v = m.resup_v
	var bad: bool = not is_instance_valid(m) or not m.is_active() or v == null or not is_instance_valid(v)
	if bad or v.state == "destroyed" or v.offmap or float(resup_men[m]) > AIConfig.RESUP_MAX_T or m.supp_level >= 3 or order != "hold":
		_resup_end(m)
		return
	if m.action == "resupply":
		return
	var rp: Vector3 = v.rear_point()
	if Vector2(m.global_position.x - rp.x, m.global_position.z - rp.z).length() < 2.8 and not v.moving:
		m.start_action("resupply", AIConfig.RESUP_TAKE_T)
		return
	if not m.moving:
		m.move_to(W.grid.free_point(rp), true)


## Called by the man when he is done at the rear door.
func resupply_taken(m) -> void:
	var v = m.resup_v
	if v != null and is_instance_valid(v) and v.state != "destroyed":
		if v.resupply(m):
			resup_done += 1
	_resup_end(m)


func _resup_end(m) -> void:
	resup_men.erase(m)
	if not is_instance_valid(m):
		return
	m.resup_v = null
	if m.is_active() and m.action == "":
		if m.slot != Vector3.ZERO:
			m.move_to(m.slot, true)
		else:
			m.stop()


func _resup_aboard(delta: float) -> void:
	if vehicle == null or not is_instance_valid(vehicle) or vehicle.state == "destroyed":
		return
	_resup_onb -= delta
	if _resup_onb > 0.0:
		return
	_resup_onb = AIConfig.RESUP_ONBOARD_T
	var any := false
	for m in members:
		if m.vehicle != vehicle or m.health >= Soldier.H.INCAP:
			continue
		var per: int = int(m.weapon.get("mag", 0))
		if m.mags_left >= 0 and m.mags_left < m.mags_start and per > 0 and vehicle.stock_rounds >= per:
			m.mags_left += 1
			vehicle.stock_rounds -= per
			m.resupplied_rounds += per
			m._ammo_told = false
			any = true
		if m.grenades < m.nades_start and vehicle.stock_nades > 0:
			m.grenades += 1
			vehicle.stock_nades -= 1
			any = true
	if any and not _resup_told:
		_resup_told = true
		radio("ammo", Loc.t("поповнюємо набої в машині."), "info")
	elif not any:
		_resup_told = false


## The "ammo" order: to the nearest vehicle with a stock; false when none.
func order_resupply() -> bool:
	if mounted:
		return vehicle != null and is_instance_valid(vehicle) and (vehicle.stock_rounds > 0 or vehicle.stock_nades > 0)
	var c := center()
	var best = null
	var bd: float = AIConfig.RESUP_CALL_R
	for v in W.vehicles:
		if not is_instance_valid(v) or v.side != side or v.state == "destroyed" or v.offmap:
			continue
		if v.stock_rounds <= 0 and v.stock_nades <= 0:
			continue
		var d: float = v.global_position.distance_to(c)
		if d < bd:
			best = v
			bd = d
	if best == null:
		return false
	var spot: Vector3 = best.rear_point() - best.forward() * 5.0
	issue_order("hold", W.grid.free_point(W.grid.clamp_in(spot, 4.0)))
	if order == "hold":
		resup_call = best
		_resup_call_t = 0.0
		_resup_t = 0.5
		radio("ammo", Loc.t("йдемо до %s по набої.") % best.vname, "info")
	return true


# ------------------------------------------------------------------ casualty drag
## A man down in the open, seen from where the enemy is, is dragged by two of
## his comrades to the nearest cover; first aid and the evacuation take him
## from there. One drag per squad at a time, nobody goes out under heavy fire
## or next to the enemy.
var drag: Dictionary = {}       # {c, men, to, t, grabbed}
var _drag_t := 0.0
var drag_done := 0               # casualties dragged to cover (tests, soak)


func _update_drag(delta: float) -> void:
	if not drag.is_empty():
		_drag_step(delta)
		return
	_drag_t -= delta
	if _drag_t > 0.0:
		return
	_drag_t = AIConfig.DRAG_CHECK_T
	if order in ["mount", "mounted", "escort"] or leaderless_t > 0.0:
		return
	var act := active_members()
	if act.size() < 3:
		return   # somebody has to keep fighting
	for c in members:
		if c.health != Soldier.H.INCAP or c.carried or c.on_board or c.evacuated or c.vehicle != null:
			continue
		if c.aid_by != null and is_instance_valid(c.aid_by) and c.aid_by.action == "aid":
			continue   # already being bandaged where he lies
		if c.drag_n >= 2:
			continue   # dragged twice already: bandage him where he is
		var to = drag_cover_for(c)
		if to == null:
			continue
		var men := _drag_helpers(c, act)
		if men.size() < 2:
			continue
		for m in men:
			if m.aid_target != null and is_instance_valid(m.aid_target):
				m.aid_target.aid_by = null
			m.aid_target = null
			if m.post != null:
				m.leave_post()
			m.dragging = c
			m.follow_ahead = null   # out of the file
			m.move_to(W.grid.free_point(c.global_position + Vector3(randf_range(-0.7, 0.7), 0, randf_range(-0.7, 0.7))), true)
		drag = {"c": c, "men": men, "to": to, "t": 0.0, "grabbed": false}
		c.drag_n += 1
		radio("evac", Loc.t("%s у відкритому — тягнемо в укриття.") % c.display_name(), "warn")
		return


## The same, remembered for a couple of seconds (first aid asks it often).
var _dc_cache := {}


func drag_cover_for(c):
	var e = _dc_cache.get(c)
	if e != null and W.time - float(e[0]) < AIConfig.DRAG_CHECK_T:
		return e[1]
	var to = _drag_cover(c)
	_dc_cache[c] = [W.time, to]
	return to


## Will this squad drag him now (so first aid waits until he is in cover)?
func will_drag(c) -> bool:
	if c.drag_n >= 2 or not drag.is_empty() or order in ["mount", "mounted", "escort"] or leaderless_t > 0.0:
		return false
	var act := active_members()
	if act.size() < 3 or drag_cover_for(c) == null:
		return false
	return _drag_helpers(c, act).size() >= 2


## Where to drag him, or null when he is fine where he lies (in a trench, a
## building, already hidden from the enemy) or when it is too hot to go there.
func _drag_cover(c):
	var p: Vector3 = c.global_position
	if W.grid.in_channel(p, 1.2) or Buildings.at(p) != null or c.bunker != null:
		return null
	var thr: Array = []
	for t in threat_points(p, AIConfig.DRAG_THREATS):
		var d: float = (t as Vector3).distance_to(p)
		if d < AIConfig.DRAG_CLOSE:
			return null   # too hot: nobody goes out there
		if d < AIConfig.DRAG_THREAT:
			thr.append(t)
	if thr.is_empty():
		return null
	# the enemy who sees him best decides where the cover is
	var v_here := 0.0
	var worst: Vector3 = thr[0]
	for t in thr:
		var v := _seen_from(t, p)
		if v > v_here:
			v_here = v
			worst = t
	if v_here < AIConfig.DRAG_EXPOSED:
		return null
	return _drag_spot(p, thr, worst, v_here)


## The nearest spot (one nav cell apart) that hides him from the enemy who
## sees him best, then checked against all of them and for a short way there.
func _drag_spot(p: Vector3, thr: Array, worst: Vector3, v_here: float):
	var g = W.grid
	var r := AIConfig.DRAG_COVER_R
	var n := int(r / g.CS)
	var cands: Array = []
	for dz in range(-n, n + 1):
		for dx in range(-n, n + 1):
			var q := Vector3(p.x + dx * g.CS, 0, p.z + dz * g.CS)
			var d := Vector2(q.x - p.x, q.z - p.z).length()
			if d < 2.0 or d > r or g.inf_solid[g.cidx(q.x, q.z)] != 0:
				continue
			var trench: bool = g.in_channel(q, 1.2)
			var v := _seen_from(worst, q)
			if v > v_here - AIConfig.DRAG_MIN_GAIN and not trench:
				continue
			cands.append([v + d / r * 0.4 - (0.3 if trench else 0.0), q, trench])
	cands.sort_custom(func(a, b): return a[0] < b[0])
	for k in mini(10, cands.size()):
		var q: Vector3 = cands[k][1]
		var v_to := 0.0
		for t in thr:
			v_to = maxf(v_to, _seen_from(t, q))
		if v_here - v_to < AIConfig.DRAG_MIN_GAIN and not cands[k][2]:
			continue
		# cover round the corner of a house is no use: a long drag in the open
		var path: PackedVector3Array = g.find_path_inf(p, q, false)
		var plen := 0.0
		var prev := p
		for w in path:
			plen += prev.distance_to(w)
			prev = w
		if path.is_empty() or plen > r * AIConfig.DRAG_PATH_K:
			continue
		return g.ground(q)
	return null


## Is he out of sight of the enemies near him now?
func _hidden(p: Vector3) -> bool:
	for t in threat_points(p, AIConfig.DRAG_THREATS):
		if (t as Vector3).distance_to(p) < AIConfig.DRAG_THREAT and _seen_from(t, p) >= AIConfig.DRAG_EXPOSED * 0.5:
			return false
	return true


## How well a man lying at `p` is seen from an enemy at `t`.
func _seen_from(t: Vector3, p: Vector3) -> float:
	return W.grid.visibility(t + Vector3(0, 1.5, 0), W.grid.ground(p) + Vector3(0, AIConfig.COVER_BODY_H, 0))


## The two nearest men who can do it: not the leader, not pinned, not busy.
func _drag_helpers(c, act: Array) -> Array:
	var cands: Array = []
	var ld = leader()
	for m in act:
		if m == ld or m.health != Soldier.H.HEALTHY or m.supp_level >= 2 or m.broken:
			continue
		if m.bunker != null or m.action != "" or m.dragging != null or m.solo != "":
			continue
		var d: float = m.global_position.distance_to(c.global_position)
		if d < AIConfig.DRAG_REACH:
			cands.append([d, m])
	cands.sort_custom(func(a, b): return a[0] < b[0])
	var out: Array = []
	for k in mini(2, cands.size()):
		out.append(cands[k][1])
	return out


func _drag_step(delta: float) -> void:
	var c = drag["c"]
	drag["t"] += delta
	var men: Array = []
	for m in drag["men"]:
		if is_instance_valid(m) and m.is_active() and m.supp_level < 3 and m.dragging == c:
			men.append(m)
	var lost: bool = not is_instance_valid(c) or c.health != Soldier.H.INCAP or c.on_board or c.evacuated
	if lost or men.size() < 2 or float(drag["t"]) > AIConfig.DRAG_MAX_T or order in ["mount", "mounted"]:
		_drag_end(false)
		return
	var to: Vector3 = drag["to"]
	drag["rt"] = float(drag.get("rt", 0.0)) - delta
	var reroute: bool = drag["rt"] <= 0.0   # re-routes at most once a second
	if reroute:
		drag["rt"] = 1.0
	if not drag["grabbed"]:
		var near := 0
		for m in men:
			var dc: float = m.global_position.distance_to(c.global_position)
			# as close as the ground lets him (a casualty by a tree or a wall)
			if dc < 2.2 or (dc < 3.2 and not m.moving):
				near += 1
			elif reroute and not _heading_to(m, c.global_position, 2.5):
				m.move_to(W.grid.free_point(c.global_position), true)
		if near >= 2:
			drag["grabbed"] = true
			c.carried = true
			drag["gt"] = 0.0
			for m in men:
				m.move_to(to, false)
		return
	var mid := Vector3.ZERO
	for m in men:
		mid += m.global_position
	mid /= men.size()
	# dragged along the ground behind them
	c.global_position = W.grid.ground(mid) + Vector3(0, 0.15, 0)
	c.yaw = men[0].yaw
	c.rotation.y = c.yaw
	drag["gt"] = float(drag.get("gt", 0.0)) + delta
	var left := Vector2(mid.x - to.x, mid.z - to.z).length()
	var walking := false
	for m in men:
		walking = walking or m.moving
	# there, or as close as the ground lets them get, or already out of sight
	drag["ht"] = float(drag.get("ht", 0.0)) - delta
	var hidden := false
	if drag["ht"] <= 0.0:
		drag["ht"] = 0.5
		hidden = _hidden(c.global_position)
	if left < 1.6 or (left < 3.0 and not walking and float(drag["gt"]) > 2.0) or hidden:
		_drag_end(true)
		return
	for m in men:
		if reroute and not _heading_to(m, to, 2.5):
			m.move_to(to, false)   # a new order for the squad does not tear them away


## Is he walking to `p` (or already there)?
func _heading_to(m, p: Vector3, tol: float) -> bool:
	if not m.moving or m.path.is_empty():
		return m.global_position.distance_to(p) < tol
	return (m.path[m.path.size() - 1] as Vector3).distance_to(p) < tol


func _drag_end(ok: bool) -> void:
	var c = drag["c"]
	if is_instance_valid(c):
		c.carried = false
		if c.health == Soldier.H.INCAP:
			var to: Vector3 = drag["to"]
			# laid down right in the covered spot (cover behind a low wall is narrow)
			if ok and c.global_position.distance_to(to) < 3.5:
				c.global_position = to
			else:
				c.global_position = W.grid.ground(c.global_position)
	for m in drag["men"]:
		if is_instance_valid(m) and m.dragging == c:
			m.dragging = null
			# back to his place in the squad's order (the clearing file waits for him)
			if m.is_active() and m.slot != Vector3.ZERO:
				m.move_to(m.slot, true)
			else:
				m.stop()
	if ok and is_instance_valid(c):
		drag_done += 1
		radio("evac", Loc.t("%s в укритті.") % c.display_name(), "good")
	drag = {}


func active_members() -> Array:
	var out: Array = []
	for m in members:
		if m.is_active():
			out.append(m)
	return out


func alive_count() -> int:
	var c = 0
	for m in members:
		if m.health != Soldier.H.DEAD and not m.evacuated:
			c += 1
	return c


func active_count() -> int:
	return active_members().size()


func center() -> Vector3:
	if mounted and vehicle != null and is_instance_valid(vehicle):
		return vehicle.global_position
	var act = active_members()
	if act.is_empty():
		for m in members:
			if m.health != Soldier.H.DEAD:
				return m.global_position
		return members[0].global_position if members.size() > 0 else Vector3.ZERO
	var c = Vector3.ZERO
	for m in act:
		c += m.global_position
	return c / act.size()


## Radio report from this squad (delayed / garbled by RadioSystem).
func radio(type: String, text: String, kind: String = "info") -> void:
	if side != 0:
		return
	if W.radio:
		W.radio.report(self, type, text, kind)
	else:
		Events.msg("%s: %s" % [short, text], kind)


## Contact report: how many, what, where - as the men see it.
func contact_report() -> String:
	var n := 0
	var kinds := {}
	var sum := Vector3.ZERO
	for e in known.keys():
		if not is_instance_valid(e) or W.time - float(known[e]["t"]) > 12.0:
			continue
		n += 1
		sum += known[e]["pos"]
		var k: String = W.intel._kind(e) if W.intel else Loc.t("піхота")
		kinds[k] = int(kinds.get(k, 0)) + 1
	if n == 0:
		return Loc.t("контакт! Переходимо до перебіжок.")
	var ld = leader()
	var reliable: bool = avg_level() < 2.5 and ld != null and ld.role == "leader"
	var c: Vector3 = center()
	var at: Vector3 = sum / n
	var what := Loc.t("піхота")
	if kinds.has("кулемет"):
		what = "кулемет" if n == 1 else Loc.t("піхота з кулеметом")
	elif kinds.has("техніка"):
		what = "техніка"
	var dist := int(round(c.distance_to(at) / 10.0) * 10.0)
	var cnt: String = RadioSystem.estimate(n, reliable) if reliable else "~" + RadioSystem.estimate(n, reliable)
	return Loc.t("контакт! %s, %s, %s, %d м. Переходимо до перебіжок.") % [Loc.t(what), cnt, RadioSystem.bearing(c, at), dist]


func leader():
	for m in members:
		if m.role == "leader" and m.is_active():
			return m
	if acting != null and is_instance_valid(acting) and acting.is_active():
		return acting
	var act = active_members()
	return act[0] if act.size() > 0 else null


func avg_suppression() -> float:
	var act = active_members()
	if act.is_empty():
		return 0.0
	var s = 0.0
	for m in act:
		s += m.suppression
	return s / act.size()


func avg_morale() -> float:
	var act = active_members()
	if act.is_empty():
		return 0.0
	var s = 0.0
	for m in act:
		s += m.morale
	return s / act.size()


func knows(e) -> bool:
	if known.has(e):
		return W.time - float(known[e]["t"]) < 10.0
	if side == 0 and e is Soldier and e.revealed > 0.0:
		return true
	if side == 0 and e is Soldier and e.marked:
		return true
	return false


func report(e, pos: Vector3) -> void:
	var fresh = not known.has(e)
	if fresh and known.is_empty():
		# the first contact surprises everybody, each in his own time
		for m in members:
			if m.is_active():
				m.surprise()
	known[e] = {"t": W.time, "pos": pos}
	if fresh and side == 1 and W.enemy_ai:
		W.enemy_ai.raise_alert(2)
	if side == 1 and e is Vehicle and W.enemy_ai:
		W.enemy_ai.share(self, e, pos)


func hear(pos: Vector3, src) -> void:
	# approximate knowledge from gunfire
	if src != null and is_instance_valid(src) and not known.has(src):
		known[src] = {"t": W.time - 5.0, "pos": pos + Vector3(randf_range(-5, 5), 0, randf_range(-5, 5))}
	if side == 0 and W.intel and src != null and is_instance_valid(src) and src.side != 0:
		W.intel.heard(src, pos, short)


func threat_level() -> int:
	for e in known.keys():
		if W.time - float(known[e]["t"]) < 12.0:
			return 1
	return 0


func nearest_threat(pos: Vector3):
	var best = null
	var bd = INF
	for e in known.keys():
		var p: Vector3 = known[e]["pos"]
		var d = p.distance_to(pos)
		if d < bd:
			bd = d
			best = p
	return best


## Up to `n` known enemy positions nearest to `p` (seen lately by this squad;
## for our side also the enemies the drone / other troops have revealed).
func threat_points(p: Vector3, n: int) -> Array:
	var pts: Array = []
	for e in known.keys():
		if W.is_alive_target(e) and W.time - float(known[e]["t"]) < 30.0:
			pts.append(known[e]["pos"])
	if side == 0:
		for u in W.units:
			if u.side == 1 and u.is_active() and (u.revealed > 0.0 or u.marked) and not known.has(u):
				pts.append(u.global_position)
	pts.sort_custom(func(a, b): return (a as Vector3).distance_to(p) < (b as Vector3).distance_to(p))
	return pts.slice(0, n)


## Where to look from a building when no enemy is known yet: on, the way we
## were going (our side), or towards where we come from (theirs).
func _look_dir_point(b: Dictionary) -> Vector3:
	var c: Vector3 = b["center"]
	var thr := threat_points(c, AIConfig.WIN_THREATS)
	if not thr.is_empty():
		var s := Vector3.ZERO
		for t in thr:
			s += t
		return s / thr.size()
	if side == 0 and W.mission:
		var r: Rect2 = W.mission.def.objective_rect
		if r.has_area():
			return Vector3(r.get_center().x, 0, r.get_center().y)
	var away: Vector3 = c - center()
	return c + (away.normalized() if away.length() > 1.0 else Vector3(0, 0, -1)) * 50.0


func occupied(except) -> Array:
	var out: Array = []
	for m in members:
		if m != except and m.is_active():
			out.append(m.slot if m.moving else m.global_position)
	# where a comrade has just fallen: nobody takes cover right there
	var i := danger_spots.size() - 1
	while i >= 0:
		if W.time > float(danger_spots[i][1]):
			danger_spots.remove_at(i)
		else:
			out.append(danger_spots[i][0])
		i -= 1
	return out


## A member is down: the men close by (their fright is DamageSystem's casualty
## shock) feel the strain, re-think their cover at once and avoid the spot
## For a while.
func _on_member_down(u, old: int, h: int) -> void:
	if u.squad != self or old >= Soldier.H.INCAP or h < Soldier.H.INCAP:
		return
	if (u.role == "leader" or u == acting) and active_count() > 0:
		acting = null
		leaderless_t = randf_range(AIConfig.LEADER_LOSS_MIN, AIConfig.LEADER_LOSS_MAX)
	var p: Vector3 = u.global_position
	danger_spots.append([p, W.time + AIConfig.DANGER_SPOT_T])
	for m in members:
		if m == u or not m.is_active():
			continue
		var d: float = m.global_position.distance_to(p)
		if d > AIConfig.COMRADE_R:
			continue
		var k: float = 1.0 - d / AIConfig.COMRADE_R
		m.stress = minf(100.0, m.stress + AIConfig.COMRADE_STRESS * k)
		m.ai.cover_t = 0.0


func _expire_knowledge() -> void:
	for e in known.keys():
		if not W.is_alive_target(e) or W.time - float(known[e]["t"]) > 25.0:
			known.erase(e)


func _all_arrived(tol: float) -> bool:
	for m in active_members():
		if m.moving or not m.arrived(tol):
			return false
	return true


# ------------------------------------------------------------------ orders
func formation_slots(pos: Vector3, dir: Vector3, count: int, line_end = null, spacing: float = 3.6) -> Array:
	var slots: Array = []
	var right = Vector3(-dir.z, 0, dir.x)
	for i in count:
		var p: Vector3
		if line_end != null:
			var k = 0.5 if count == 1 else float(i) / (count - 1)
			p = pos.lerp(line_end, k)
		else:
			var off = i - (count - 1) * 0.5
			p = pos + right * off * spacing - dir * absf(off) * 1.2
		p = W.grid.clamp_in(p, 3.0)
		slots.append(W.grid.free_point(p))
	return slots


## The slots of a player's order: near a trench the men line up along it,
## otherwise the usual formation.
func order_slots(pos: Vector3, dir: Vector3, count: int, line_end = null, spacing: float = 3.6) -> Array:
	var slots := formation_slots(pos, dir, count, line_end, spacing)
	if side != 0:
		return slots
	if line_end != null:
		for i in slots.size():
			var t = W.grid.snap_to_trench(slots[i], AIConfig.TRENCH_SNAP)
			if t != null:
				slots[i] = t
		return slots
	var c = W.grid.snap_to_trench(pos, AIConfig.TRENCH_SNAP)
	if c == null:
		return slots
	var line := _trench_slots(c, count, AIConfig.TRENCH_STEP)
	if line.size() < count:
		line = _trench_slots(c, count, AIConfig.TRENCH_STEP_MIN)   # a short trench: closer together
	for i in mini(line.size(), slots.size()):
		slots[i] = line[i]
	return slots


## Places along the trench (and its branches) from c outwards.
func _trench_slots(c: Vector3, count: int, step: float) -> Array:
	var out: Array = [c]
	var queue: Array = [c]
	var seen := {Vector2i(roundi(c.x), roundi(c.z)): true}
	var k := 0
	while k < queue.size() and k < 400 and out.size() < count:
		var p: Vector3 = queue[k]
		k += 1
		for off in [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1), Vector3(1, 0, 1), Vector3(1, 0, -1), Vector3(-1, 0, 1), Vector3(-1, 0, -1)]:
			var q: Vector3 = p + off
			var key := Vector2i(roundi(q.x), roundi(q.z))
			if seen.has(key) or not W.grid.in_bounds(q.x, q.z):
				continue
			seen[key] = true
			var s = W.grid.snap_to_trench(q, 1.3)
			if s == null:
				continue
			queue.append(q)
			var ok := true
			for o in out:
				if Vector2(o.x - s.x, o.z - s.z).length() < step:
					ok = false
					break
			if ok and out.size() < count:
				out.append(s)
	return out


## Nearest recently known, still fighting enemy in the trench within 35 m of
## the squad (the clear order ends at the clicked point; he may have pulled
## back along the trench). null when there is none.
func _clear_next():
	var c := center()
	# the clearing team looks and listens down the next bays of the trench
	for u in W.units:
		if u.side != side and u.is_active() and u.vehicle == null and u.global_position.distance_to(c) < 30.0 				and W.grid.in_channel(u.global_position, 1.5):
			known[u] = {"t": W.time, "pos": u.global_position}
	var best = null
	var bd := 35.0
	for e in known.keys():
		if not is_instance_valid(e) or not (e is Soldier) or not e.is_active() or W.time - float(known[e]["t"]) > 25.0:
			continue
		var p: Vector3 = known[e]["pos"]
		if not W.grid.in_channel(p, 1.5):
			continue
		var d := c.distance_to(p)
		if d < bd and d > 4.0:
			bd = d
			best = p
	return best


func issue_order(type: String, pos: Vector3, line_end = null) -> void:
	if leaderless_t > 0.0 and type != "retreat":
		var first := pending_order == null
		pending_order = [type, pos, line_end]
		if side == 0 and first:
			radio("order", Loc.t("командира немає — наказ виконаємо, щойно хтось прийме командування."), "warn")
		return
	clear_ext = 0
	for rm in resup_men.keys():
		if is_instance_valid(rm):
			rm.resup_v = null
	resup_men = {}
	resup_call = null
	if type in ["move", "hold", "retreat", "occupy", "mount"]:
		_reassault_n = 0
	force_bound = type == "bound"
	if type == "bound":
		type = "assault"
		if side == 0:
			radio("order", Loc.t("рухаємось перебіжками: одна група біжить, друга прикриває."), "info")
	follow_v = null
	sup_until = -1.0
	if mounted and vehicle != null and is_instance_valid(vehicle) and vehicle.state != "destroyed":
		if type == "move" or type == "assault" or type == "hold":
			vehicle.order_move(pos)
			return
	if type == "retreat":
		pos = rally
	# an order on a building: move / hold = take it, assault / clear = clear it
	var b = Buildings.at(pos) if side == 0 or type == "occupy" else null
	if b != null and type in ["move", "hold", "occupy"]:
		_occupy(b)
		return
	if b != null and type in ["assault", "clear", "clear_bld"]:
		_clear_building(b)
		return
	if type == "clear":
		var sp = W.grid.snap_to_trench(pos)
		if sp == null:
			type = "assault"
		else:
			pos = sp
	order = type
	order_pos = pos
	if side == 0 and W.blog and (type == "assault" or type == "clear" or type == "retreat"):
		W.blog.order(self, type, pos)
	for m in members:
		m.solo = ""
		m.follow_ahead = null
		m.prefer_trench = false
	if type == "clear":
		var act0 = active_members()
		clear_column(act0, pos)
		return
	var act = active_members()
	if act.is_empty():
		return
	var c = center()
	var dir = pos - c
	dir.y = 0.0
	if dir.length() < 1.0:
		dir = order_dir
	else:
		dir = dir.normalized()
	if line_end != null:
		var ld: Vector3 = (line_end - pos)
		dir = Vector3(ld.z, 0, -ld.x).normalized()
		if dir.dot(pos - c) < 0:
			dir = -dir
	order_dir = dir
	var slots = formation_slots(pos, dir, act.size(), line_end, 4.0) if type == "retreat" else order_slots(pos, dir, act.size(), line_end, 3.6)
	if type == "hold":
		var taken: Array = []
		for i in slots.size():
			# a place in the trench is cover already: he stays where the player put him
			var cp: Vector3 = slots[i] if side == 0 and W.grid.snap_to_trench(slots[i], 0.6) != null else W.grid.find_cover(slots[i], 4.0, nearest_threat(slots[i]), taken)
			slots[i] = cp
			taken.append(cp)
	var right = Vector3(-dir.z, 0, dir.x)
	act.sort_custom(func(a, b): return a.global_position.dot(right) < b.global_position.dot(right))
	slots.sort_custom(func(a, b): return a.dot(right) < b.dot(right))
	for i in act.size():
		var m = act[i]
		m.slot = slots[i]
		m.team = i % 2
		m.can_advance = true
		m.pinned_t = 0.0
		if m.aid_target != null and is_instance_valid(m.aid_target):
			m.aid_target.aid_by = null
		m.aid_target = null
		if type != "assault":
			m.move_to(slots[i], true)
	if type == "assault":
		final_slots = slots
		_start_assault()


# ------------------------------------------------------------------ with vehicles / suppression
## Walk behind a vehicle in two files, using it as cover; the vehicle keeps
## the infantry pace.
func follow_vehicle(v) -> void:
	if v == null or not is_instance_valid(v) or v.state == "destroyed":
		return
	issue_order("hold", center())
	order = "follow_veh"
	follow_v = v
	_follow_t = 0.0
	if side == 0:
		radio("order", Loc.t("рухаємось двома колонами за %s.") % v.vname, "info")


func _update_follow(delta: float) -> void:
	_follow_t -= delta
	if _follow_t > 0.0:
		return
	_follow_t = 0.6
	var v = follow_v
	if v == null or not is_instance_valid(v) or v.state == "destroyed" or v.offmap:
		order = "hold"
		follow_v = null
		return
	var f: Vector3 = v.forward()
	var r := Vector3(-f.z, 0, f.x)
	var back0: float = v.model.rear_z + 2.5
	var act := active_members()
	for i in act.size():
		var m = act[i]
		var col := -1.0 if i % 2 == 0 else 1.0
		var row: int = i / 2
		var p: Vector3 = v.global_position - f * (back0 + row * 2.6) + r * col * 1.4
		p = W.grid.free_point(p)
		m.slot = p
		if m.global_position.distance_to(p) > 1.8 and (not m.moving or m.path.size() == 0 or m.path[m.path.size() - 1].distance_to(p) > 1.5):
			m.move_to(p, v.speed > 2.0)


## Fire at a point for a while (where the enemy is, or may be), staying put.
func order_suppress(p: Vector3) -> void:
	issue_order("hold", center())
	sup_pos = p
	sup_until = W.time + AIConfig.SUPPRESS_T
	if side == 0:
		radio("order", Loc.t("ведемо вогонь на подавлення."), "info")


# ------------------------------------------------------------------ buildings
## Take a building: men go to the window posts that face the enemy (the
## rest wait inside) and fire out of the windows.
func _occupy(b: Dictionary) -> void:
	order = "occupy"
	order_pos = b["center"]
	bld = b
	var act := active_members()
	for m in act:
		if m.post != null:
			m.leave_post()   # a fresh choice for everybody
	var thr := threat_points(b["center"], AIConfig.WIN_THREATS)
	var posts := Buildings.pick_posts(b, act.size(), thr, _look_dir_point(b), occupy_near)
	occupy_near = null
	var inner: Array = b["interior"]
	# the nearest free man to each post, the best posts first
	var free: Array = act.duplicate()
	for w in posts:
		var best = null
		var bd := INF
		for m in free:
			var d: float = m.global_position.distance_to(w.get("in", w["post"]))
			if d < bd:
				bd = d
				best = m
		free.erase(best)
		_send_to_post(best, w)
	var i := 0
	for m in free:
		m.post_pending = null
		m.slot = inner[i % inner.size()]
		i += 1
		m.move_to(m.slot, true)
	_win_review_t = AIConfig.WIN_REVIEW_T
	if side == 0:
		radio("order", Loc.t("займаємо будівлю, %d бійців біля вікон.") % mini(act.size(), posts.size()), "info")


## Clear a building: stack at the nearest door / breach, a grenade inside,
## then in; when nobody of the enemy is left inside — cleared, take it.
func _send_to_post(m, w: Dictionary) -> void:
	m.solo = ""
	m.follow_ahead = null
	m.can_advance = true
	if m.post != null:
		m.leave_post()
	m.post_pending = w
	m.slot = w.get("in", w["post"])
	m.move_to(m.slot, true)


## While holding a building: when the enemy shows up on another side, the men
## at windows that no longer help move to better free ones (a couple at a time).
var _win_review_t := 0.0


func _update_occupy(delta: float) -> void:
	_win_review_t -= delta
	if _win_review_t > 0.0 or bld == null:
		return
	_win_review_t = AIConfig.WIN_REVIEW_T
	var thr := threat_points(bld["center"], AIConfig.WIN_THREATS)
	if thr.is_empty():
		return
	var toward := _look_dir_point(bld)
	var cands: Array = []
	for w in Buildings.free_posts(bld):
		cands.append([Buildings.post_score(w, thr, toward), w])
	if cands.is_empty():
		return
	cands.sort_custom(func(a, b): return a[0] > b[0])
	var worst: Array = []
	for m in active_members():
		if m.post != null and m.supp_level < 3:
			worst.append([Buildings.post_score(m.post, thr, toward), m])
	worst.sort_custom(func(a, b): return a[0] < b[0])
	var moved := 0
	for k in mini(worst.size(), AIConfig.WIN_SWITCH_MAX):
		var m = worst[k][1]
		# the best free post for him, counting the walk there
		var bi := -1
		var bs := -INF
		for i in cands.size():
			var w: Dictionary = cands[i][1]
			var s: float = float(cands[i][0]) - m.global_position.distance_to(w["post"]) * AIConfig.WIN_DIST_COST
			if s > bs:
				bs = s
				bi = i
		if bi < 0 or bs - float(worst[k][0]) < AIConfig.WIN_SWITCH:
			continue
		_send_to_post(m, cands[bi][1])
		cands.remove_at(bi)
		moved += 1
	if moved > 0 and side == 0:
		radio("order", Loc.t("противник з іншого боку — переходимо до інших вікон."), "info")


func _clear_building(b: Dictionary) -> void:
	order = "clear_bld"
	order_pos = b["center"]
	bld = b
	bld_phase = 0
	bld_t = 0.0
	bld_quiet = 0.0
	bld_entry = Buildings.entry(b, center())
	if bld_entry.is_empty():
		bld_entry = {"out": b["center"], "in": b["center"]}
	if side == 0 and W.blog:
		W.blog.order(self, "clear", b["center"])
	var act := active_members()
	var out: Vector3 = bld_entry["out"]
	var inn: Vector3 = bld_entry["in"]
	var side_v := (out - inn)
	side_v.y = 0.0
	var perp := Vector3(-side_v.z, 0, side_v.x).normalized()
	for i in act.size():
		var m = act[i]
		m.solo = ""
		m.follow_ahead = null
		m.post_pending = null
		m.can_advance = true
		# a stack beside the door, out of the line of the doorway
		m.slot = W.grid.ground(out + perp * (1.2 + i * 0.9) + side_v.normalized() * 0.5)
		m.move_to(m.slot, true)
	if side == 0:
		radio("order", Loc.t("зачищаємо будівлю, збираємось біля %s.") % (Loc.t("пролому") if bld_entry.get("breach", false) else Loc.t("входу")), "info")


func _update_clear_bld(delta: float) -> void:
	bld_t += delta
	var act := active_members()
	if act.is_empty() or bld == null:
		order = "hold"
		return
	var inside := Buildings.men_inside(bld, 1 - side)
	match bld_phase:
		0:
			var ready := 0
			for m in act:
				if not m.moving and m.global_position.distance_to(m.slot) < 3.0:
					ready += 1
			if ready * 2 >= act.size() or bld_t > AIConfig.BLD_STACK_T:
				bld_phase = 1
				bld_t = 0.0
				# the man nearest the door throws a grenade inside if he has one
				var best = null
				var bd := INF
				for m in act:
					var d: float = m.global_position.distance_to(bld_entry["out"])
					if d < bd and m.grenades > 0:
						bd = d
						best = m
				if best != null:
					best.grenades -= 1
					best.nades_used += 1
					W.combat.throw_grenade(best, bld["center"])
					if side == 0:
						radio("order", Loc.t("граната в будівлю!"), "info")
		1:
			if bld_t > AIConfig.BLD_NADE_WAIT:
				bld_phase = 2
				bld_t = 0.0
				var points: Array = (bld["interior"] as Array).duplicate()
				for w in bld["windows"]:
					points.append(w.get("in", w["post"]))
				for i in act.size():
					var m = act[i]
					m.slot = points[i % points.size()]
					m.path = W.grid.find_path_inf(m.global_position, bld_entry["in"]) + PackedVector3Array([m.slot])
					m.path_i = 0
					m.moving = true
					m.run = true
		2, 3:
			bld_phase = 3
			bld_quiet = bld_quiet + delta if inside.is_empty() else 0.0
			if bld_quiet >= AIConfig.BLD_CLEAR_T:
				if side == 0:
					radio("order", Loc.t("будівлю зачищено."), "good")
					if W.blog:
						W.blog.add("order", Loc.t("%s: будівлю зачищено") % short, bld["center"])
				_occupy(bld)


## Trench clearing: column along the trench, point man first, each man
## keeps his distance from the one in front; corners are handled by the
## soldiers themselves (grenade / slicing the pie).
static func clear_column(list: Array, pos: Vector3) -> void:
	if list.is_empty():
		return
	var g = W.grid
	var entry_id: int = g.trench_net.nearest_far(list[0].global_position, 150.0)
	var entry: Vector3 = g.trench_net.pts[entry_id] if entry_id >= 0 else pos
	list.sort_custom(func(a, b): return a.global_position.distance_to(entry) < b.global_position.distance_to(entry))
	var route: PackedVector3Array = g.find_path_inf(list[0].global_position, pos, true)
	for i in list.size():
		var m = list[i]
		m.prefer_trench = true
		m.follow_ahead = list[i - 1] if i > 0 else null
		m.can_advance = true
		m.pinned_t = 0.0
		var dest: Vector3 = pos
		var back := AIConfig.CLEAR_SPACING * i
		var k := route.size() - 1
		while k > 0 and back > 0.0:
			var seg: float = route[k].distance_to(route[k - 1])
			if seg >= back:
				dest = route[k].lerp(route[k - 1], back / seg)
				back = 0.0
			else:
				back -= seg
				dest = route[k - 1]
			k -= 1
		m.slot = dest
		m.move_to(dest, true)


func _start_assault() -> void:
	# an assault means leaving the building: the men come off the windows
	# (otherwise a first bound that ends inside the same building keeps them
	# at their posts, and the bound never starts)
	for m in active_members():
		if m.post != null:
			m.leave_post()
		m.post_pending = null
	assault_start_n = active_count()
	assault_pause_t = 0.0
	assault_path = W.grid.find_path(center(), order_pos, false)
	assault_path.insert(0, center())
	assault_len = 0.0
	for i in range(1, assault_path.size()):
		assault_len += assault_path[i - 1].distance_to(assault_path[i])
	assault_progress = 0.0
	bound_team = 0
	bound_t = 0.0
	contact_mode = threat_level() > 0
	if contact_mode:
		_next_bound()
	else:
		_advance_all()


func _point_on_path(dist: float) -> Vector3:
	var acc = 0.0
	for i in range(1, assault_path.size()):
		var seg = assault_path[i - 1].distance_to(assault_path[i])
		if acc + seg >= dist:
			return assault_path[i - 1].lerp(assault_path[i], (dist - acc) / maxf(seg, 0.001))
		acc += seg
	return assault_path[assault_path.size() - 1] if assault_path.size() > 0 else order_pos


func _advance_all() -> void:
	var act = active_members()
	for i in act.size():
		var m = act[i]
		m.can_advance = true
		m.slot = final_slots[i % final_slots.size()] if final_slots.size() > 0 else order_pos
		m.move_to(m.slot, true)


## Average suppression level of the active members.
func avg_level() -> float:
	var n := 0
	var s := 0.0
	for m in active_members():
		s += m.supp_level
		n += 1
	return s / maxf(n, 1)


func _next_bound() -> void:
	var step: float = AIConfig.ASSAULT_BOUND_UNDER_FIRE if avg_level() >= 1.5 else AIConfig.ASSAULT_BOUND
	assault_progress = minf(assault_progress + step, assault_len)
	var p = _point_on_path(assault_progress)
	var act = active_members()
	var team_members: Array = []
	var pinned := 0
	for m in act:
		if m.team == bound_team:
			team_members.append(m)
			m.can_advance = true
			if m.supp_level >= 2:
				pinned += 1
		else:
			m.can_advance = false
			if m.moving:
				m.stop()
	# most of the bounding team is pinned down: the bound waits, the rest keep
	# firing; the squad does not drive pinned men into the open
	if team_members.size() > 0 and pinned * 2 >= team_members.size():
		assault_progress = maxf(0.0, assault_progress - 14.0)
		bound_t = 0.0
		if side == 0 and W.time - _pinned_msg_t > 25.0:
			_pinned_msg_t = W.time
			radio("suppressed", Loc.t("притиснуті вогнем, перебіжку зупинено"), "warn")
		return
	var near_end = assault_progress >= assault_len - 1.0
	var slots = formation_slots(p, order_dir, team_members.size(), null, 4.5)
	for i in team_members.size():
		var m = team_members[i]
		var sp: Vector3 = slots[i]
		if near_end and final_slots.size() > 0:
			sp = final_slots[act.find(m) % final_slots.size()]
		else:
			sp = W.grid.find_cover(sp, 4.0, nearest_threat(sp), occupied(m))
		m.slot = sp
		if m.supp_level >= 2 and randf() > float(AIConfig.LEVEL_MOVE[m.supp_level]) * m.discipline:
			continue   # this one stays down; the AI moves him when he recovers
		m.move_to(sp, true)
	bound_t = 0.0


## Losses change the pace: a sharp loss stops the squad to dig in for a while,
## losing half the men calls the assault off until the commander decides.
func _assault_state(delta: float) -> bool:
	var down := 0
	for m in members:
		if m.health >= Soldier.H.INCAP:
			down += 1
	while _down_seen < down:
		_down_seen += 1
		loss_times.append(W.time)
	var recent := 0
	for t in loss_times:
		if W.time - float(t) < AIConfig.ASSAULT_LOSS_WINDOW:
			recent += 1
	var start: int = maxi(assault_start_n, 1)
	if active_count() <= int(floor(start * AIConfig.ASSAULT_ABORT_LEFT)):
		if side == 0:
			radio("casualty", Loc.t("втрати понад половину складу — штурм припинено, закріплюємось. Потрібне рішення командира."), "alert")
			if W.blog:
				W.blog.add("loss", Loc.t("%s: штурм припинено через втрати") % short, center())
		issue_order("hold", center())
		return false
	if assault_pause_t > 0.0:
		assault_pause_t -= delta
		if assault_pause_t <= 0.0 and avg_level() < 2.0:
			if side == 0:
				radio("order", Loc.t("продовжуємо штурм."), "info")
			bound_t = 0.0
			_next_bound()
		elif assault_pause_t <= 0.0:
			assault_pause_t = 6.0   # still pinned: wait a little more
		return false
	if recent >= maxi(2, int(ceil(start * AIConfig.ASSAULT_PAUSE_LOSSES))) and loss_times.size() > 0 and W.time - float(loss_times[loss_times.size() - 1]) < 2.0:
		assault_pause_t = AIConfig.ASSAULT_PAUSE_TIME
		for m in active_members():
			m.can_advance = false
			if m.moving and not m.in_trench():
				m.stop()
		if side == 0:
			radio("casualty", Loc.t("втрати (%d) — зупиняємось, займаємо укриття.") % recent, "warn")
		return false
	return true


func _update_assault(delta: float) -> void:
	if not _assault_state(delta):
		return
	bound_t += delta
	var threat = threat_level() > 0 or force_bound
	if threat and not contact_mode:
		contact_mode = true
		# project progress onto the path from the squad centre
		var c = center()
		var best = 0.0
		var bd = INF
		var k = 0.0
		while k <= assault_len:
			var d = _point_on_path(k).distance_to(c)
			if d < bd:
				bd = d
				best = k
			k += 4.0
		assault_progress = best
		_next_bound()
		if side == 0:
			radio("contact", contact_report(), "warn")
			if W.blog:
				W.blog.add("contact", Loc.t("%s: контакт, перебіжки") % short, center())
		return
	if not threat and contact_mode and bound_t > 6.0:
		contact_mode = false
		_advance_all()
		return
	if contact_mode:
		var moving_team = false
		for m in active_members():
			if m.team == bound_team and m.moving:
				moving_team = true
		if (not moving_team and bound_t > 3.5) or bound_t > 16.0:
			if assault_progress >= assault_len - 1.0:
				_finish_assault()
				return
			bound_team = 1 - bound_team
			_next_bound()
	else:
		if _all_arrived(3.0):
			_finish_assault()


func _finish_assault() -> void:
	# a known enemy still alive at the objective (a man ducking in the trench
	# who stopped shooting): the position is not taken yet — clear the trench,
	# or assault him in the open (twice at most, no endless loop)
	var left = null
	var lp := Vector3.ZERO
	var bd := 15.0
	for e in known.keys():
		if not W.is_alive_target(e) or not (e is Soldier) or not e.is_active():
			continue
		var kp: Vector3 = known[e]["pos"]
		var d := kp.distance_to(order_pos)
		if d < bd:
			bd = d
			left = e
			lp = kp
	if left != null and _reassault_n < 2:
		_reassault_n += 1
		if side == 0:
			radio("contact", Loc.t("противник ще на позиції — продовжуємо."), "warn")
		if W.grid.in_channel(lp, 1.2):
			issue_order("clear", lp)
		else:
			issue_order("assault", lp)
		return
	_reassault_n = 0
	order = "hold"
	for m in active_members():
		m.can_advance = true
	if side == 0:
		radio("order", Loc.t("рубіж зайнято."), "info")


func set_defend(slots: Array, alert: bool) -> void:
	defend_slots = slots
	order = "defend" if alert else "idle"
	var i = 0
	for m in members:
		if not m.is_active():
			continue
		var sp: Vector2 = slots[i % slots.size()]
		m.slot = W.grid.ground(Vector3(sp.x, 0, sp.y))
		i += 1
		if alert and m.bunker == null and not m.arrived(2.0):
			m.move_to(m.slot, true)


# ------------------------------------------------------------------ mount
func order_mount() -> void:
	if vehicle == null or not is_instance_valid(vehicle) or vehicle.state == "destroyed":
		return
	order = "mount"
	for m in active_members():
		m.slot = vehicle.rear_point()
		m.move_to(m.slot, true)
	vehicle.stop()


func _update_mount() -> void:
	if vehicle == null or not is_instance_valid(vehicle) or vehicle.state == "destroyed":
		order = "hold"
		return
	var rp: Vector3 = vehicle.rear_point()
	var all_in = true
	for m in active_members():
		all_in = false
		if m.global_position.distance_to(rp) < 2.6:
			vehicle.board(m)
		elif not m.moving:
			m.slot = rp
			m.move_to(rp, true)
	if all_in and vehicle.passengers.size() > 0:
		mounted = true
		order = "mounted"
		if side == 0:
			radio("regroup", Loc.t("посадку завершено."), "info")


## Individually ordered soldiers boarding the squad vehicle.
func _update_solo_mount() -> void:
	if vehicle == null or not is_instance_valid(vehicle) or vehicle.state == "destroyed":
		return
	var any = false
	var rp: Vector3 = vehicle.rear_point()
	for m in members:
		if m.solo != "mount" or not m.is_active():
			continue
		any = true
		if m.global_position.distance_to(rp) < 2.6:
			vehicle.board(m)
			m.solo = ""
		elif not m.moving:
			m.slot = rp
			m.move_to(rp, true)
	if any and active_count() == 0 and vehicle.passengers.size() > 0:
		mounted = true
		order = "mounted"


func on_dismounted() -> void:
	mounted = false
	order = "hold"
	order_dir = -vehicle.global_basis.z if vehicle != null else order_dir
	if vehicle != null and active_count() > 0:
		var spot: Vector3 = vehicle.rear_point() - vehicle.forward() * 6.0
		issue_order("hold", W.grid.free_point(W.grid.clamp_in(spot, 4.0)))


# ------------------------------------------------------------------ morale & help
func _check_morale_and_help() -> void:
	var lost = 0
	for m in members:
		if m.health >= Soldier.H.INCAP:
			lost += 1
	if not half_lost and members.size() > 0 and lost * 2 >= members.size():
		half_lost = true
		for m in active_members():
			m.morale -= 18.0
		if side == 0:
			radio("casualty", Loc.t("втрати понад 50%! Боєздатність знижена."), "alert")
	if help_cd <= 0.0 and (lost > losses_reported or (avg_suppression() > 55.0 and active_count() > 0)):
		help_cd = 35.0
		losses_reported = lost
		help_time = W.time
		Events.squad_help_requested.emit(self)
		if side == 0 and kind != "medevac" and active_count() > 0:
			if lost > 0:
				radio("casualty", Loc.t("маємо втрати (%d), запитуємо підтримку!") % lost, "alert")
			else:
				radio("fire", Loc.t("під щільним вогнем, запитуємо підтримку!"), "alert")


func throw_smoke() -> bool:
	var tp = nearest_threat(center())
	var dir = order_dir
	if tp != null:
		dir = ((tp as Vector3) - center())
		dir.y = 0.0
		dir = dir.normalized()
	var thrown = 0
	for m in active_members():
		if m.smokes > 0 and m.action == "" and thrown < 2:
			m.smokes -= 1
			var p: Vector3 = m.global_position + dir * randf_range(10.0, 15.0) + Vector3(randf_range(-3, 3), 0, randf_range(-3, 3))
			m.start_action("smoke", 1.1, p)
			thrown += 1
	return thrown > 0
