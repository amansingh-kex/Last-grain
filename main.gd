extends Node3D

const N := 96
const CELL := 0.5
const TOTAL_KG := 10000.0
const REPOSE := 0.7

var h := PackedFloat32Array()
var indices := PackedInt32Array()
var density := 1.0
var remaining_kg := TOTAL_KG
var mesh := ArrayMesh.new()
var cam: Camera3D
var ppos := Vector3(0, 0, 20)
var yaw := 0.0
var pitch := -0.25
var vy := 0.0
var on_ground := true
var cash := 0.0
var carried := 0.0
var capacity := 0.5
var dig_rate := 0.5
var price := 1.0
var sens := 1.0
var dirty := false
var rebuild_timer := 0.0
var dig_held := false
var move_vec := Vector2.ZERO
var joy_origin := Vector2.ZERO
var touches := {}
var deposit_pos := Vector3(5, 0, 20)
var shop_pos := Vector3(-5, 0, 20)
var ring: MeshInstance3D
var sand_fx: CPUParticles3D
var hud: Label
var msg: Label
var msg_time := 0.0
var int_btn: ColorRect
var int_lbl: Label
var dig_btn: ColorRect
var jump_btn: ColorRect
var shop_panel: PanelContainer
var shop_open := false
var near := ""
var done := false
var items := [
	{"name": "Small Bag", "cost": 8, "cap": 5.0, "rate": 0.0},
	{"name": "Garden Trowel", "cost": 15, "cap": 0.0, "rate": 1.0},
	{"name": "Sand Sack", "cost": 35, "cap": 15.0, "rate": 0.0},
	{"name": "Shovel", "cost": 150, "cap": 0.0, "rate": 2.5},
	{"name": "Big Bag", "cost": 150, "cap": 75.0, "rate": 0.0},
]
var owned := {}

func _ready() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.glow_enabled = true
	env.fog_enabled = true
	env.fog_light_color = Color(0.85, 0.75, 0.6)
	env.fog_density = 0.004
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, -30, 0)
	sun.shadow_enabled = true
	sun.light_color = Color(1.0, 0.93, 0.8)
	add_child(sun)
	generate_terrain()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.9
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	add_child(mi)
	rebuild_mesh()
	make_box(deposit_pos, Vector3(2.5, 2.5, 2.5), Color(1.0, 0.8, 0.1))
	make_box(shop_pos, Vector3(2.5, 2.5, 2.5), Color(0.15, 0.4, 0.9))
	cam = Camera3D.new()
	cam.fov = 75
	cam.far = 300
	add_child(cam)
	ring = MeshInstance3D.new()
	var tor := TorusMesh.new()
	tor.inner_radius = 0.9
	tor.outer_radius = 1.0
	ring.mesh = tor
	var rm := StandardMaterial3D.new()
	rm.albedo_color = Color(1.0, 0.5, 0.0)
	rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring.material_override = rm
	add_child(ring)
	sand_fx = CPUParticles3D.new()
	sand_fx.amount = 50
	sand_fx.lifetime = 0.6
	sand_fx.direction = Vector3.UP
	sand_fx.spread = 40.0
	sand_fx.initial_velocity_min = 2.0
	sand_fx.initial_velocity_max = 4.0
	sand_fx.emitting = false
	var sm := SphereMesh.new()
	sm.radius = 0.04
	sm.height = 0.08
	sand_fx.mesh = sm
	var pm := StandardMaterial3D.new()
	pm.albedo_color = Color(0.9, 0.75, 0.45)
	sm.material = pm
	add_child(sand_fx)
	build_hud()

func make_box(pos: Vector3, size: Vector3, col: Color) -> void:
	var m := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = size
	m.mesh = b
	var mt := StandardMaterial3D.new()
	mt.albedo_color = col
	mt.metallic = 0.5
	mt.roughness = 0.4
	m.material_override = mt
	m.position = pos + Vector3(0, size.y / 2.0, 0)
	add_child(m)

