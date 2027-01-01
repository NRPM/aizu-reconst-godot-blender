extends Node
## Cell-grid occlusion culling for the 80 m tiled city.
## data/occlusion_masks.bin holds, per 25 m city-local cell, a 1172-bit visible-tile mask baked
## offline from the building/castle colliders (two eye heights, all directions). Tiles missing
## from the mask are moved from layer 1 to HIDDEN_LAYER: the gameplay camera excludes that layer,
## while the minimap / full map cameras include it so roofs behind a hidden street tile still show.
## Above HIGH_Y or outside the grid every tile stays on layer 1 (plain frustum culling).

const META_PATH := "res://data/occlusion_meta.json"
const MASK_PATH := "res://data/occlusion_masks.bin"
const HIDDEN_LAYER := 1 << 19      # layer 20: occlusion-hidden tiles (shown only to map cameras)
const TILE_LAYER := 1
const RING := 1                    # union 3x3 cells: conservative against sliver misses / cell edges
const HIGH_Y := 22.0               # city-local height above which occlusion is skipped (aerial views)

var _aizu: Node3D
var _player: Node3D
var _tiles: Array = []
var _mask := PackedByteArray()
var _cols := 0
var _rows := 0
var _words := 0
var _cell := 25.0
var _x0 := 0.0
var _z0 := 0.0
var _last_key := -999
var _active := false


func setup(aizu: Node3D) -> void:
	_aizu = aizu


func _ready() -> void:
	if _aizu == null:
		return
	_player = _aizu.get_node_or_null("Player") as Node3D
	var cam := _aizu.get_node_or_null("Player/Camera3D") as Camera3D
	if cam != null:
		cam.cull_mask &= ~HIDDEN_LAYER
	var meta = JSON.parse_string(FileAccess.get_file_as_string(META_PATH))
	if typeof(meta) != TYPE_DICTIONARY:
		push_warning("occlusion: missing meta")
		return
	_cell = float(meta["cell"]); _x0 = float(meta["x0"]); _z0 = float(meta["z0"])
	_cols = int(meta["cols"]); _rows = int(meta["rows"])
	_words = int(meta["words"])
	var count := int(meta["tile_count"])
	_mask = FileAccess.get_file_as_bytes(MASK_PATH)
	if _mask.size() != _cols * _rows * _words * 8:
		push_warning("occlusion: mask size mismatch (%d)" % _mask.size())
		return
	_tiles.resize(count)
	for c in _aizu.get_children():
		if c is MeshInstance3D and String(c.name).begins_with("tile_"):
			var idx := String(c.name).substr(5).to_int()
			if idx >= 0 and idx < count:
				_tiles[idx] = c
	for i in range(count):
		if _tiles[i] == null:
			push_warning("occlusion: missing tile %d" % i)
			return
	_active = true
	print("occlusion: %d tiles, %dx%d cells (%.0f m), ring %d, mask %.2f MB" % [
		count, _cols, _rows, _cell, RING, _mask.size() / 1048576.0])


func _process(_delta: float) -> void:
	if not _active or _player == null:
		return
	var lp := _aizu.to_local(_player.global_position)
	var col := int(floor((lp.x - _x0) / _cell))
	var row := int(floor((lp.z - _z0) / _cell))
	var key := -1
	if lp.y <= HIGH_Y and col >= 0 and col < _cols and row >= 0 and row < _rows:
		key = row * _cols + col
	if key == _last_key:
		return
	_last_key = key
	if key < 0:
		_set_all(TILE_LAYER)
		return
	var words := PackedInt64Array()
	words.resize(_words)
	words.fill(0)
	var c0 := maxi(col - RING, 0); var c1 := mini(col + RING, _cols - 1)
	var r0 := maxi(row - RING, 0); var r1 := mini(row + RING, _rows - 1)
	for r in range(r0, r1 + 1):
		for c in range(c0, c1 + 1):
			var base := (r * _cols + c) * _words * 8
			for w in range(_words):
				words[w] |= _mask.decode_u64(base + w * 8)
	for i in range(_tiles.size()):
		var want := TILE_LAYER if ((words[i >> 6] >> (i & 63)) & 1) != 0 else HIDDEN_LAYER
		var mi := _tiles[i] as MeshInstance3D
		if mi.layers != want:
			mi.layers = want


func _set_all(layer: int) -> void:
	for mi in _tiles:
		if (mi as MeshInstance3D).layers != layer:
			(mi as MeshInstance3D).layers = layer
