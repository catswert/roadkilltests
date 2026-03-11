@tool
extends Node3D

# These child nodes hold the generated level geometry and simple dressing.
@onready var terrain_mesh_instance: MeshInstance3D = $Terrain
@onready var terrain_collision_shape: CollisionShape3D = $TerrainBody/CollisionShape3D
@onready var road_mesh_instance: MeshInstance3D = $Road
@onready var tree_trunks_mesh_instance: MultiMeshInstance3D = $TreeTrunks
@onready var tree_canopies_mesh_instance: MultiMeshInstance3D = $TreeCanopies
@onready var grass_mesh_instance: MultiMeshInstance3D = $Grass

@export var terrain_material: Material
@export var road_material: Material
@export var trunk_material: Material
@export var canopy_material: Material
@export var grass_material: Material

@export_range(160, 260, 1) var grid_x: int = 220
@export_range(160, 260, 1) var grid_z: int = 220
@export_range(2.0, 8.0, 0.1) var cell_size: float = 4.0
@export_range(8.0, 20.0, 0.1) var road_width: float = 11.0
@export_range(12.0, 32.0, 0.1) var road_shoulder: float = 22.0
@export_range(0.0, 3.0, 0.05) var road_raise: float = 0.06

const LOGICAL_GRID_SIZE := 64
const MAP_WORLD_SIZE := 840.0

const BIG_LAKE_GRID := Vector2(18.0, 24.5)
const SMALL_LAKE_GRID := Vector2(43.2, 52.0)
const BIG_LAKE_RADIUS_CELLS := 6.2
const SMALL_LAKE_RADIUS_CELLS := 3.5

const VALLEY_START_GRID := Vector2(54.0, 21.0)
const VALLEY_END_GRID := Vector2(54.2, 44.6)

const TREE_SCALE_OPTIONS := [
	Vector3(0.9, 1.0, 0.9),
	Vector3(1.1, 1.3, 1.1),
	Vector3(0.8, 0.85, 0.8),
	Vector3(1.25, 1.5, 1.25),
]

var _regenerate_flag := false
@export var regenerate: bool:
	get:
		return _regenerate_flag
	set(value):
		_regenerate_flag = false
		if value:
			call_deferred("generate_world")

var _road_curve := PackedVector3Array()
var _tree_positions: Array[Vector3] = []
var _grass_positions: Array[Transform3D] = []


func _ready() -> void:
	if terrain_material == null:
		terrain_material = _build_terrain_material()
	if road_material == null:
		road_material = _build_road_material()
	if trunk_material == null:
		trunk_material = _build_trunk_material()
	if canopy_material == null:
		canopy_material = _build_canopy_material()
	if grass_material == null:
		grass_material = _build_grass_material()

	generate_world()


func generate_world() -> void:
	_road_curve = _build_road_curve()
	_tree_positions = _build_tree_layout()
	_grass_positions = _build_grass_layout()
	_build_terrain_mesh()
	_build_road_mesh()
	_build_tree_meshes()
	_build_grass_meshes()
	if Engine.is_editor_hint():
		_build_collision()
	else:
		call_deferred("_refresh_runtime_collision_and_player")
	_apply_materials()


func _build_road_curve() -> PackedVector3Array:
	var logical_controls := _authored_route_grid_controls()
	if logical_controls.size() < 2:
		push_error("Road generation failed; using a minimal fallback line.")
		return PackedVector3Array([
			Vector3(-380.0, 8.0, -60.0),
			Vector3(320.0, 12.0, -60.0),
		])

	if _polyline_self_intersects(logical_controls):
		push_error("Authored road controls intersect. Adjust the route controls before continuing.")

	var world_controls: Array[Vector2] = []
	for point in logical_controls:
		world_controls.append(_grid_to_world(point.x, point.y))

	var densified := _densify_polyline(world_controls, 7.0)
	var smoothed := _relax_polyline(densified, 2, 0.22)
	var planar_points := smoothed if not _polyline_self_intersects(smoothed) else densified
	if _polyline_self_intersects(planar_points):
		push_error("Road smoothing still intersected. Check authored phases.")

	var raw_heights: Array[float] = []
	for point in planar_points:
		raw_heights.append(_get_landform_height(point.x, point.y))

	var height_samples := _smooth_scalars(raw_heights, 7)
	var road_points := PackedVector3Array()
	for index in range(planar_points.size()):
		var point := planar_points[index]
		road_points.append(Vector3(point.x, height_samples[index], point.y))

	return road_points