func generate_terrain() -> void:
	h.resize(N * N)
	var noise := FastNoiseLite.new()
	noise.frequency = 0.08
	var mounds := [
		Vector3(-8, -4, 5.0), Vector3(6, -8, 6.0), Vector3(0, 0, 7.0),
		Vector3(-4, 8, 4.5), Vector3(10, 4, 4.0), Vector3(-14, -12, 5.0),
	]
	var vol := 0.0
	for z in N:
		for x in N:
			var wx := (x - N / 2) * CELL
			var wz := (z - N / 2) * CELL
			var v := noise.get_noise_2d(wx, wz) * 0.4
			for m in mounds:
				var d2 := (wx - m.x) * (wx - m.x) + (wz - m.y) * (wz - m.y)
				v += 3.0 * exp(-d2 / (m.z * m.z))
			v *= 1.0 - smoothstep(10.0, 14.0, wz)
			v = max(v - 0.2, 0.0)
			h[z * N + x] = v
			vol += v * CELL * CELL
	density = TOTAL_KG / vol

func height_at(wx: float, wz: float) -> float:
	var gx := wx / CELL + N / 2.0
	var gz := wz / CELL + N / 2.0
	var x0 := clampi(int(floor(gx)), 0, N - 2)
	var z0 := clampi(int(floor(gz)), 0, N - 2)
	var fx := clampf(gx - x0, 0.0, 1.0)
	var fz := clampf(gz - z0, 0.0, 1.0)
	var a := lerpf(h[z0 * N + x0], h[z0 * N + x0 + 1], fx)
	var b := lerpf(h[(z0 + 1) * N + x0], h[(z0 + 1) * N + x0 + 1], fx)
	return lerpf(a, b, fz)

func rebuild_mesh() -> void:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	verts.resize(N * N)
	norms.resize(N * N)
	cols.resize(N * N)
	for z in N:
		for x in N:
			var i := z * N + x
			var hh := h[i]
			verts[i] = Vector3((x - N / 2) * CELL, hh, (z - N / 2) * CELL)
			var hl := h[z * N + maxi(x - 1, 0)]
			var hr := h[z * N + mini(x + 1, N - 1)]
			var hu := h[maxi(z - 1, 0) * N + x]
			var hd := h[mini(z + 1, N - 1) * N + x]
			norms[i] = Vector3(-(hr - hl), 2.0 * CELL, -(hd - hu)).normalized()
			if hh < 0.03:
				cols[i] = Color(0.2, 0.2, 0.22)
			else:
				cols[i] = Color(0.55, 0.4, 0.22).lerp(Color(0.92, 0.77, 0.47), clampf(hh / 1.5, 0.0, 1.0))
	if indices.is_empty():
		for z in N - 1:
			for x in N - 1:
				var a := z * N + x
				indices.append_array([a, a + 1, a + N, a + 1, a + N + 1, a + N])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = indices
	mesh.clear_surfaces()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

func _process(delta: float) -> void:
	if shop_open:
		return
	var fwd := Vector3(-sin(yaw), 0, -cos(yaw))
	var right := Vector3(cos(yaw), 0, -sin(yaw))
	var mv := right * move_vec.x + fwd * -move_vec.y
	ppos.x = clampf(ppos.x + mv.x * 4.0 * delta, -23.0, 23.0)
	ppos.z = clampf(ppos.z + mv.z * 4.0 * delta, -23.0, 23.0)
	var ground := height_at(ppos.x, ppos.z)
	vy -= 20.0 * delta
	ppos.y += vy * delta
	if ppos.y <= ground:
		ppos.y = ground
		vy = 0.0
		on_ground = true
	else:
		on_ground = false
	cam.position = ppos + Vector3(0, 1.6, 0)
	cam.rotation = Vector3(pitch, yaw, 0)
	sand_fx.emitting = false
	hit_ok = false
	var hit := raycast()
	ring.visible = hit_ok
	if hit_ok:
		ring.position = hit + Vector3(0, 0.05, 0)
		if dig_held:
			dig(hit, delta)
	if dirty:
		rebuild_timer += delta
		if rebuild_timer > 0.05:
			rebuild_timer = 0.0
			dirty = false
			rebuild_mesh()
	scan_timer += delta
	if scan_timer > 1.0:
		scan_timer = 0.0
		scan_done()
	update_near()
	update_hud(delta)

var hit_ok := false
var scan_timer := 0.0
var next_ms := [5.0, 25.0, 50.0, 75.0]

func raycast() -> Vector3:
	var o := cam.global_position
	var d := -cam.global_transform.basis.z
	var t := 0.3
	while t < 9.0:
		var p := o + d * t
		if absf(p.x) < 23.5 and absf(p.z) < 23.5 and p.y <= height_at(p.x, p.z):
			hit_ok = true
			return p
		t += 0.12
	return Vector3.ZERO

