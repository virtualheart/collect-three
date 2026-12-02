extends Button
##
## A folded paper / collected movie card.
##
## Face down it shows a folded paper pattern; face up it shows the movie
## name written on it. Everything is drawn procedurally.
##

const GOLD := Color("#c98f5a")
const GOLD_LIGHT := Color("#ffd479")
const INK := Color("#221a2b")
const CREAM := Color("#fbf4e4")
const RED := Color("#e4573d")

var card_id := 0
var movie := ""
var face_up := false
var selected := false
var dealt := false

var _font: Font
var _hover_tween: Tween


func _init() -> void:
	custom_minimum_size = Vector2(96, 128)
	theme_type_variation = "CardButton"
	focus_mode = Control.FOCUS_NONE
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


func _ready() -> void:
	_font = ThemeDB.fallback_font
	resized.connect(_update_pivot)
	_update_pivot()
	mouse_entered.connect(_on_hover_changed.bind(true))
	mouse_exited.connect(_on_hover_changed.bind(false))


func _update_pivot() -> void:
	pivot_offset = size * 0.5


func _on_hover_changed(hovered: bool) -> void:
	if disabled or dealt:
		return
	var target := Vector2(1.06, 1.06) if hovered else Vector2.ONE
	if _hover_tween and _hover_tween.is_valid():
		_hover_tween.kill()
	_hover_tween = create_tween()
	_hover_tween.set_trans(Tween.TRANS_QUAD)
	_hover_tween.set_ease(Tween.EASE_OUT)
	_hover_tween.tween_property(self, "scale", target, 0.12)


func set_face(up: bool) -> void:
	face_up = up
	queue_redraw()


func set_movie(value: String) -> void:
	movie = value
	face_up = true
	queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	if w < 8.0 or h < 8.0:
		return

	var inner := Rect2(9.0, 9.0, w - 18.0, h - 18.0)
	draw_rect(inner, Color(GOLD, 0.55), false, 1.4, true)

	if selected:
		draw_rect(Rect2(3.0, 3.0, w - 6.0, h - 6.0), GOLD, false, 3.0, true)
		draw_rect(Rect2(6.0, 6.0, w - 12.0, h - 12.0), Color(GOLD_LIGHT, 0.5), false, 1.0, true)

	if face_up:
		_draw_name(w, h, inner)
	else:
		_draw_back(w, h, inner)


func _draw_back(w: float, h: float, inner: Rect2) -> void:
	# Two columns of film-sprocket holes.
	var hole_w := 5.0
	var hole_h := 8.0
	var step := 22.0
	var y := inner.position.y + 10.0
	while y < inner.end.y - 10.0:
		draw_rect(Rect2(inner.position.x + 6.0, y, hole_w, hole_h), Color(RED, 0.20))
		draw_rect(Rect2(inner.end.x - 6.0 - hole_w, y, hole_w, hole_h), Color(RED, 0.20))
		y += hole_h + 8.0

	# Amber marquee ring around the question mark.
	var center := Vector2(w * 0.5, h * 0.5 - 4.0)
	var ring := minf(w, h) * 0.22
	draw_circle(center, ring + 4.0, Color(RED, 0.12), true, -1.0, true)
	draw_circle(center, ring, Color("#fbf4e4"), true, -1.0, true)
	draw_arc(center, ring, 0.0, TAU, 48, GOLD, 2.0, true)
	for i in 12:
		var angle := TAU * float(i) / 12.0
		var dot := center + Vector2(cos(angle), sin(angle)) * (ring + 8.0)
		draw_circle(dot, 1.8, Color(GOLD_LIGHT, 0.9), true, -1.0, true)

	if _font:
		var mark := "?"
		var mark_size := int(clampf(w * 0.24, 16.0, 30.0))
		var mark_vec := _font.get_string_size(mark, HORIZONTAL_ALIGNMENT_LEFT, -1, mark_size)
		draw_string(
			_font,
			center + Vector2(-mark_vec.x * 0.5, mark_size * 0.36),
			mark,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			mark_size,
			INK
		)

		var caption := "COLLECT 3"
		var caption_size := int(clampf(w * 0.08, 8.0, 11.0))
		var caption_vec := _font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, caption_size)
		draw_string(
			_font,
			Vector2(w * 0.5 - caption_vec.x * 0.5, h - 16.0),
			caption,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			caption_size,
			Color(INK, 0.5)
		)


func _draw_name(w: float, h: float, inner: Rect2) -> void:
	if _font == null:
		return

	var top := "NOW SHOWING"
	var top_size := int(clampf(w * 0.085, 8.0, 11.0))
	var top_vec := _font.get_string_size(top, HORIZONTAL_ALIGNMENT_LEFT, -1, top_size)
	draw_string(
		_font,
		Vector2(w * 0.5 - top_vec.x * 0.5, inner.position.y + 14.0),
		top,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		top_size,
		Color(INK, 0.45)
	)

	var name_size := int(clampf(w * 0.16, 12.0, 19.0))
	var max_width := w - 28.0
	var lines := _wrap(movie.to_upper(), max_width, name_size)
	var line_height := name_size * 1.26
	var total := line_height * float(lines.size())
	var start_y := h * 0.5 - total * 0.5 + name_size * 0.82

	for i in lines.size():
		var line := lines[i]
		var line_vec := _font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, name_size)
		draw_string(
			_font,
			Vector2(w * 0.5 - line_vec.x * 0.5, start_y + line_height * float(i)),
			line,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			name_size,
			INK
		)

	var rule_y := maxf(h * 0.5 + total * 0.5 + 6.0, h - 34.0)
	draw_line(Vector2(inner.position.x + 14.0, rule_y), Vector2(inner.end.x - 14.0, rule_y), Color(GOLD, 0.5), 1.0, true)

	var caption := "YOUR MOVIE" if not selected else "TAP TO PASS"
	var caption_size := int(clampf(w * 0.072, 7.0, 10.0))
	var caption_vec := _font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, caption_size)
	draw_string(
		_font,
		Vector2(w * 0.5 - caption_vec.x * 0.5, h - 16.0),
		caption,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		caption_size,
		Color(INK, 0.5)
	)


func _wrap(text: String, max_width: float, font_size: int) -> Array[String]:
	var lines: Array[String] = []
	var words := text.split(" ", false)
	var line := ""

	for word in words:
		var candidate := word
		if not line.is_empty():
			candidate = line + " " + word
		var width := _font.get_string_size(candidate, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		if width <= max_width or line.is_empty():
			line = candidate
		else:
			lines.append(line)
			line = word

	if not line.is_empty():
		lines.append(line)

	return lines


func pop_in(delay: float = 0.0) -> void:
	dealt = false
	modulate.a = 0.0
	scale = Vector2(0.7, 0.7)
	var tween := create_tween()
	tween.tween_interval(delay)
	tween.set_trans(Tween.TRANS_BACK)
	tween.set_ease(Tween.EASE_OUT)
	tween.tween_property(self, "modulate:a", 1.0, 0.16)
	tween.parallel().tween_property(self, "scale", Vector2.ONE, 0.3)
	tween.tween_callback(func() -> void: dealt = true)