func _authored_route_grid_controls() -> Array[Vector2]:
	var controls: Array[Vector2] = []
	_append_route_phase(controls, _phase_outer_traverse_to_high_ground())
	_append_route_phase(controls, _phase_lower_left_complex())
	_append_route_phase(controls, _phase_climb_to_big_lake())
	_append_route_phase(controls, _phase_end_hook())
	_append_route_phase(controls, _phase_valley_entry())
	return _clean_duplicate_points(controls)


func _phase_outer_traverse_to_high_ground() -> Array[Vector2]:
	# Start low on the left, traverse the upper ridge, then descend into the lower-right high ground.
	return [
		Vector2(4.0, 16.0),
		Vector2(4.0, 12.0),
		Vector2(5.0, 8.3),
		Vector2(8.2, 5.6),
		Vector2(13.6, 4.3),
		Vector2(21.4, 3.7),
		Vector2(30.6, 3.4),
		Vector2(40.2, 3.4),
		Vector2(49.0, 3.8),
		Vector2(55.0, 5.7),
		Vector2(59.1, 9.2),
		Vector2(61.2, 14.3),
		Vector2(62.0, 20.2),
		Vector2(61.4, 27.2),
		Vector2(60.0, 34.5),
		Vector2(57.8, 41.1),
		Vector2(54.6, 46.4),
		Vector2(50.4, 50.3),
		Vector2(45.8, 53.7),
		Vector2(42.5, 56.6),
		Vector2(42.4, 59.0),
		Vector2(46.2, 60.4),
		Vector2(51.2, 60.0),
		Vector2(55.8, 58.5),
	]


func _phase_lower_left_complex() -> Array[Vector2]:
	# The lower-left section is a long drivable detour with a soft inner loop instead of a tight knot.
	return [
		Vector2(52.2, 60.5),
		Vector2(46.4, 62.2),
		Vector2(39.1, 63.0),
		Vector2(30.9, 63.1),
		Vector2(22.1, 62.8),
		Vector2(13.9, 61.7),
		Vector2(8.2, 59.0),
		Vector2(5.3, 54.4),
		Vector2(5.0, 49.5),
		Vector2(6.0, 45.5),
		Vector2(9.2, 43.0),
		Vector2(13.8, 42.6),
		Vector2(18.4, 43.2),
		Vector2(22.5, 45.0),
		Vector2(23.0, 48.8),
		Vector2(21.6, 52.6),
		Vector2(19.1, 55.8),
		Vector2(16.6, 58.0),
		Vector2(15.4, 58.8),
		Vector2(18.4, 59.0),
		Vector2(22.8, 58.5),
		Vector2(27.1, 57.1),
		Vector2(29.4, 53.1),
		Vector2(29.6, 49.0),
		Vector2(30.8, 45.0),
		Vector2(34.0, 42.2),
	]


func _phase_climb_to_big_lake() -> Array[Vector2]:
	# This phase climbs back toward the upper-left lake shelf and leaves enough space to keep the route clean.
	return [
		Vector2(29.4, 42.0),
		Vector2(23.8, 41.5),
		Vector2(18.2, 40.2),
		Vector2(13.9, 37.6),
		Vector2(11.2, 33.0),
		Vector2(10.4, 27.4),
		Vector2(10.8, 21.6),
		Vector2(12.8, 16.0),
		Vector2(16.0, 11.6),
		Vector2(20.2, 8.8),
		Vector2(25.0, 8.0),
	]


func _phase_end_hook() -> Array[Vector2]:
	# The final hook mirrors the sketch: a broad inward bend, then a tight upper-right approach to the valley gate.
	return [
		Vector2(29.8, 8.2),
		Vector2(34.0, 9.8),
		Vector2(37.5, 13.4),
		Vector2(39.8, 18.0),
		Vector2(41.0, 22.6),
		Vector2(42.3, 25.5),
		Vector2(44.8, 27.3),
		Vector2(48.2, 27.8),
		Vector2(50.4, 25.8),
		Vector2(51.0, 22.2),
		Vector2(51.0, 18.4),
		Vector2(52.0, 15.4),
		Vector2(54.7, 14.4),
		Vector2(57.7, 15.1),
		Vector2(59.0, 18.0),
		Vector2(59.0, 22.4),
		Vector2(58.4, 26.2),
		Vector2(56.6, 29.2),
		Vector2(54.0, 30.8),
	]