func dig(p: Vector3, delta: float) -> void:
	var want := minf(dig_rate * delta, capacity - carried)
	want = minf(want, remaining_kg)
	if want <= 0.0:
		return
	var radius := 1.0
	var cx := p.x / CELL + N / 2.0
	var cz := p.z / CELL + N / 2.0
	var rc := int(ceil(radius / CELL))
	var cells := []
	var sumw := 0.0
	for z in range(int(cz) - rc, int(cz) + rc + 1):
		for x in range(int(cx) - rc, int(cx) + rc + 1):
			if x < 0 or z < 0 or x >= N or z >= N:
				continue
			var d := Vector2(x - cx, z - cz).length() * CELL
			if d > radius:
				continue
			if h[z * N + x] <= 0.0:
				continue
			var w := 1.0 - d / radius + 0.05
			cells.append([z * N + x, w])
			sumw += w
	if sumw <= 0.0:
		return
	var vol := want / density
	var removed := 0.0
	for c in cells:
		var i: int = c[0]
		var dh: float = vol * c[1] / (sumw * CELL * CELL)
		if h[i] - dh < 0.01:
			dh = h[i]
		h[i] = maxf(h[i] - dh, 0.0)
		removed += dh * CELL * CELL
	var kg := removed * density
	if kg <= 0.0:
		return
	carried = minf(carried + kg, capacity)
	remaining_kg = maxf(remaining_kg - kg, 0.0)
	for k in 2:
		for z in range(clampi(int(cz) - rc - 2, 0, N - 2), clampi(int(cz) + rc + 3, 0, N - 1)):
			for x in range(clampi(int(cx) - rc - 2, 0, N - 2), clampi(int(cx) + rc + 3, 0, N - 1)):
				var i := z * N + x
				for j in [i + 1, i + N]:
					var diff: float = h[i] - h[j]
					var mx := REPOSE * CELL
					if absf(diff) > mx:
						var mvv := (absf(diff) - mx) * 0.25
						if diff > 0.0:
							h[i] -= mvv
							h[j] += mvv
						else:
							h[i] += mvv
							h[j] -= mvv
	sand_fx.global_position = p
	sand_fx.emitting = true
	dirty = true

func scan_done() -> void:
	if done:
		return
	var left := 0
	for v in h:
		if v > 0.01:
			left += 1
	if left == 0:
		done = true
		remaining_kg = 0.0
		cash += 500.0
		show_msg("100% CLEARED! Bonus $500", 6.0)

func show_msg(t: String, secs: float) -> void:
	msg.text = t
	msg_time = secs

func update_near() -> void:
	near = ""
	if ppos.distance_to(deposit_pos) < 4.5:
		near = "sell"
	elif ppos.distance_to(shop_pos) < 4.5:
		near = "shop"
	int_btn.visible = near != ""
	int_lbl.text = "SELL SAND" if near == "sell" else "OPEN SHOP"

func do_interact() -> void:
	if near == "sell":
		if carried > 0.0:
			var earn := carried * price
			cash += earn
			carried = 0.0
			show_msg("SOLD! +$%.2f" % earn, 2.5)
		else:
			show_msg("Nothing to sell", 2.0)
	elif near == "shop":
		open_shop()

func update_hud(delta: float) -> void:
	var pct := (1.0 - remaining_kg / TOTAL_KG) * 100.0
	if done:
		pct = 100.0
	for m in next_ms.duplicate():
		if pct >= m:
			next_ms.erase(m)
			show_msg("%d%% CLEARED!" % int(m), 4.0)
	hud.text = "$%.2f    %.2f / %.2f kg    %.2f%% cleared    dig %.1f kg/s" % [cash, carried, capacity, pct, dig_rate]
	msg_time -= delta
	if msg_time <= 0.0:
		if carried >= capacity - 0.001:
			msg.text = "BAG FULL - Go sell at the Sand Deposit! (%d m)" % int(ppos.distance_to(deposit_pos))
		else:
			msg.text = ""

func make_btn(layer: CanvasLayer, r: Rect2, text: String, col: Color) -> ColorRect:
	var b := ColorRect.new()
	b.position = r.position
	b.size = r.size
	b.color = col
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var l := Label.new()
	l.text = text
	l.set_anchors_preset(Control.PRESET_FULL_RECT)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 28)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(l)
	layer.add_child(b)
	return b

