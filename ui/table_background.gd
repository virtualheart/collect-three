extends Control
##
## Ambient card-table background for Collect 3.
## A cinema-noir wash: midnight-to-plum gradient, slow warm spotlights,
## a row of marquee bulbs and faint film-strip perforations. Everything is
## drawn procedurally so no texture assets are needed.
##

const TOP_COLOR := Color("#080a1c")
const BOTTOM_COLOR := Color("#241835")
const AMBER := Color("#f0b34c")
const CORAL := Color("#e4573d")
const VIOLET := Color("#5b4a9e")

var _time := 0.0
var _redraw_accum := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(true)


func _process(delta: float) -> void:
	_time += delta
	# The background is calm, so 30 fps is plenty.
	_redraw_accum += delta
	if _redraw_accum >= 1.0 / 30.0:
		_redraw_accum = 0.0
		queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	if w < 2.0 or h < 2.0:
		return

	_draw_gradient(w, h)
	_draw_glow(w, h)
	_draw_film_perforations(w, h)
	_draw_marquee(w, h)
	_draw_vignette(w, h)


func _draw_gradient(w: float, h: float) -> void:
	var bands := 72
	var band_h := h / float(bands)
	for i in range(bands):
		var k := float(i) / float(bands - 1)
		var color := TOP_COLOR.lerp(BOTTOM_COLOR, smoothstep(0.0, 1.0, k))
		draw_rect(Rect2(0.0, i * band_h, w, band_h + 1.0), color)


func _draw_glow(w: float, h: float) -> void:
	# A warm spot from the projector and a cool violet spill.
	var spots := [
		{
			"pos": Vector2(w * (0.34 + 0.05 * sin(_time * 0.11)), h * (0.24 + 0.04 * cos(_time * 0.09))),
			"radius": min(w, h) * 0.56,
			"color": Color("#6b3555"),
			"alpha": 0.20
		},
		{
			"pos": Vector2(w * (0.78 + 0.05 * cos(_time * 0.08)), h * (0.74 + 0.05 * sin(_time * 0.10))),
			"radius": min(w, h) * 0.50,
			"color": Color("#2b2a68"),
			"alpha": 0.24
		},
	]

	for spot in spots:
		var steps := 20
		for i in range(steps, 0, -1):
			var r: float = spot["radius"] * (float(i) / float(steps))
			var alpha: float = spot["alpha"] * (1.0 - float(i) / float(steps + 1))
			draw_circle(spot["pos"], r, Color(spot["color"], alpha), true, -1.0, true)


func _draw_film_perforations(w: float, h: float) -> void:
	# Two faint vertical strips of sprocket holes, like the edge of film.
	var hole_w := 10.0
	var hole_h := 18.0
	var gap := 46.0
	var margin := 22.0
	var y := 34.0
	while y < h - 20.0:
		var pulse := 0.5 + 0.5 * sin(_time * 0.6 + y * 0.015)
		var alpha := 0.035 + 0.022 * pulse
		draw_rect(Rect2(margin, y, hole_w, hole_h), Color(AMBER, alpha))
		draw_rect(Rect2(w - margin - hole_w, y, hole_w, hole_h), Color(AMBER, alpha))
		y += hole_h + gap


func _draw_marquee(w: float, h: float) -> void:
	# A soft row of amber bulbs across the top, plus a few in the corners.
	var step := 58.0
	var radius := 3.4
	var y := 16.0
	var x := step * 0.5
	var index := 0
	while x < w:
		var pulse := 0.5 + 0.5 * sin(_time * 1.6 + index * 1.3)
		var alpha := 0.18 + 0.28 * pulse
		draw_circle(Vector2(x, y), radius + 3.0, Color(AMBER, alpha * 0.28), true, -1.0, true)
		draw_circle(Vector2(x, y), radius, Color(AMBER, alpha), true, -1.0, true)
		x += step
		index += 1

	# Cinema curtain corners: two thin coral arcs.
	draw_arc(Vector2(0.0, 0.0), min(w, h) * 0.42, 0.0, PI * 0.5, 36, Color(CORAL, 0.10), 3.0, true)
	draw_arc(Vector2(w, h), min(w, h) * 0.42, PI, PI * 1.5, 36, Color(CORAL, 0.08), 3.0, true)


func _draw_vignette(w: float, h: float) -> void:
	var steps := 30
	var band: float = min(w, h) * 0.014
	for i in range(steps):
		var alpha := 0.014 * float(steps - i) / float(steps)
		var inset: float = float(i) * band
		var color := Color(0, 0, 0, alpha)
		draw_rect(Rect2(inset, inset, w - inset * 2.0, band), color)
		draw_rect(Rect2(inset, h - inset - band, w - inset * 2.0, band), color)
		draw_rect(Rect2(inset, inset, band, h - inset * 2.0), color)
		draw_rect(Rect2(w - inset - band, inset, band, h - inset * 2.0), color)