func _phase_valley_entry() -> Array[Vector2]:
	# The last segment turns into the trench so the boss space reads as a gated destination.
	return [
		Vector2(54.3, 34.3),
		Vector2(54.2, 38.2),
		Vector2(54.1, 42.4),
		Vector2(54.0, 46.0),
	]


func _append_route_phase(target: Array[Vector2], phase: Array[Vector2]) -> void:
	for index in range(phase.size()):
		if not target.is_empty() and index == 0 and target[target.size() - 1].distance_to(phase[0]) < 0.001:
			continue
		target.append(phase[index])


func _clean_duplicate_points(points: Array[Vector2]) -> Array[Vector2]:
	var cleaned: Array[Vector2] = []
	for point in points:
		if cleaned.is_empty() or cleaned[cleaned.size() - 1].distance_to(point) > 0.001:
			cleaned.append(point)
	return cleaned


func _densify_polyline(points: Array[Vector2], max_step: float) -> Array[Vector2]:
	var result: Array[Vector2] = []
	if points.is_empty():
		return result

	result.append(points[0])
	for index in range(points.size() - 1):
		var start: Vector2 = points[index]
		var end: Vector2 = points[index + 1]
		var segment_length := start.distance_to(end)
		var subdivisions := maxi(1, int(ceil(segment_length / max_step)))
		for step in range(1, subdivisions + 1):
			var t := float(step) / float(subdivisions)
			result.append(start.lerp(end, t))
	return result


func _relax_polyline(points: Array[Vector2], passes: int, strength: float) -> Array[Vector2]:
	var current := points.duplicate()
	for _pass in range(passes):
		if current.size() < 3:
			return current

		var relaxed: Array[Vector2] = [current[0]]
		for index in range(1, current.size() - 1):
			var averaged: Vector2 = (current[index - 1] + current[index] + current[index + 1]) / 3.0
			relaxed.append(current[index].lerp(averaged, strength))
		relaxed.append(current[current.size() - 1])

		if _polyline_self_intersects(relaxed):
			return current
		current = relaxed

	return current

func _build_tree_layout() -> Array[Vector3]:
	var placements: Array[Vector3] = []
	var lateral_pattern := [-68.0, -58.0, -48.0, -38.0, 38.0, 48.0, 58.0, 68.0]

	for index in range(8, _road_curve.size() - 8, 4):
		var point: Vector3 = _road_curve[index]
		var forward: Vector3 = (_road_curve[mini(index + 1, _road_curve.size() - 1)] - _road_curve[maxi(index - 1, 0)]).normalized()
		var right := Vector3(forward.z, 0.0, -forward.x).normalized()
		if right.length() < 0.001:
			right = Vector3.RIGHT

		for side_value in lateral_pattern:
			var side: float = side_value
			var stagger: float = fposmod(float(index), 6.0) * 6.0
			var tree_position: Vector3 = point + right * side + forward * stagger
			if _water_or_valley_mask(tree_position.x, tree_position.z) > 0.12:
				continue
			tree_position.y = _get_terrain_height(tree_position.x, tree_position.z)
			placements.append(tree_position)

	return placements


func _build_grass_layout() -> Array[Transform3D]:
	var placements: Array[Transform3D] = []
	var total_width := grid_x * cell_size
	var total_depth := grid_z * cell_size
	var half_width := total_width * 0.5
	var half_depth := total_depth * 0.5

	for x_index in range(0, grid_x, 2):
		for z_index in range(0, grid_z, 2):
			var x := x_index * cell_size - half_width
			var z := z_index * cell_size - half_depth
			var road_info := _nearest_road_point(Vector2(x, z))
			var road_distance: float = road_info["distance"]
			if road_distance < road_width * 0.75 or road_distance > 96.0:
				continue
			if _water_or_valley_mask(x, z) > 0.08:
				continue

			var density_roll := _hash01(x * 0.11, z * 0.13)
			if density_roll < 0.38:
				continue

			var offset := Vector2(_hash01(x * 0.31, z * 0.29) - 0.5, _hash01(x * 0.23, z * 0.19) - 0.5) * cell_size * 1.4
			var world_x := x + offset.x
			var world_z := z + offset.y
			if _water_or_valley_mask(world_x, world_z) > 0.08:
				continue

			var y := _get_terrain_height(world_x, world_z)
			var yaw := _hash01(world_x * 0.17, world_z * 0.17) * TAU
			var scale_variation := 0.85 + _hash01(world_x * 0.07, world_z * 0.09) * 0.8

			var basis_a := Basis.from_euler(Vector3(0.0, yaw, 0.0)).scaled(Vector3(scale_variation, scale_variation, scale_variation))
			var basis_b := Basis.from_euler(Vector3(0.0, yaw + PI * 0.5, 0.0)).scaled(Vector3(scale_variation, scale_variation, scale_variation))
			placements.append(Transform3D(basis_a, Vector3(world_x, y + 0.65 * scale_variation, world_z)))
			placements.append(Transform3D(basis_b, Vector3(world_x, y + 0.65 * scale_variation, world_z)))

	return placements