func build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var s := get_viewport().get_visible_rect().size
	hud = Label.new()
	hud.position = Vector2(20, 10)
	hud.add_theme_font_size_override("font_size", 26)
	layer.add_child(hud)
	msg = Label.new()
	msg.position = Vector2(0, 70)
	msg.size = Vector2(s.x, 50)
	msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	msg.add_theme_font_size_override("font_size", 32)
	layer.add_child(msg)
	dig_btn = make_btn(layer, Rect2(s.x - 230, s.y - 230, 180, 180), "DIG", Color(1.0, 0.5, 0.0, 0.7))
	jump_btn = make_btn(layer, Rect2(s.x - 380, s.y - 150, 110, 110), "JUMP", Color(0.3, 0.3, 0.3, 0.7))
	int_btn = make_btn(layer, Rect2(s.x - 330, s.y - 340, 280, 80), "", Color(0.1, 0.4, 0.9, 0.8))
	int_lbl = int_btn.get_child(0)
	int_btn.visible = false
	shop_panel = PanelContainer.new()
	shop_panel.position = Vector2(s.x / 2.0 - 280, 30)
	shop_panel.custom_minimum_size = Vector2(560, 0)
	shop_panel.visible = false
	var vb := VBoxContainer.new()
	shop_panel.add_child(vb)
	for it in items:
		var b := Button.new()
		b.custom_minimum_size = Vector2(0, 70)
		b.add_theme_font_size_override("font_size", 26)
		b.pressed.connect(buy.bind(it))
		vb.add_child(b)
		it["btn"] = b
	var cb := Button.new()
	cb.text = "CLOSE"
	cb.custom_minimum_size = Vector2(0, 70)
	cb.add_theme_font_size_override("font_size", 26)
	cb.pressed.connect(close_shop)
	vb.add_child(cb)
	layer.add_child(shop_panel)

func refresh_shop() -> void:
	for it in items:
		var b: Button = it["btn"]
		if owned.has(it["name"]):
			b.text = "%s - OWNED" % it["name"]
			b.disabled = true
		else:
			b.text = "%s - $%d" % [it["name"], it["cost"]]
			b.disabled = cash < it["cost"]

func open_shop() -> void:
	shop_open = true
	dig_held = false
	move_vec = Vector2.ZERO
	touches.clear()
	shop_panel.visible = true
	refresh_shop()

func close_shop() -> void:
	shop_open = false
	shop_panel.visible = false

func buy(it: Dictionary) -> void:
	if owned.has(it["name"]) or cash < it["cost"]:
		return
	cash -= it["cost"]
	owned[it["name"]] = true
	if it["cap"] > 0.0:
		capacity = maxf(capacity, it["cap"])
	if it["rate"] > 0.0:
		dig_rate = maxf(dig_rate, it["rate"])
	refresh_shop()

func _input(e: InputEvent) -> void:
	if shop_open:
		return
	var s := get_viewport().get_visible_rect().size
	if e is InputEventScreenTouch:
		if e.pressed:
			var p: Vector2 = e.position
			if dig_btn.get_global_rect().has_point(p):
				touches[e.index] = "dig"
				dig_held = true
			elif jump_btn.get_global_rect().has_point(p):
				touches[e.index] = "jump"
				if on_ground:
					vy = 7.0
			elif int_btn.visible and int_btn.get_global_rect().has_point(p):
				touches[e.index] = "int"
				do_interact()
			elif p.x < s.x * 0.45:
				touches[e.index] = "move"
				joy_origin = p
				move_vec = Vector2.ZERO
			else:
				touches[e.index] = "look"
		else:
			var role: String = touches.get(e.index, "")
			if role == "dig":
				dig_held = false
			if role == "move":
				move_vec = Vector2.ZERO
			touches.erase(e.index)
	elif e is InputEventScreenDrag:
		var role2: String = touches.get(e.index, "")
		if role2 == "move":
			move_vec = ((e.position - joy_origin) / 90.0).limit_length(1.0)
		elif role2 == "look":
			yaw -= e.relative.x * 0.004 * sens
			pitch = clampf(pitch - e.relative.y * 0.004 * sens, -1.4, 1.4)
