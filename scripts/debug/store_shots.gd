class_name StoreShots
extends Node
## Pictures for the store page (`-- --map=X --balance=smart --storeshots=<dir>`,
## windowed). The balance bot plays; the camera goes where the fight is.

const TIMES := {"urban": [300.0, 380.0, 450.0, 520.0, 600.0, 680.0], "": [60.0, 120.0, 170.0, 220.0, 270.0, 330.0]}

var dir := ""
var k := 0
var busy := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = 100   # after the EW overlay
	DirAccess.make_dir_recursive_absolute(dir)
	Events.mission_ended.connect(func(_r): get_tree().quit())


func _process(_d: float) -> void:
	if not W.running():
		return
	if W.ew:
		W.ew.immune = true
	# no jamming noise over the picture
	if W.ui.overlay and W.ui.overlay.material:
		W.ui.overlay.material.set_shader_parameter("jam", 0.0)
	var times: Array = TIMES.get(W.mission.def.id, TIMES[""])
	if not busy:
		Engine.time_scale = 4.0
	if k >= times.size():
		get_tree().quit()
	elif not busy and W.time >= times[k]:
		busy = true
		await _take()
		k += 1
		busy = false


## The squad with most fire on it, and the enemy it knows nearest.
func _take() -> void:
	var best = null
	for sq in W.mission.friendly_squads:
		if sq.mounted or sq.active_count() < 2:
			continue
		if best == null or sq.avg_suppression() + sq.threat_level() * 20.0 > best.avg_suppression() + best.threat_level() * 20.0:
			best = sq
	if best == null:
		return
	W.command.select_object(best)
	var c: Vector3 = best.center()
	var thr = best.nearest_threat(c)
	var look: Vector3 = c.lerp(thr, clampf(14.0 / maxf(c.distance_to(thr), 1.0), 0.0, 0.4)) if thr != null else c
	var to: Vector3 = (thr - c) if thr != null else Vector3(0, 0, -1)
	var yaw := atan2(-to.x, -to.z)
	var views := [[30.0, 30.0], [45.0, 36.0], [68.0, 42.0]]
	Engine.time_scale = 1.0
	for i in views.size():
		W.cam.follow = null
		W.cam.zoom = 1.0
		W.cam.zoom_t = 1.0
		W.cam.teleport_view(look, views[i][0], views[i][1], yaw + 0.35 * (i - 1))
		for f in 25:
			await get_tree().process_frame
		_save("%s_%03d_%d" % [W.mission.def.id, int(W.time), i])


func _save(n: String) -> void:
	get_viewport().get_texture().get_image().save_png(dir.path_join(n + ".png"))