func _build_terrain_mesh() -> void:
	var verts_x := grid_x + 1
	var verts_z := grid_z + 1
	var total_width := grid_x * cell_size
	var total_depth := grid_z * cell_size
	var half_width := total_width * 0.5
	var half_depth := total_depth * 0.5
	var points: Array = []

	points.resize(verts_x)
	for ix in range(verts_x):
		points[ix] = []
		points[ix].resize(verts_z)
		for iz in range(verts_z):
			var x := ix * cell_size - half_width
			var z := iz * cell_size - half_depth
			var y := _get_terrain_height(x, z)
			points[ix][iz] = Vector3(x, y, z)

	var surface_tool := SurfaceTool.new()
	surface_tool.begin(Mesh.PRIMITIVE_TRIANGLES)

	for ix in range(grid_x):
		for iz in range(grid_z):
			var a: Vector3 = points[ix][iz]
			var b: Vector3 = points[ix + 1][iz]
			var c: Vector3 = points[ix][iz + 1]
			var d: Vector3 = points[ix + 1][iz + 1]
			_add_flat_triangle(surface_tool, a, b, c)
			_add_flat_triangle(surface_tool, b, d, c)

	terrain_mesh_instance.mesh = surface_tool.commit()


func _build_road_mesh() -> void:
	var surface_tool := SurfaceTool.new()
	surface_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half_road := road_width * 0.5
	var distance_along := 0.0

	for index in range(_road_curve.size() - 1):
		var start: Vector3 = _road_curve[index]
		var end: Vector3 = _road_curve[index + 1]
		var forward := (end - start).normalized()
		var right := Vector3(forward.z, 0.0, -forward.x).normalized()
		if right.length() < 0.001:
			right = Vector3.RIGHT

		var start_center := Vector3(start.x, _get_terrain_height(start.x, start.z) + road_raise, start.z)
		var end_center := Vector3(end.x, _get_terrain_height(end.x, end.z) + road_raise, end.z)
		var segment_length := start_center.distance_to(end_center)

		var a := start_center - right * half_road
		var b := start_center + right * half_road
		var c := end_center - right * half_road
		var d := end_center + right * half_road

		var v0 := distance_along / 7.0
		var v1 := (distance_along + segment_length) / 7.0
		_add_triangle_with_uv(surface_tool, a, b, c, Vector2(0.0, v0), Vector2(1.0, v0), Vector2(0.0, v1))
		_add_triangle_with_uv(surface_tool, b, d, c, Vector2(1.0, v0), Vector2(1.0, v1), Vector2(0.0, v1))

		distance_along += segment_length

	road_mesh_instance.mesh = surface_tool.commit()


func _build_tree_meshes() -> void:
	var trunk_multimesh := MultiMesh.new()
	trunk_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	trunk_multimesh.mesh = CylinderMesh.new()
	trunk_multimesh.instance_count = _tree_positions.size()

	var trunk_mesh := trunk_multimesh.mesh as CylinderMesh
	trunk_mesh.top_radius = 0.22
	trunk_mesh.bottom_radius = 0.3
	trunk_mesh.height = 3.4
	trunk_mesh.radial_segments = 6
	trunk_mesh.rings = 1

	var canopy_multimesh := MultiMesh.new()
	canopy_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	canopy_multimesh.mesh = CylinderMesh.new()
	canopy_multimesh.instance_count = _tree_positions.size()

	var canopy_mesh := canopy_multimesh.mesh as CylinderMesh
	canopy_mesh.top_radius = 0.0
	canopy_mesh.bottom_radius = 1.7
	canopy_mesh.height = 5.2
	canopy_mesh.radial_segments = 6
	canopy_mesh.rings = 1

	for index in range(_tree_positions.size()):
		var tree_position := _tree_positions[index]
		var tree_scale: Vector3 = TREE_SCALE_OPTIONS[index % TREE_SCALE_OPTIONS.size()]

		var trunk_transform := Transform3D(Basis.IDENTITY.scaled(Vector3(tree_scale.x, tree_scale.y, tree_scale.z)), tree_position + Vector3(0.0, 1.7 * tree_scale.y, 0.0))
		trunk_multimesh.set_instance_transform(index, trunk_transform)

		var canopy_transform := Transform3D(Basis.IDENTITY.scaled(tree_scale), tree_position + Vector3(0.0, 5.6 * tree_scale.y, 0.0))
		canopy_multimesh.set_instance_transform(index, canopy_transform)

	tree_trunks_mesh_instance.multimesh = trunk_multimesh
	tree_canopies_mesh_instance.multimesh = canopy_multimesh


func _build_grass_meshes() -> void:
	var grass_multimesh := MultiMesh.new()
	grass_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	grass_multimesh.mesh = QuadMesh.new()
	grass_multimesh.instance_count = _grass_positions.size()

	var grass_mesh := grass_multimesh.mesh as QuadMesh
	grass_mesh.size = Vector2(0.9, 1.3)

	for index in range(_grass_positions.size()):
		grass_multimesh.set_instance_transform(index, _grass_positions[index])

	grass_mesh_instance.multimesh = grass_multimesh


func _refresh_runtime_collision_and_player() -> void:
	_build_collision()
	_place_player_on_start()


func _build_collision() -> void:
	terrain_collision_shape.disabled = true
	terrain_collision_shape.shape = null
	if terrain_mesh_instance.mesh == null:
		return
	terrain_collision_shape.shape = terrain_mesh_instance.mesh.create_trimesh_shape()
	terrain_collision_shape.disabled = false


func _place_player_on_start() -> void:
	var player := get_node_or_null("Player") as CharacterBody3D
	if player == null or _road_curve.is_empty():
		return

	var start := _road_curve[0]
	player.global_position = Vector3(start.x, _get_terrain_height(start.x, start.z) + 2.5, start.z)
	player.velocity = Vector3.ZERO


func _apply_materials() -> void:
	terrain_mesh_instance.material_override = terrain_material
	road_mesh_instance.material_override = road_material
	tree_trunks_mesh_instance.material_override = trunk_material
	tree_canopies_mesh_instance.material_override = canopy_material
	grass_mesh_instance.material_override = grass_material

func _get_terrain_height(x: float, z: float) -> float:
	var height := _get_landform_height(x, z)
	var road_info := _nearest_road_point(Vector2(x, z))
	var road_distance: float = road_info["distance"]
	var road_height: float = road_info["point"].y
	var road_flatten := 1.0 - smoothstep(road_width * 0.5, road_shoulder, road_distance)
	height = lerpf(height, road_height, road_flatten)

	if road_distance > road_width * 0.5:
		var shoulder_mask := 1.0 - smoothstep(road_width * 0.5, road_shoulder, road_distance)
		height += shoulder_mask * 1.2

	return height


func _get_landform_height(x: float, z: float) -> float:
	var progress_x := inverse_lerp(-420.0, 420.0, x)
	var progress_z := inverse_lerp(-420.0, 420.0, z)
	var height := 3.0 + progress_x * 5.4 + progress_z * 8.8
	height += _rolling_hills(x, z)

	var hill_specs = [
		{"center": Vector2(-340.0, -250.0), "radius": Vector2(190.0, 155.0), "height": 6.0, "power": 1.42},
		{"center": Vector2(-170.0, -275.0), "radius": Vector2(175.0, 145.0), "height": 6.4, "power": 1.44},
		{"center": Vector2(15.0, -285.0), "radius": Vector2(170.0, 145.0), "height": 7.0, "power": 1.45},
		{"center": Vector2(210.0, -255.0), "radius": Vector2(170.0, 145.0), "height": 8.1, "power": 1.45},
		{"center": Vector2(348.0, -200.0), "radius": Vector2(148.0, 135.0), "height": 9.2, "power": 1.43},
		{"center": Vector2(330.0, -18.0), "radius": Vector2(150.0, 165.0), "height": 9.7, "power": 1.42},
		{"center": Vector2(160.0, 24.0), "radius": Vector2(176.0, 150.0), "height": 7.9, "power": 1.44},
		{"center": Vector2(-28.0, 14.0), "radius": Vector2(196.0, 155.0), "height": 7.2, "power": 1.45},
		{"center": Vector2(-210.0, 26.0), "radius": Vector2(205.0, 164.0), "height": 8.2, "power": 1.45},
		{"center": Vector2(-336.0, 192.0), "radius": Vector2(180.0, 155.0), "height": 8.9, "power": 1.46},
		{"center": Vector2(-155.0, 314.0), "radius": Vector2(186.0, 152.0), "height": 9.4, "power": 1.46},
		{"center": Vector2(46.0, 320.0), "radius": Vector2(182.0, 150.0), "height": 10.0, "power": 1.45},
		{"center": Vector2(226.0, 315.0), "radius": Vector2(170.0, 142.0), "height": 11.0, "power": 1.44},
		{"center": Vector2(350.0, 266.0), "radius": Vector2(150.0, 132.0), "height": 11.8, "power": 1.42},
	]

	for hill in hill_specs:
		height += _authored_hill(x, z, hill["center"], hill["radius"], hill["height"], hill["power"])

	height += _wide_ridge(x, z, -410.0, 0.016, 4.8, 180.0)
	height += _wide_ridge(x, z, 410.0, 0.015, 5.6, 190.0)
	height += _wide_ridge(z, x, -404.0, 0.017, 3.2, 215.0)
	height += _wide_ridge(z, x, 416.0, 0.016, 3.8, 205.0)

	height = _apply_plateau(height, x, z, _grid_to_world(BIG_LAKE_GRID.x + 2.2, BIG_LAKE_GRID.y + 3.8), Vector2(124.0, 104.0), 15.6)
	height = _apply_plateau(height, x, z, _grid_to_world(48.0, 56.0), Vector2(135.0, 104.0), 24.0)

	height = _apply_lake(height, x, z, _grid_to_world(BIG_LAKE_GRID.x, BIG_LAKE_GRID.y), 72.0, 11.8)
	height = _apply_lake(height, x, z, _grid_to_world(SMALL_LAKE_GRID.x, SMALL_LAKE_GRID.y), 40.0, 22.2)
	height = _apply_valley_trench(height, x, z)
	return height


func _nearest_road_point(query_position: Vector2) -> Dictionary:
	var best_distance := INF
	var best_point := Vector3.ZERO

	for index in range(_road_curve.size() - 1):
		var a3: Vector3 = _road_curve[index]
		var b3: Vector3 = _road_curve[index + 1]
		var a := Vector2(a3.x, a3.z)
		var b := Vector2(b3.x, b3.z)
		var ab := b - a
		var length_squared := ab.length_squared()
		if length_squared < 0.0001:
			continue

		var t := clampf((query_position - a).dot(ab) / length_squared, 0.0, 1.0)
		var point2 := a + ab * t
		var distance := query_position.distance_to(point2)
		if distance < best_distance:
			best_distance = distance
			best_point = a3.lerp(b3, t)

	return {
		"distance": best_distance,
		"point": best_point,
	}


func _grid_to_world(gx: float, gy: float) -> Vector2:
	return Vector2(
		((gx / 63.0) - 0.5) * MAP_WORLD_SIZE,
		((gy / 63.0) - 0.5) * MAP_WORLD_SIZE
	)


func _smooth_scalars(values: Array[float], radius: int) -> Array[float]:
	var result: Array[float] = []
	for index in range(values.size()):
		var sum := 0.0
		var count := 0.0
		for offset in range(-radius, radius + 1):
			var sample_index := clampi(index + offset, 0, values.size() - 1)
			sum += values[sample_index]
			count += 1.0
		result.append(sum / count)
	return result


func _polyline_self_intersects(points: Array[Vector2]) -> bool:
	for i in range(points.size() - 1):
		for j in range(i + 2, points.size() - 1):
			if _segments_intersect(points[i], points[i + 1], points[j], points[j + 1]):
				return true
	return false


func _segments_intersect(a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> bool:
	var o1 := _orient(a, b, c)
	var o2 := _orient(a, b, d)
	var o3 := _orient(c, d, a)
	var o4 := _orient(c, d, b)
	if is_zero_approx(o1) and _point_on_segment(a, c, b):
		return true
	if is_zero_approx(o2) and _point_on_segment(a, d, b):
		return true
	if is_zero_approx(o3) and _point_on_segment(c, a, d):
		return true
	if is_zero_approx(o4) and _point_on_segment(c, b, d):
		return true
	return (o1 > 0.0) != (o2 > 0.0) and (o3 > 0.0) != (o4 > 0.0)


func _orient(a: Vector2, b: Vector2, c: Vector2) -> float:
	return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)


func _point_on_segment(a: Vector2, p: Vector2, b: Vector2) -> bool:
	return p.x >= minf(a.x, b.x) and p.x <= maxf(a.x, b.x) and p.y >= minf(a.y, b.y) and p.y <= maxf(a.y, b.y)


func _rolling_hills(x: float, z: float) -> float:
	var broad := sin(x * 0.010 + z * 0.003) * 1.8
	var diagonal := sin((x + z) * 0.0082) * 1.35
	var cross := sin((x - z) * 0.0071 - 1.0) * 1.15
	var tertiary := sin(z * 0.015 + 0.6) * 0.9
	var long_wave := sin(x * 0.0042 + z * 0.0054 + 1.7) * 1.55
	return broad + diagonal + cross + tertiary + long_wave


func _authored_hill(x: float, z: float, center: Vector2, radius: Vector2, peak_height: float, power: float) -> float:
	var dx := (x - center.x) / radius.x
	var dz := (z - center.y) / radius.y
	var distance := sqrt(dx * dx + dz * dz)
	var mask := clampf(1.0 - distance, 0.0, 1.0)
	return pow(mask, power) * peak_height


func _wide_ridge(primary: float, secondary: float, center: float, wobble: float, height: float, width: float) -> float:
	var target := center + sin(secondary * wobble) * 24.0 + sin(secondary * wobble * 2.1) * 10.0
	var distance := absf(primary - target)
	var mask := clampf(1.0 - distance / width, 0.0, 1.0)
	return pow(mask, 1.8) * height


func _apply_plateau(base_height: float, x: float, z: float, center: Vector2, radius: Vector2, plateau_height: float) -> float:
	var dx := absf(x - center.x) / radius.x
	var dz := absf(z - center.y) / radius.y
	var distance := maxf(dx, dz)
	var mask := 1.0 - smoothstep(0.64, 1.0, distance)
	return lerpf(base_height, maxf(base_height, plateau_height), mask)


func _apply_lake(base_height: float, x: float, z: float, center: Vector2, radius: float, lake_floor: float) -> float:
	var distance := Vector2(x, z).distance_to(center)
	var mask := 1.0 - smoothstep(radius, radius + 18.0, distance)
	return lerpf(base_height, minf(base_height, lake_floor), mask)


func _apply_valley_trench(base_height: float, x: float, z: float) -> float:
	var point := Vector2(x, z)
	var trench_start := _grid_to_world(VALLEY_START_GRID.x, VALLEY_START_GRID.y)
	var trench_end := _grid_to_world(VALLEY_END_GRID.x, VALLEY_END_GRID.y)
	var axis := trench_end - trench_start
	var axis_length_squared := axis.length_squared()
	var t := 0.0
	if axis_length_squared > 0.001:
		t = clampf((point - trench_start).dot(axis) / axis_length_squared, 0.0, 1.0)
	var closest := trench_start + axis * t
	var distance := point.distance_to(closest)

	var outer_floor := 1.0 - smoothstep(58.0, 112.0, distance)
	var inner_floor := 1.0 - smoothstep(24.0, 56.0, distance)
	var trench_floor := -11.0 + (1.0 - t) * 4.5

	var height := lerpf(base_height, minf(base_height, 12.0), outer_floor)
	height = lerpf(height, trench_floor, inner_floor)

	var rim_mask := (1.0 - smoothstep(70.0, 128.0, distance)) * smoothstep(30.0, 72.0, distance)
	var opening := smoothstep(0.82, 1.0, t)
	var closure := 1.0 - opening
	height += rim_mask * closure * 23.0
	return height


func _water_or_valley_mask(x: float, z: float) -> float:
	var big_lake_mask := 1.0 - smoothstep(72.0, 88.0, Vector2(x, z).distance_to(_grid_to_world(BIG_LAKE_GRID.x, BIG_LAKE_GRID.y)))
	var small_lake_mask := 1.0 - smoothstep(40.0, 54.0, Vector2(x, z).distance_to(_grid_to_world(SMALL_LAKE_GRID.x, SMALL_LAKE_GRID.y)))

	var point := Vector2(x, z)
	var trench_start := _grid_to_world(VALLEY_START_GRID.x, VALLEY_START_GRID.y)
	var trench_end := _grid_to_world(VALLEY_END_GRID.x, VALLEY_END_GRID.y)
	var distance := _distance_to_segment(point, trench_start, trench_end)
	var valley_mask := 1.0 - smoothstep(68.0, 120.0, distance)
	return maxf(maxf(big_lake_mask, small_lake_mask), valley_mask)


func _distance_to_segment(point: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var length_squared := ab.length_squared()
	if length_squared <= 0.0001:
		return point.distance_to(a)
	var t := clampf((point - a).dot(ab) / length_squared, 0.0, 1.0)
	return point.distance_to(a + ab * t)


func _hash01(x: float, z: float) -> float:
	var value := sin(x * 12.9898 + z * 78.233) * 43758.5453
	return value - floor(value)


func _add_flat_triangle(surface_tool: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	var normal := (b - a).cross(c - a).normalized()
	surface_tool.set_normal(normal)
	surface_tool.add_vertex(a)
	surface_tool.set_normal(normal)
	surface_tool.add_vertex(b)
	surface_tool.set_normal(normal)
	surface_tool.add_vertex(c)


func _add_triangle_with_uv(surface_tool: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, uv_a: Vector2, uv_b: Vector2, uv_c: Vector2) -> void:
	var normal := (b - a).cross(c - a).normalized()
	surface_tool.set_normal(normal)
	surface_tool.set_uv(uv_a)
	surface_tool.add_vertex(a)
	surface_tool.set_normal(normal)
	surface_tool.set_uv(uv_b)
	surface_tool.add_vertex(b)
	surface_tool.set_normal(normal)
	surface_tool.set_uv(uv_c)
	surface_tool.add_vertex(c)

func _build_terrain_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.17, 0.22, 0.16)
	material.roughness = 1.0
	material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	return material


func _build_road_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_texture = _build_dirt_texture()
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.roughness = 1.0
	material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	material.uv1_scale = Vector3(1.0, 1.0, 1.0)
	return material


func _build_trunk_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.23, 0.17, 0.11)
	material.roughness = 1.0
	material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	return material


func _build_canopy_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.09, 0.14, 0.10)
	material.roughness = 1.0
	material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	return material


func _build_grass_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_texture = _build_grass_texture()
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	material.no_depth_test = false
	return material


func _build_dirt_texture() -> ImageTexture:
	var image := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in range(64):
		for x in range(64):
			var base := Color(0.33, 0.24, 0.14, 1.0)
			var variation := (_hash01(float(x), float(y)) - 0.5) * 0.08
			var rut := 0.0
			if absf(float(x) - 18.0) < 4.0 or absf(float(x) - 46.0) < 4.0:
				rut = -0.06
			image.set_pixel(x, y, Color(base.r + variation + rut, base.g + variation * 0.8 + rut, base.b + variation * 0.6 + rut, 1.0))
	return ImageTexture.create_from_image(image)


func _build_grass_texture() -> ImageTexture:
	var image := Image.create(32, 48, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.0, 0.0, 0.0, 0.0))
	for blade in range(9):
		var center := 3 + blade * 3
		var blade_height := 14 + int(floor(_hash01(float(blade), 2.0) * 18.0))
		for step in range(blade_height):
			var y := 47 - step
			var width := maxi(1, int(round((1.0 - float(step) / float(blade_height)) * 2.0)))
			for offset in range(-width, width + 1):
				var px := clampi(center + offset + int(round(sin(float(step) * 0.14 + float(blade)) * 1.5)), 0, 31)
				var tint := 0.08 * (float(step) / float(blade_height))
				image.set_pixel(px, y, Color(0.16 + tint, 0.3 + tint, 0.12 + tint * 0.4, 1.0))
	return ImageTexture.create_from_image(image)
