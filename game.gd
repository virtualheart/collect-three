extends Control
##
## Collect Three — trade movie papers until you hold 3 of the same title.
##
## One dealer shuffles and throws every folded paper onto the table. Everyone
## picks 3 papers, then the papers travel around the table one pass at a time.
## The first player to hold 3 papers of their own movie (after one full
## exchange cycle) shouts SET and takes place #1. Trading stops there: the
## rest of the table races to touch the winner's hand, and the touch order
## decides places #2, #3, #4...
##

const UITheme := preload("res://ui/ui_theme.gd")
const MovieCard := preload("res://ui/movie_card.gd")

const LOBBY_SCENE := "res://lobby.tscn"
const MATCH_TARGET := 1500
const PICK_TARGET := 3
const DEAL_IDLE_SECONDS := 10.0
const TURN_IDLE_SECONDS := 12.0
const PICK_IDLE_SECONDS := 18.0

enum Phase { DEAL, PICK, TRADE, RACE, END }

const REACTIONS := ["😂", "😱", "🎉", "😭", "🤔", "😎", "🍿", "👏"]
const REACTION_HINTS := {
	"😂": "Laugh",
	"😱": "Shock",
	"🎉": "Celebrate",
	"😭": "Cry",
	"🤔": "Thinking",
	"😎": "Cool",
	"🍿": "Pass the popcorn",
	"👏": "Applause",
}

@onready var round_label: Label = %RoundLabel
@onready var score_label: Label = %ScoreLabel
@onready var role_emoji: Label = %RoleEmoji
@onready var role_label: Label = %RoleLabel
@onready var role_value_label: Label = %RoleValueLabel
@onready var role_hint: Label = %RoleHint
@onready var players_label: RichTextLabel = %PlayersLabel
@onready var player_count_label: Label = %PlayerCountLabel
@onready var status_label: Label = %StatusLabel
@onready var hint_label: Label = %HintLabel
@onready var paper_container: Control = %PaperContainer
@onready var drop_bar: HBoxContainer = %DropBar
@onready var shuffle_button: Button = %ShuffleButton
@onready var drop_button: Button = %DropButton
@onready var hand_bar: HBoxContainer = %HandBar
@onready var set_bar: HBoxContainer = %SetBar
@onready var set_button: Button = %SetButton
@onready var reaction_bar: HBoxContainer = %ReactionBar
@onready var reaction_toast: PanelContainer = %ReactionToast
@onready var reaction_emoji: Label = %ReactionEmoji
@onready var reaction_name: Label = %ReactionName
@onready var result_overlay: Control = %ResultOverlay
@onready var result_icon: Label = %ResultIcon
@onready var result_title: Label = %ResultTitle
@onready var result_body: RichTextLabel = %ResultBody
@onready var standings_label: RichTextLabel = %Standings
@onready var match_banner: Label = %MatchBanner
@onready var continue_button: Button = %ContinueButton
@onready var waiting_label: Label = %WaitingLabel
@onready var talk_panel: PanelContainer = %TalkPanel
@onready var talk_feed: RichTextLabel = %TalkFeed
@onready var talk_button: Button = %TalkButton
@onready var talk_reactions: HBoxContainer = %TalkReactions
@onready var music_button: Button = %MusicButton
@onready var home_button: Button = %HomeButton

# ---------------------------------------------------------------- state

var players: Dictionary = {}
var movies: Dictionary = {}
var order: Array[int] = []
var my_id := 1
var dealer := 1

var phase := Phase.DEAL
var round_number := 1
var paper_total := 0
var hidden_names: Dictionary = {}
var available: Array[int] = []
var pick_counts: Dictionary = {}
var hands: Dictionary = {}
var hand_counts: Dictionary = {}
var my_hand: Array[int] = []
var my_movies: Dictionary = {}
var table_cards: Dictionary = {}

var claims: Array[int] = []
var claimed: Dictionary = {}
var round_gain: Dictionary = {}
var player_scores: Dictionary = {}

var match_over := false
var match_winner_id := -1

var turn_id := 0
var cycle := 0
var cycle_complete := false
var passes_this_cycle: Dictionary = {}

var _drop_token := 0
var _drop_shuffled := false
var _drop_busy := false
var _pick_token := 0
var _pass_token := 0
var _pick_finishing := false
var _bot_set_pending: Dictionary = {}
var _reaction_tween: Tween
var _clients_ready: Dictionary = {}
var _game_started := false

# shuffle + anti-loop tracking
var shuffle_count := 0
var last_received: Dictionary = {}
var _stall_cycles := 0

# hand-stack race (first SET ends trading; the others race for places)
var race_winner := -1
var _race_token := 0

# end-of-round table talk
var paper_history: Dictionary = {}
var round_reveals: Dictionary = {}
var round_journeys: Dictionary = {}
var talk_used: Dictionary = {}
var _talk_token := 0


# ================================================================
# LIFECYCLE
# ================================================================

func _ready() -> void:
	theme = UITheme.build()

	players = GameData.players.duplicate(true)
	if players.is_empty():
		players = {1: "You", 2: "Ana", 3: "Ben"}

	movies = GameData.movies.duplicate(true)
	if movies.is_empty():
		movies = {1: "Titanic", 2: "Inception", 3: "Joker"}

	order.clear()
	for key in players.keys():
		order.append(int(key))
	order.sort()

	my_id = 1 if GameData.vs_computer else multiplayer.get_unique_id()

	for id in order:
		player_scores[id] = int(player_scores.get(id, 0))
		hand_counts[id] = 0
		pick_counts[id] = 0

	dealer = order[0]

	music_button.pressed.connect(_on_music_button_pressed)
	home_button.pressed.connect(_leave_game)
	shuffle_button.pressed.connect(_on_shuffle_pressed)
	drop_button.pressed.connect(_on_drop_pressed)
	AudioDirector.music_state_changed.connect(_sync_music_button)
	_sync_music_button(AudioDirector.music_enabled)

	_build_reaction_bar()
	_build_talk_reactions()
	_wire_ui_sounds(self)

	paper_container.resized.connect(_on_table_resized)

	_role_setup()
	_update_score()
	_render_all()

	AudioDirector.play_music("game")

	if GameData.vs_computer:
		await get_tree().create_timer(0.35).timeout
		if is_inside_tree():
			_server_start_round()
	elif multiplayer.is_server():
		status_label.text = "Waiting for everyone to reach the table..."
		_ready_timeout()
	else:
		status_label.text = "Joining the table..."
		client_ready.rpc_id(1)


func _ready_timeout() -> void:
	await get_tree().create_timer(4.0).timeout
	if not is_inside_tree() or _game_started:
		return
	_game_started = true
	_server_start_round()


@rpc("any_peer", "reliable")
func client_ready() -> void:
	if not multiplayer.is_server() or _game_started:
		return

	var sender := multiplayer.get_remote_sender_id()
	_clients_ready[sender] = true

	var waiting := 0
	for id in order:
		if id == 1:
			continue
		if not _clients_ready.has(id):
			waiting += 1

	status_label.text = "Players arriving... (%d still on the way)" % waiting

	if waiting == 0:
		_game_started = true
		_server_start_round()


func _role_setup() -> void:
	role_emoji.text = "🎬"
	role_label.text = "COLLECTING"
	role_value_label.text = _movie_of(my_id).to_upper()
	role_value_label.add_theme_color_override("font_color", UITheme.GOLD_LIGHT)
	role_hint.text = "Keep papers with this title. Pass everything else."
	set_bar.visible = false


# ================================================================
# ROUND START
# ================================================================

func _reset_round_local() -> void:
	phase = Phase.DEAL
	available.clear()
	hidden_names.clear()
	my_hand.clear()
	my_movies.clear()
	table_cards.clear()
	claims.clear()
	claimed.clear()
	round_gain.clear()
	cycle = 0
	cycle_complete = false
	passes_this_cycle.clear()
	turn_id = 0
	_pick_finishing = false
	_bot_set_pending.clear()
	paper_history.clear()
	round_reveals.clear()
	round_journeys.clear()
	talk_used.clear()
	_talk_token += 1
	_drop_shuffled = false
	_drop_busy = false
	_pick_token += 1
	_pass_token += 1
	shuffle_count = 0
	last_received.clear()
	_stall_cycles = 0
	race_winner = -1
	_race_token += 1

	for id in order:
		pick_counts[id] = 0
		hand_counts[id] = 0
		if multiplayer.is_server():
			hands[id] = []

	_clear_table()
	_clear_hand()
	set_bar.visible = false
	drop_bar.visible = false
	talk_panel.visible = false
	talk_feed.clear()


func _server_start_round() -> void:
	if not multiplayer.is_server():
		return

	_reset_round_local()
	paper_total = order.size() * PICK_TARGET
	dealer = int(order[(round_number - 1) % order.size()])

	print("Round ", round_number, " — dealer ", dealer, ", ", paper_total, " papers")

	# start_deal resets every peer (including this one), so build the hidden
	# deck *after* it has run.
	start_deal.rpc(paper_total, dealer)

	var deck: Array[String] = []
	for id in order:
		var movie := _movie_of(id)
		for k in PICK_TARGET:
			deck.append(movie)
	deck.shuffle()

	for i in deck.size():
		hidden_names[i] = deck[i]


@rpc("authority", "call_local", "reliable")
func start_deal(count: int, dealer_id: int) -> void:
	_reset_round_local()

	paper_total = count
	dealer = dealer_id
	round_label.text = str(round_number)
	role_value_label.text = _movie_of(my_id).to_upper()
	role_value_label.add_theme_color_override("font_color", UITheme.GOLD_LIGHT)
	role_hint.text = "Keep papers with this title. Pass everything else."
	role_label.text = "COLLECTING"
	role_emoji.text = "🎬"

	_drop_shuffled = false
	_drop_busy = false
	_drop_token += 1

	var is_dealer := dealer == my_id
	var auto_deal := GameData.vs_computer and is_dealer
	drop_bar.visible = is_dealer and not auto_deal
	shuffle_button.disabled = false
	drop_button.disabled = true
	drop_button.text = "🃏  DROP ALL PAPERS  (%d)" % paper_total

	if auto_deal:
		status_label.text = "The papers are shuffled automatically..."
		hint_label.text = "Watch them fall — then pick 3 papers."
	elif is_dealer:
		status_label.text = "You deal this round — shuffle the papers first."
		hint_label.text = "Tap SHUFFLE as often as you like, then DROP to throw every paper onto the table."
	else:
		status_label.text = "%s is dealing this round." % _name_of(dealer)
		hint_label.text = "Watch the papers — you will pick 3 of them."

	_update_score()
	_render_all()

	if multiplayer.is_server():
		if auto_deal:
			_auto_human_deal(_drop_token)
		else:
			_arm_dealer_idle(_drop_token)

	if dealer != my_id and GameData.vs_computer:
		_bot_dealer(dealer, _drop_token)


func _name_of(player_id: int) -> String:
	return str(players.get(player_id, "Player %d" % player_id))


func _movie_of(player_id: int) -> String:
	return str(movies.get(player_id, players.get(player_id, "Movie")))


# ================================================================
# DEALER
# ================================================================

func _auto_human_deal(token: int) -> void:
	await get_tree().create_timer(0.8).timeout
	if not is_inside_tree() or token != _drop_token or phase != Phase.DEAL:
		return

	var rounds := randi_range(1, 3)
	for i in range(rounds):
		shuffle_papers.rpc(dealer)
		await get_tree().create_timer(randf_range(0.35, 0.6)).timeout
		if not is_inside_tree() or token != _drop_token or phase != Phase.DEAL:
			return

	_server_drop_all(dealer)


func _arm_dealer_idle(token: int) -> void:
	await get_tree().create_timer(DEAL_IDLE_SECONDS).timeout
	if not is_inside_tree() or token != _drop_token or phase != Phase.DEAL:
		return
	if not multiplayer.is_server():
		return

	if not _drop_shuffled:
		status_label.text = "%s was idle — dealing automatically..." % _name_of(dealer)
		shuffle_papers.rpc(dealer)
		await get_tree().create_timer(0.7).timeout
		if not is_inside_tree() or token != _drop_token or phase != Phase.DEAL:
			return

	_server_drop_all(dealer)


func _bot_dealer(dealer_id: int, token: int) -> void:
	await get_tree().create_timer(randf_range(0.8, 1.3)).timeout
	if not is_inside_tree() or token != _drop_token or phase != Phase.DEAL:
		return

	var rounds := randi_range(1, 3)
	for i in range(rounds):
		shuffle_papers.rpc(dealer_id)
		await get_tree().create_timer(randf_range(0.4, 0.7)).timeout
		if not is_inside_tree() or token != _drop_token or phase != Phase.DEAL:
			return

	if not multiplayer.is_server():
		return

	_server_drop_all(dealer_id)


func _on_shuffle_pressed() -> void:
	if phase != Phase.DEAL or dealer != my_id:
		return

	_drop_shuffled = true
	drop_button.disabled = false
	hint_label.text = "Shuffle again, or tap DROP to throw every paper onto the table."

	if multiplayer.is_server():
		shuffle_papers.rpc(my_id)
	else:
		request_shuffle.rpc_id(1, my_id)


@rpc("any_peer", "reliable")
func request_shuffle(player_id: int) -> void:
	if not multiplayer.is_server() or phase != Phase.DEAL:
		return
	if player_id != dealer or multiplayer.get_remote_sender_id() != player_id:
		return
	shuffle_papers.rpc(player_id)


@rpc("authority", "call_local", "reliable")
func shuffle_papers(player_id: int) -> void:
	_drop_shuffled = true
	shuffle_count += 1
	status_label.text = "%s shuffles the papers... (%d)" % [_name_of(player_id), shuffle_count]
	AudioDirector.play_sfx("deal")
	_play_shuffle_stack()

	if player_id == my_id:
		drop_button.disabled = false
		hint_label.text = "Shuffle again, or tap DROP to throw every paper onto the table."

	if multiplayer.is_server():
		_shuffle_reaction(player_id)


func _shuffle_reaction(dealer_id: int) -> void:
	if not multiplayer.is_server() or players.size() < 2:
		return

	var others: Array[int] = []
	for key in order:
		var id := int(key)
		if id != dealer_id:
			others.append(id)
	if others.is_empty():
		return

	var reactor := int(others.pick_random())
	var emoji := str(REACTIONS.pick_random())
	await get_tree().create_timer(randf_range(0.25, 0.65)).timeout
	if not is_inside_tree() or phase != Phase.DEAL:
		return
	broadcast_reaction.rpc(emoji, reactor)


func _play_shuffle_stack() -> void:
	var area := paper_container.size
	if area.x < 80.0 or area.y < 80.0:
		return

	var center := area * 0.5
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.937, 0.906, 0.824)
	style.set_corner_radius_all(6)
	style.set_border_width_all(2)
	style.border_color = Color(0.788, 0.725, 0.561)

	for i in range(4):
		var rect := Panel.new()
		rect.add_theme_stylebox_override("panel", style)
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rect.custom_minimum_size = Vector2(54, 72)
		rect.size = Vector2(54, 72)
		rect.pivot_offset = Vector2(27, 36)
		rect.position = center - Vector2(27, 36) + Vector2(0.0, float(i) * 4.0)
		rect.rotation = deg_to_rad(-10.0 + float(i) * 7.0)
		rect.z_index = 80
		paper_container.add_child(rect)

		var tween: Tween = rect.create_tween()
		tween.tween_interval(0.04 * float(i))
		tween.tween_property(rect, "rotation", deg_to_rad(12.0), 0.07)
		tween.tween_property(rect, "rotation", deg_to_rad(-12.0), 0.09)
		tween.tween_property(rect, "rotation", deg_to_rad(0.0), 0.09)
		tween.tween_interval(0.05)
		tween.tween_property(rect, "modulate:a", 0.0, 0.14)
		tween.tween_callback(rect.queue_free)


func _on_drop_pressed() -> void:
	if phase != Phase.DEAL or not _drop_shuffled or _drop_busy:
		return
	if dealer != my_id:
		return

	shuffle_button.disabled = true
	drop_button.disabled = true

	if multiplayer.is_server():
		_server_drop_all(my_id)
	else:
		request_drop.rpc_id(1, my_id)


@rpc("any_peer", "reliable")
func request_drop(player_id: int) -> void:
	if not multiplayer.is_server() or phase != Phase.DEAL:
		return
	if player_id != dealer or multiplayer.get_remote_sender_id() != player_id:
		return
	_server_drop_all(player_id)


func _server_drop_all(player_id: int) -> void:
	if not multiplayer.is_server() or phase != Phase.DEAL:
		return
	if player_id != dealer or _drop_busy:
		return

	_drop_busy = true
	_drop_token += 1

	papers_dropped.rpc(paper_total, player_id)

	await get_tree().create_timer(0.55).timeout
	if not is_inside_tree():
		return

	start_picking.rpc()


@rpc("authority", "call_local", "reliable")
func papers_dropped(count: int, player_id: int) -> void:
	_clear_table()

	for i in range(count):
		_spawn_table_card(i)

	status_label.text = "%s throws all %d papers onto the table!" % [_name_of(player_id), count]
	hint_label.text = "Get ready to pick 3 papers."
	AudioDirector.play_sfx("deal")


func _spawn_table_card(paper_id: int) -> void:
	var card := MovieCard.new()
	card.card_id = paper_id
	card.set_face(false)
	card.pressed.connect(_on_table_card_pressed.bind(paper_id))
	paper_container.add_child(card)
	table_cards[paper_id] = card
	_place_table_card(card, paper_id)
	_drop_table_card(card, paper_id)


func _drop_table_card(card: Button, paper_id: int) -> void:
	# Drop the paper from above the table, then let it settle.
	var home: Vector2 = card.get_meta("home", card.position)
	var final_rotation := card.rotation
	var fall := _table_area().y + card.size.y

	card.position = home + Vector2(randf_range(-70.0, 70.0), -fall)
	card.rotation = final_rotation + deg_to_rad(randf_range(-35.0, 35.0))
	card.scale = Vector2(0.92, 0.92)
	card.modulate.a = 0.0

	var tween := card.create_tween()
	tween.tween_interval(0.025 * float(paper_id))
	tween.set_parallel(true)
	tween.set_trans(Tween.TRANS_BACK)
	tween.set_ease(Tween.EASE_OUT)
	tween.tween_property(card, "position", home, 0.55)
	tween.tween_property(card, "rotation", final_rotation, 0.45)
	tween.tween_property(card, "modulate:a", 1.0, 0.14)
	tween.tween_property(card, "scale", Vector2.ONE, 0.4)


func _table_area() -> Vector2:
	var area := paper_container.size
	if area.x < 80.0 or area.y < 80.0:
		area = Vector2(842.0, 320.0)
	return area


func _card_size_for(count: int) -> Vector2:
	var area := _table_area()
	var cols := int(ceil(sqrt(float(count) * 1.5)))
	cols = clampi(cols, 2, 8)
	var rows := int(ceil(float(count) / float(cols)))
	var cell := Vector2(area.x / float(cols), area.y / float(rows))
	var width := minf(cell.x * 0.80, cell.y * 0.90 / 1.33)
	width = clampf(width, 44.0, 112.0)
	return Vector2(width, width * 1.33)


func _rotated_half_extents(card_size: Vector2, rotation_rad: float) -> Vector2:
	var c := absf(cos(rotation_rad))
	var s := absf(sin(rotation_rad))
	return Vector2(
		c * card_size.x * 0.5 + s * card_size.y * 0.5,
		s * card_size.x * 0.5 + c * card_size.y * 0.5
	)


func _place_table_card(card: Button, paper_id: int) -> void:
	var area := _table_area()
	var card_size := _card_size_for(paper_total)
	var rotation_rad := deg_to_rad(randf_range(-90.0, 90.0))
	var half := _rotated_half_extents(card_size, rotation_rad)
	var margin := 6.0

	var boxes: Array[Rect2] = []
	for other in table_cards.values():
		if other == card or not is_instance_valid(other):
			continue
		var other_rot := deg_to_rad(float(other.get_meta("rot", 0.0)))
		var other_half := _rotated_half_extents(other.size, other_rot)
		var other_home: Vector2 = other.get_meta("home", other.position)
		boxes.append(Rect2(other_home + other.size * 0.5 - other_half, other_half * 2.0))

	var best_center := area * 0.5
	var best_gap := -9999.0

	# Papers are thrown into an oval on the round table, never a neat row.
	var limit_x := maxf(1.0, area.x * 0.5 - half.x - margin)
	var limit_y := maxf(1.0, area.y * 0.5 - half.y - margin)
	var oval_center := area * 0.5

	for attempt in range(120):
		var angle := randf() * TAU
		var spread := sqrt(randf())
		var center := oval_center + Vector2(
			cos(angle) * spread * limit_x,
			sin(angle) * spread * limit_y
		)
		var gap := 9999.0
		for box in boxes:
			var dx := absf(center.x - box.get_center().x) - (half.x + box.size.x * 0.5)
			var dy := absf(center.y - box.get_center().y) - (half.y + box.size.y * 0.5)
			gap = minf(gap, maxf(dx, dy))
		if gap > best_gap:
			best_gap = gap
			best_center = center
		if gap > 6.0:
			break

	card.custom_minimum_size = card_size
	card.size = card_size
	card.pivot_offset = card_size * 0.5
	card.set_meta("rot", rad_to_deg(rotation_rad))
	card.set_meta("home", best_center - card_size * 0.5)
	card.position = best_center - card_size * 0.5
	card.rotation = rotation_rad
	card.set_meta("layer", 10 + paper_id)
	card.z_index = 10 + paper_id


func _on_table_resized() -> void:
	if phase != Phase.PICK or table_cards.is_empty():
		return
	# Keep landed papers inside the table when the layout changes.
	for card in table_cards.values():
		if not is_instance_valid(card):
			continue
		var area := _table_area()
		var half := _rotated_half_extents(card.size, card.rotation)
		card.position.x = clampf(card.position.x, half.x, maxf(half.x, area.x - half.x))
		card.position.y = clampf(card.position.y, half.y, maxf(half.y, area.y - half.y))


# ================================================================
# PICKING
# ================================================================

@rpc("authority", "call_local", "reliable")
func start_picking() -> void:
	phase = Phase.PICK
	_pick_token += 1
	_pick_finishing = false
	drop_bar.visible = false
	available.clear()

	for i in range(paper_total):
		available.append(i)

	for id in order:
		pick_counts[id] = 0
		hand_counts[id] = 0

	status_label.text = "Pick 3 papers — first tap wins!"
	hint_label.text = "Tap a folded paper to add it to your hand."
	role_value_label.text = "0 / 3"
	role_hint.text = "You need 3 papers before the passing starts."

	for card in table_cards.values():
		if is_instance_valid(card):
			card.disabled = false

	AudioDirector.play_music("tension")
	_render_all()

	if multiplayer.is_server():
		_bot_pick_loop(_pick_token)
		_arm_pick_idle(_pick_token)


func _on_table_card_pressed(paper_id: int) -> void:
	if phase != Phase.PICK:
		return
	if int(pick_counts.get(my_id, 0)) >= PICK_TARGET:
		status_label.text = "You already have 3 papers. Wait for the others."
		return

	if multiplayer.is_server():
		_server_pick(my_id, paper_id)
	else:
		request_pick.rpc_id(1, paper_id)


@rpc("any_peer", "reliable")
func request_pick(paper_id: int) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	_server_pick(sender, paper_id)


func _server_pick(player_id: int, paper_id: int) -> void:
	if phase != Phase.PICK or not multiplayer.is_server():
		return
	if not players.has(player_id):
		return
	if not hands.has(player_id):
		hands[player_id] = []
	if hands[player_id].size() >= PICK_TARGET:
		return
	if not available.has(paper_id):
		return

	available.erase(paper_id)
	hands[player_id].append(paper_id)

	paper_history[paper_id] = [player_id]

	paper_picked.rpc(paper_id, player_id, str(hidden_names.get(paper_id, "?")))

	if _all_picked() and not _pick_finishing:
		_pick_finishing = true
		await get_tree().create_timer(0.45).timeout
		if is_inside_tree() and phase == Phase.PICK:
			start_trading.rpc(dealer)


func _all_picked() -> bool:
	for id in order:
		if hands.get(id, []).size() < PICK_TARGET:
			return false
	return true


@rpc("authority", "call_local", "reliable")
func paper_picked(paper_id: int, player_id: int, movie: String) -> void:
	var card: Variant = table_cards.get(paper_id, null)
	table_cards.erase(paper_id)
	if card is Button and is_instance_valid(card):
		card.disabled = true
		var tween: Tween = card.create_tween()
		tween.tween_property(card, "modulate:a", 0.0, 0.14)
		tween.parallel().tween_property(card, "scale", Vector2(0.7, 0.7), 0.14)
		tween.tween_callback(card.queue_free)

	pick_counts[player_id] = int(pick_counts.get(player_id, 0)) + 1
	hand_counts[player_id] = int(pick_counts.get(player_id, 0))

	if player_id == my_id:
		my_hand.append(paper_id)
		my_movies[paper_id] = movie
		_rebuild_hand()
		role_value_label.text = _movie_of(my_id).to_upper()
		status_label.text = "Picked %d of 3 papers." % my_hand.size()
		hint_label.text = "Tap another folded paper." if my_hand.size() < PICK_TARGET else "Waiting for the other players..."
		role_hint.text = _hand_summary()
		AudioDirector.play_sfx("reveal")
	else:
		status_label.text = "%s picks a paper." % _name_of(player_id)

	_render_all()


func _arm_pick_idle(token: int) -> void:
	await get_tree().create_timer(PICK_IDLE_SECONDS).timeout
	if not is_inside_tree() or token != _pick_token or phase != Phase.PICK:
		return
	if not multiplayer.is_server():
		return

	status_label.text = "Picking automatically for the table..."
	for id in order:
		while hands.get(id, []).size() < PICK_TARGET and not available.is_empty():
			_server_pick(id, available.pick_random())
			await get_tree().create_timer(0.2).timeout


func _bot_pick_loop(token: int) -> void:
	await get_tree().create_timer(1.0).timeout

	while is_inside_tree() and token == _pick_token and phase == Phase.PICK:
		var waiting: Array[int] = []
		for id in order:
			if id != my_id and hands.get(id, []).size() < PICK_TARGET:
				waiting.append(id)

		if waiting.is_empty() or available.is_empty():
			return

		var bot_id: int = waiting.pick_random()
		_server_pick(bot_id, available.pick_random())
		await get_tree().create_timer(randf_range(0.35, 0.9)).timeout


# ================================================================
# TRADING
# ================================================================

@rpc("authority", "call_local", "reliable")
func start_trading(dealer_id: int) -> void:
	phase = Phase.TRADE
	cycle = 0
	cycle_complete = false
	passes_this_cycle.clear()
	_pick_token += 1
	_pass_token += 1
	_bot_set_pending.clear()
	last_received.clear()
	_stall_cycles = 0
	race_winner = -1

	for id in order:
		hand_counts[id] = 3

	turn_id = dealer_id

	drop_bar.visible = false
	set_bar.visible = true

	if my_id == dealer_id:
		status_label.text = "The passing starts with you — choose a paper."
	else:
		status_label.text = "%s starts the passing." % _name_of(dealer_id)

	hint_label.text = "Tap one of your papers to pass it to the next player."
	AudioDirector.play_music("game")
	UpdateSetButton()
	_render_all()

	if multiplayer.is_server():
		_begin_server_turn()


func _active_ids() -> Array[int]:
	var result: Array[int] = []
	for id in order:
		if not claimed.has(id):
			result.append(id)
	return result


func _next_active(from_id: int) -> int:
	var idx := order.find(from_id)
	if idx < 0:
		return from_id

	for step in range(1, order.size() + 1):
		var candidate := int(order[(idx + step) % order.size()])
		if not claimed.has(candidate):
			return candidate

	return from_id


func _begin_server_turn() -> void:
	if not multiplayer.is_server() or phase != Phase.TRADE:
		return

	if claimed.has(turn_id) or not players.has(turn_id):
		turn_id = _next_active(turn_id)

	_pass_token += 1
	var token := _pass_token

	turn_changed.rpc(turn_id, cycle, cycle_complete, hand_counts.duplicate())

	if turn_id != my_id and GameData.vs_computer and cycle_complete and _hand_is_set(turn_id):
		# Never make a bot pass away a finished set.
		_bot_set_pending[turn_id] = true
		_bot_claim(turn_id)
		return

	if turn_id != my_id and GameData.vs_computer:
		_bot_pass(turn_id, token)
	elif turn_id == my_id:
		_arm_turn_idle(token)

	_bot_check_sets()


@rpc("authority", "call_local", "reliable")
func turn_changed(turn_id_: int, cycle_: int, cycle_complete_: bool, counts: Dictionary) -> void:
	turn_id = turn_id_
	cycle = cycle_
	cycle_complete = cycle_complete_

	for key in counts.keys():
		hand_counts[int(key)] = int(counts[key])

	_update_turn_ui()
	_render_all()


func _update_turn_ui() -> void:
	var is_my_turn := turn_id == my_id and not claimed.has(my_id)
	var next_id := _next_active(turn_id)

	if claimed.has(my_id):
		status_label.text = "You called SET — waiting for the table."
		hint_label.text = "Watch the others race for the remaining places."
	elif is_my_turn:
		status_label.text = "Your turn — pass one paper to %s." % _name_of(next_id)
		if cycle_complete:
			hint_label.text = "Keep %s. Tap a paper to pass it, or shout SET at 3." % _movie_of(my_id)
		else:
			hint_label.text = "Keep %s. Tap another paper to pass it." % _movie_of(my_id)
	else:
		status_label.text = "%s is choosing a paper to pass..." % _name_of(turn_id)
		hint_label.text = "Wait for your turn. First to collect 3 matching shouts SET."

	role_hint.text = _hand_summary()
	_rebuild_hand()
	UpdateSetButton()


func UpdateSetButton() -> void:
	if phase == Phase.RACE:
		set_bar.visible = true
		if claimed.has(my_id):
			set_button.disabled = true
			var my_place := claims.find(my_id) + 1
			if my_id == race_winner:
				set_button.text = "✓  SET!  PLACE #1"
			else:
				set_button.text = "✓  PLACED #%d" % my_place
		else:
			set_button.disabled = false
			set_button.text = "🖐  TOUCH %s'S HAND!" % _name_of(race_winner).to_upper()
		return

	if phase != Phase.TRADE:
		set_bar.visible = false
		return

	set_bar.visible = true
	var is_set := _hand_is_set(my_id)

	if claimed.has(my_id):
		set_button.disabled = true
		set_button.text = "✓  SET CLAIMED"
		return

	if not is_set:
		set_button.disabled = true
		set_button.text = "🖐  SET!  (need 3 of a kind)"
	elif not cycle_complete:
		set_button.disabled = true
		set_button.text = "🖐  SET!  (opens after 1 cycle)"
	elif turn_id != my_id:
		set_button.disabled = false
		set_button.text = "🖐  SHOUT SET!"
	else:
		set_button.disabled = false
		set_button.text = "🖐  SHOUT SET!"


func _on_hand_card_pressed(paper_id: int) -> void:
	if phase != Phase.TRADE:
		return
	if claimed.has(my_id):
		status_label.text = "You already called SET."
		return
	if turn_id != my_id:
		status_label.text = "Wait — it is %s's turn to pass." % _name_of(turn_id)
		return

	if multiplayer.is_server():
		_server_pass(my_id, paper_id)
	else:
		request_pass.rpc_id(1, paper_id)


@rpc("any_peer", "reliable")
func request_pass(paper_id: int) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	_server_pass(sender, paper_id)


func _server_pass(player_id: int, paper_id: int) -> void:
	if not multiplayer.is_server() or phase != Phase.TRADE:
		return
	if player_id != turn_id or claimed.has(player_id):
		return
	if not hands.has(player_id) or not hands[player_id].has(paper_id):
		return

	var to_id := _next_active(player_id)
	if to_id == player_id:
		return

	hands[player_id].erase(paper_id)
	if not hands.has(to_id):
		hands[to_id] = []
	hands[to_id].append(paper_id)

	if not paper_history.has(paper_id):
		paper_history[paper_id] = []
	var _holders: Array = paper_history[paper_id]
	if _holders.is_empty() or int(_holders[_holders.size() - 1]) != to_id:
		_holders.append(to_id)
	paper_history[paper_id] = _holders

	var movie := str(hidden_names.get(paper_id, "?"))

	last_received[to_id] = paper_id

	paper_passed.rpc(paper_id, player_id, to_id, movie)

	passes_this_cycle[player_id] = true

	var active := _active_ids()
	var all_passed := true
	for id in active:
		if not passes_this_cycle.has(id):
			all_passed = false
			break

	if all_passed:
		cycle += 1
		cycle_complete = true
		passes_this_cycle.clear()
		# No SET during a whole cycle means the table may be shuffling the
		# same papers in circles. Bots become less predictable to break it.
		_stall_cycles += 1

	turn_id = _next_active(player_id)
	_begin_server_turn()


@rpc("authority", "call_local", "reliable")
func paper_passed(paper_id: int, from_id: int, to_id: int, movie: String) -> void:
	hand_counts[from_id] = maxi(int(hand_counts.get(from_id, 3)) - 1, 0)
	hand_counts[to_id] = int(hand_counts.get(to_id, 3)) + 1

	if from_id == my_id:
		my_hand.erase(paper_id)
		my_movies.erase(paper_id)
	elif to_id == my_id:
		my_hand.append(paper_id)
		my_movies[paper_id] = movie

	status_label.text = "%s passes a paper to %s." % [_name_of(from_id), _name_of(to_id)]
	AudioDirector.play_sfx("deal")

	if from_id == my_id or to_id == my_id:
		role_hint.text = _hand_summary()
		_rebuild_hand()
		UpdateSetButton()
	else:
		_render_all()


func _bot_pass(bot_id: int, token: int) -> void:
	await get_tree().create_timer(randf_range(0.7, 1.3)).timeout
	if not is_inside_tree() or token != _pass_token or phase != Phase.TRADE:
		return
	if turn_id != bot_id or not multiplayer.is_server():
		return
	if not hands.has(bot_id) or hands[bot_id].is_empty():
		return

	var paper_id: int = _bot_choose_pass(bot_id)
	_server_pass(bot_id, paper_id)


func _bot_choose_pass(bot_id: int) -> int:
	var hand: Array = hands.get(bot_id, [])
	if hand.is_empty():
		return -1

	# Keep papers carrying your own movie and send everything else onward.
	var target := _movie_of(bot_id)
	var foreign: Array[int] = []
	var all_ids: Array[int] = []

	for paper_id in hand:
		var pid := int(paper_id)
		all_ids.append(pid)
		var movie := str(hidden_names.get(pid, "?"))
		if movie != target:
			foreign.append(pid)

	var pool: Array[int] = foreign.duplicate()
	if pool.is_empty():
		pool = all_ids.duplicate()

	# Never bounce the paper you just received straight back: with two active
	# players that becomes an endless ping-pong.
	var last_id := int(last_received.get(bot_id, -1))
	if pool.size() > 1 and pool.has(last_id):
		var filtered: Array[int] = []
		for pid in pool:
			if pid != last_id:
				filtered.append(pid)
		pool = filtered

	# If a full cycle has gone by without a SET, bluff: sometimes move a
	# paper from your own title so the missing copies change hands.
	if _stall_cycles >= 2 and randf() < 0.45:
		pool = all_ids.duplicate()

	if pool.is_empty():
		return int(hand[0])

	# Prefer the title we hold the fewest of, so pairs can still grow.
	var counts: Dictionary = {}
	for paper_id in hand:
		var movie := str(hidden_names.get(int(paper_id), "?"))
		counts[movie] = int(counts.get(movie, 0)) + 1

	var best_paper: int = pool[0]
	var best_count := 99
	for paper_id in pool:
		var movie := str(hidden_names.get(int(paper_id), "?"))
		var count := int(counts.get(movie, 1))
		if count < best_count:
			best_count = count
			best_paper = paper_id

	return best_paper


func _arm_turn_idle(token: int) -> void:
	await get_tree().create_timer(TURN_IDLE_SECONDS).timeout
	if not is_inside_tree() or token != _pass_token or phase != Phase.TRADE:
		return
	if turn_id != my_id or claimed.has(my_id):
		return
	if my_hand.is_empty():
		return

	if multiplayer.is_server():
		_server_pass(my_id, my_hand[0])
	else:
		request_pass.rpc_id(1, my_hand[0])


# ================================================================
# SET CLAIMING
# ================================================================

func _hand_is_set(player_id: int) -> bool:
	var ids: Array = []
	if player_id == my_id:
		ids = my_hand
	else:
		ids = hands.get(player_id, [])

	if ids.size() < 3:
		return false

	var target := _movie_of(player_id)
	if target.is_empty():
		return false

	# A hand may briefly hold four papers while the table is passing. Three
	# papers of the player's own movie are enough to shout SET; the extra
	# paper is sent on to the next player when the claim is made.
	var matches := 0
	for paper_id in ids:
		var movie := ""
		if player_id == my_id:
			movie = str(my_movies.get(int(paper_id), "?"))
		else:
			movie = str(hidden_names.get(int(paper_id), "?"))
		if movie == target:
			matches += 1

	return matches >= 3


func _on_set_button_pressed() -> void:
	if phase == Phase.RACE:
		_on_touch_pressed()
		return
	if phase != Phase.TRADE or claimed.has(my_id):
		return
	if not cycle_complete:
		status_label.text = "SET opens after one full exchange cycle."
		return
	if not _hand_is_set(my_id):
		status_label.text = "You need 3 papers with the same movie."
		return

	set_button.disabled = true

	if multiplayer.is_server():
		_server_claim(my_id)
	else:
		request_set.rpc_id(1)


@rpc("any_peer", "reliable")
func request_set() -> void:
	if not multiplayer.is_server() or phase != Phase.TRADE:
		return
	var sender := multiplayer.get_remote_sender_id()
	_server_claim(sender)


func _server_claim(player_id: int) -> void:
	if not multiplayer.is_server() or phase != Phase.TRADE:
		return
	if claimed.has(player_id) or not players.has(player_id):
		return
	if not cycle_complete:
		return
	if not _hand_is_set(player_id):
		return

	# The FIRST valid SET ends the trading. There is no second set to collect.
	var points := 100 * order.size()

	print("SET! ", _name_of(player_id), " place 1 +", points)

	# Keep only the three papers of the player's own movie. Any extra paper
	# (a transient fourth) travels on to the next active player first.
	_eject_extra_papers(player_id)

	race_winner = player_id
	_stall_cycles = 0
	set_claimed.rpc(player_id, 1, points)
	_begin_race(player_id)


@rpc("authority", "call_local", "reliable")
func set_claimed(player_id: int, place: int, points: int) -> void:
	claimed[player_id] = true
	claimed[player_id] = true
	if not claims.has(player_id):
		claims.append(player_id)

	round_gain[player_id] = int(round_gain.get(player_id, 0)) + points
	player_scores[player_id] = int(player_scores.get(player_id, 0)) + points

	if place == 1:
		if player_id == my_id:
			status_label.text = "You called SET! Place #1 — +%d points." % points
			hint_label.text = "The others must touch your hand. Their order sets the places."
			role_value_label.text = "SET!"
			role_value_label.add_theme_color_override("font_color", UITheme.SUCCESS)
			role_hint.text = "You collected 3 × %s." % _hand_summary_name()
			AudioDirector.play_sfx("win")
			_build_hand_cards(true)
		else:
			status_label.text = "%s shouts SET! Place #1 (+%d)." % [_name_of(player_id), points]
			AudioDirector.play_sfx("reveal")
	else:
		if player_id == my_id:
			status_label.text = "You touched in! Place #%d — +%d points." % [place, points]
			hint_label.text = "Your hand is on the stack. Watch the rest of the race."
			role_value_label.text = "PLACE #%d" % place
			role_value_label.add_theme_color_override("font_color", UITheme.SUCCESS)
			role_hint.text = "Touch order: %s." % _race_order_text()
			_build_hand_cards(true)
			AudioDirector.play_sfx("win")
		else:
			status_label.text = "%s touches in — place #%d (+%d)." % [_name_of(player_id), place, points]
			AudioDirector.play_sfx("reaction")

	UpdateSetButton()
	_update_score()
	_render_all()
	_update_standings()


func _race_order_text() -> String:
	var parts: Array[String] = []
	for key in claims:
		parts.append("%s #%d" % [_name_of(int(key)), parts.size() + 1])
	return " → ".join(parts)


func _eject_extra_papers(player_id: int) -> void:
	if not multiplayer.is_server() or not hands.has(player_id):
		return

	var target := _movie_of(player_id)
	var keep: Array[int] = []
	var extras: Array[int] = []

	for paper_id in hands[player_id]:
		var pid := int(paper_id)
		var movie := str(hidden_names.get(pid, "?"))
		if movie == target and keep.size() < 3:
			keep.append(pid)
		else:
			extras.append(pid)

	for pid in extras:
		var to_id := _next_active(player_id)
		if to_id == player_id:
			return

		hands[player_id].erase(pid)
		if not hands.has(to_id):
			hands[to_id] = []
		hands[to_id].append(pid)

		if not paper_history.has(pid):
			paper_history[pid] = []
		var holders: Array = paper_history[pid]
		if holders.is_empty() or int(holders[holders.size() - 1]) != to_id:
			holders.append(to_id)
		paper_history[pid] = holders

		var movie := str(hidden_names.get(pid, "?"))
		paper_passed.rpc(pid, player_id, to_id, movie)


func _begin_race(winner_id: int) -> void:
	if not multiplayer.is_server():
		return

	phase = Phase.RACE
	_pass_token += 1
	_pick_token += 1
	_race_token += 1
	_bot_set_pending.clear()
	turn_id = -1

	print("RACE! ", _name_of(winner_id), " called SET — everyone touch in!")

	race_started.rpc(winner_id)
	_schedule_bot_touches(_race_token)
	_arm_race_timeout(_race_token)


@rpc("authority", "call_local", "reliable")
func race_started(winner_id: int) -> void:
	race_winner = winner_id
	phase = Phase.RACE
	turn_id = -1
	claimed[winner_id] = true
	if not claims.has(winner_id):
		claims.append(winner_id)

	set_bar.visible = true
	status_label.text = "%s shouts SET! Touch the hand — fastest is place #2." % _name_of(winner_id).to_upper()
	hint_label.text = "Stack your hand on the winner's. Number of touches sets the places."
	AudioDirector.play_sfx("win")
	UpdateSetButton()
	_render_all()


func _on_touch_pressed() -> void:
	if phase != Phase.RACE or claimed.has(my_id):
		return

	set_button.disabled = true
	if multiplayer.is_server():
		_server_touch(my_id)
	else:
		request_touch.rpc_id(1)


@rpc("any_peer", "reliable")
func request_touch() -> void:
	if not multiplayer.is_server() or phase != Phase.RACE:
		return
	_server_touch(multiplayer.get_remote_sender_id())


func _server_touch(player_id: int) -> void:
	if not multiplayer.is_server() or phase != Phase.RACE:
		return
	if claimed.has(player_id) or not players.has(player_id):
		return

	var place := claims.size() + 1
	var points := 100 * (order.size() - place + 1)

	print("TOUCH! ", _name_of(player_id), " place ", place, " +", points)
	set_claimed.rpc(player_id, place, points)

	if claims.size() >= order.size():
		_finish_round()


func _schedule_bot_touches(token: int) -> void:
	if not multiplayer.is_server() or not GameData.vs_computer:
		return

	for key in order:
		var id := int(key)
		if id == my_id or id == race_winner:
			continue
		var delay := randf_range(0.5, 2.8)
		_bot_touch(id, token, delay)


func _bot_touch(bot_id: int, token: int, delay: float) -> void:
	await get_tree().create_timer(delay).timeout
	if not is_inside_tree() or token != _race_token or phase != Phase.RACE:
		return
	_server_touch(bot_id)


func _arm_race_timeout(token: int) -> void:
	await get_tree().create_timer(9.0).timeout
	if not is_inside_tree() or token != _race_token or phase != Phase.RACE:
		return

	for key in order:
		var id := int(key)
		if claimed.has(id):
			continue
		_server_touch(id)
		await get_tree().create_timer(0.15).timeout
		if phase != Phase.RACE:
			return


func _bot_check_sets() -> void:
	if not multiplayer.is_server() or phase != Phase.TRADE or not cycle_complete:
		return

	for id in order:
		if id == my_id or claimed.has(id):
			continue
		if _bot_set_pending.has(id):
			continue
		if _hand_is_set(id):
			_bot_set_pending[id] = true
			_bot_claim(id)


func _bot_claim(bot_id: int) -> void:
	await get_tree().create_timer(randf_range(1.0, 2.6)).timeout
	if not is_inside_tree() or phase != Phase.TRADE:
		return
	if claimed.has(bot_id):
		return
	if not _hand_is_set(bot_id):
		_bot_set_pending.erase(bot_id)
		return
	_server_claim(bot_id)


func _finish_round() -> void:
	if not multiplayer.is_server():
		return

	phase = Phase.END
	_pass_token += 1
	_pick_token += 1
	_talk_token += 1

	var reveals := {}
	var journeys := {}

	for id in order:
		var set_movies: Array[String] = []
		var holders: Array[int] = []
		for paper_id in hands.get(id, []):
			var pid := int(paper_id)
			set_movies.append(str(hidden_names.get(pid, "?")))
			for holder in paper_history.get(pid, []):
				var hid := int(holder)
				if not holders.has(hid):
					holders.append(hid)
		reveals[id] = set_movies
		journeys[id] = holders

	round_finished.rpc(
		claims.duplicate(),
		round_gain.duplicate(),
		player_scores.duplicate(),
		reveals,
		journeys
	)

	_schedule_bot_talk(_talk_token)


@rpc("authority", "call_local", "reliable")
func round_finished(
	final_claims: Array,
	gains: Dictionary,
	scores: Dictionary,
	reveals: Dictionary = {},
	journeys: Dictionary = {}
) -> void:
	phase = Phase.END
	set_bar.visible = false
	drop_bar.visible = false
	_pass_token += 1
	_pick_token += 1

	claims.clear()
	for id in final_claims:
		claims.append(int(id))
		claimed[int(id)] = true

	for key in gains.keys():
		round_gain[int(key)] = int(gains[key])
	for key in scores.keys():
		player_scores[int(key)] = int(scores[key])

	round_reveals.clear()
	for key in reveals.keys():
		round_reveals[int(key)] = reveals[key]
	round_journeys.clear()
	for key in journeys.keys():
		round_journeys[int(key)] = journeys[key]
	talk_used.clear()

	_update_score()
	_render_all()
	_update_standings()
	_check_match_end()

	result_overlay.visible = true
	result_overlay.modulate.a = 0.0
	result_icon.text = "🏆" if match_over else "🎉"
	result_icon.add_theme_color_override("font_color", UITheme.GOLD_LIGHT)
	result_title.text = "MATCH WON!" if match_over else "ROUND COMPLETE!"
	result_title.add_theme_color_override("font_color", UITheme.SUCCESS)

	var order_lines: Array[String] = []
	var place := 1
	for id in claims:
		if place > 3:
			break
		var medal := ""
		if place == 1:
			medal = "🥇"
		elif place == 2:
			medal = "🥈"
		elif place == 3:
			medal = "🥉"
		order_lines.append("%s  [b]%s[/b]  —  [color=#5fd6a3]+%d[/color]" % [
			medal,
			_name_of(int(id)),
			int(round_gain.get(int(id), 0))
		])
		place += 1

	if claims.size() > 3:
		order_lines.append("[color=#a9a4c9]…and %d more — see standings[/color]" % (claims.size() - 3))

	result_body.text = "[center]%s[/center]" % "\n".join(order_lines)

	_build_talk_feed()
	talk_panel.visible = true
	_update_talk_button()

	match_banner.visible = match_over
	if match_over:
		match_banner.text = "🏆  %s WINS THE MATCH!" % _name_of(match_winner_id).to_upper()

	var host := multiplayer.is_server()
	continue_button.visible = host
	continue_button.text = "PLAY AGAIN" if match_over else "NEXT ROUND"
	waiting_label.visible = not host

	AudioDirector.play_sfx("win" if not match_over or match_winner_id == my_id else "lose")
	AudioDirector.play_music("game")

	var tween := create_tween()
	tween.tween_property(result_overlay, "modulate:a", 1.0, 0.22)


# ================================================================
# TABLE TALK  (end-of-round "who had my movie?")
# ================================================================

func _build_talk_feed() -> void:
	talk_feed.clear()
	talk_feed.append_text("[center][color=#a9a4c9]the papers settle — who had what?[/color][/center]\n")

	var place := 1
	for id in claims:
		var pid := int(id)
		var medal := ""
		if place == 1:
			medal = "🥇"
		elif place == 2:
			medal = "🥈"
		elif place == 3:
			medal = "🥉"
		else:
			medal = "%d." % place

		var set_movie := _set_movie_of(pid)

		if place == 1:
			var others := _journey_others(pid)
			talk_feed.append_text("%s  [b]%s[/b] shouted SET — 3 × [b]%s[/b]\n" % [
				medal, _name_of(pid), set_movie
			])
			if others.is_empty():
				talk_feed.append_text("[color=#a9a4c9]      ✋ never left their hands[/color]\n")
			else:
				talk_feed.append_text("[color=#a9a4c9]      ✋ passed through %s[/color]\n" % _join_names(others))
		else:
			var below := int(claims[place - 2])
			talk_feed.append_text("%s  [b]%s[/b] touched in — place #%d, hand on [b]%s[/b]\n" % [
				medal, _name_of(pid), place, _name_of(below)
			])
		place += 1


func _set_movie_of(player_id: int) -> String:
	var titles: Array = round_reveals.get(player_id, [])
	if titles.is_empty():
		return _movie_of(player_id)

	var counts: Dictionary = {}
	for title in titles:
		counts[str(title)] = int(counts.get(str(title), 0)) + 1

	var best := ""
	var best_count := 0
	for title in counts:
		if int(counts[title]) > best_count:
			best_count = int(counts[title])
			best = str(title)

	return best if not best.is_empty() else _movie_of(player_id)


func _journey_others(player_id: int) -> Array[String]:
	var names: Array[String] = []
	for holder in round_journeys.get(player_id, []):
		var hid := int(holder)
		if hid == player_id:
			continue
		names.append(_name_of(hid))
	return names


func _join_names(names: Array[String]) -> String:
	if names.is_empty():
		return ""
	if names.size() == 1:
		return names[0]
	if names.size() == 2:
		return "%s and %s" % [names[0], names[1]]

	var head: Array[String] = []
	for i in range(names.size() - 1):
		head.append(names[i])
	return "%s and %s" % [", ".join(head), names[names.size() - 1]]


func _build_talk_reactions() -> void:
	for child in talk_reactions.get_children():
		talk_reactions.remove_child(child)
		child.queue_free()

	var caption := Label.new()
	caption.text = "REACT"
	caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	caption.add_theme_font_size_override("font_size", 11)
	caption.add_theme_color_override("font_color", UITheme.MUTED)
	talk_reactions.add_child(caption)

	for emoji in REACTIONS:
		var button := Button.new()
		button.text = emoji
		button.theme_type_variation = "EmojiButton"
		button.custom_minimum_size = Vector2(36, 32)
		button.focus_mode = Control.FOCUS_NONE
		button.tooltip_text = str(REACTION_HINTS.get(emoji, "React"))
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.pressed.connect(_on_reaction_pressed.bind(emoji))
		talk_reactions.add_child(button)


func _update_talk_button() -> void:
	if talk_used.has(my_id):
		talk_button.disabled = true
		talk_button.text = "✓  CALLED OUT"
	else:
		talk_button.disabled = false
		talk_button.text = "🎯  WHO HAD MY MOVIE?"


func _on_talk_button_pressed() -> void:
	if phase != Phase.END or talk_used.has(my_id):
		return

	AudioDirector.play_sfx("reaction")

	if multiplayer.is_server():
		_server_talk(my_id)
	else:
		request_talk.rpc_id(1)


@rpc("any_peer", "reliable")
func request_talk() -> void:
	if not multiplayer.is_server() or phase != Phase.END:
		return
	_server_talk(multiplayer.get_remote_sender_id())


func _server_talk(player_id: int) -> void:
	if not multiplayer.is_server() or phase != Phase.END:
		return
	if not players.has(player_id) or talk_used.has(player_id):
		return

	talk_used[player_id] = true
	talk_callout.rpc(player_id)


@rpc("authority", "call_local", "reliable")
func talk_callout(player_id: int) -> void:
	talk_used[player_id] = true

	var set_movie := _set_movie_of(player_id)
	var others := _journey_others(player_id)
	var line := ""

	if others.is_empty():
		line = "kept it all to myself 😅"
	elif others.size() == 1:
		line = "thanks for the paper, %s! 🤝" % others[0]
	else:
		line = "it passed through %s 🤝" % _join_names(others)

	talk_feed.append_text("🎯 [b]%s[/b]: I was chasing [b]%s[/b] — %s\n" % [
		_name_of(player_id), set_movie, line
	])
	_update_talk_button()

	if player_id == my_id:
		AudioDirector.play_sfx("reveal")


func _schedule_bot_talk(token: int) -> void:
	if not multiplayer.is_server() or not GameData.vs_computer:
		return

	var delay := 0.6
	for id in order:
		if id == my_id:
			continue
		delay += randf_range(0.7, 1.2)
		_bot_talk(id, token, delay)


func _bot_talk(bot_id: int, token: int, delay: float) -> void:
	await get_tree().create_timer(delay).timeout
	if not is_inside_tree() or token != _talk_token or phase != Phase.END:
		return
	_server_talk(bot_id)


func _hand_summary_name() -> String:
	if my_hand.is_empty():
		return "nothing"
	return str(my_movies.get(int(my_hand[0]), "?"))


func _hand_summary() -> String:
	if phase == Phase.RACE:
		if claimed.has(my_id):
			return "PLACE #%d  ·  hand on the stack" % (claims.find(my_id) + 1)
		return "Touch the winner's hand — fastest gets the next place."

	if my_hand.is_empty():
		return "No papers yet."

	var target := _movie_of(my_id)
	var have := 0

	for paper_id in my_hand:
		if str(my_movies.get(int(paper_id), "?")) == target:
			have += 1

	if have >= 3:
		return "SET READY — 3 × %s!" % target

	if phase == Phase.PICK:
		return "%d / 3 papers picked" % my_hand.size()

	return "Your movie: %s  ·  %d/3 collected  ·  %d papers" % [target, have, my_hand.size()]


# ================================================================
# NEXT ROUND / MATCH
# ================================================================

func _on_continue_button_pressed() -> void:
	if not multiplayer.is_server():
		return

	if match_over:
		start_new_match.rpc()
	else:
		start_next_round.rpc(round_number + 1)


@rpc("authority", "call_local", "reliable")
func start_new_match() -> void:
	for id in order:
		player_scores[id] = 0
	round_gain.clear()
	match_over = false
	match_winner_id = -1
	match_banner.visible = false
	start_next_round(1)


@rpc("authority", "call_local", "reliable")
func start_next_round(new_round: int) -> void:
	round_number = new_round
	result_overlay.visible = false
	talk_panel.visible = false
	talk_feed.clear()
	talk_used.clear()
	_talk_token += 1
	match_banner.visible = false
	match_over = false
	match_winner_id = -1
	standings_label.text = ""
	_update_score()
	_render_all()

	if multiplayer.is_server():
		_server_start_round()


func _check_match_end() -> void:
	match_over = false
	match_winner_id = -1

	for id in order:
		var score := int(player_scores.get(id, 0))
		if score < MATCH_TARGET:
			continue
		if match_winner_id < 0 or score > int(player_scores.get(match_winner_id, 0)):
			match_winner_id = id

	if match_winner_id >= 0:
		match_over = true


# ================================================================
# UI
# ================================================================

func _rebuild_hand() -> void:
	_build_hand_cards(false)


func _build_hand_cards(locked: bool) -> void:
	_clear_hand()

	var can_pass := phase == Phase.TRADE and turn_id == my_id and not claimed.has(my_id) and not locked

	for paper_id in my_hand:
		var card := MovieCard.new()
		card.card_id = int(paper_id)
		card.set_movie(str(my_movies.get(int(paper_id), "?")))
		card.custom_minimum_size = Vector2(116, 154)
		card.selected = can_pass
		card.disabled = not can_pass
		if can_pass:
			card.pressed.connect(_on_hand_card_pressed.bind(int(paper_id)))
		hand_bar.add_child(card)

	UpdateSetButton()


func _clear_hand() -> void:
	for child in hand_bar.get_children():
		hand_bar.remove_child(child)
		child.queue_free()


func _clear_table() -> void:
	for child in paper_container.get_children():
		paper_container.remove_child(child)
		child.queue_free()
	table_cards.clear()


func _render_all() -> void:
	_render_players()
	_update_score()
	role_hint.text = _hand_summary()


func _render_players() -> void:
	var counts: Dictionary = {}

	var lines := ""
	for id in order:
		var display := _name_of(id)
		if id == my_id:
			display += "  (you)"
		display += "  [color=#a9a4c9]🎬 %s[/color]" % _movie_of(id)

		var color := UITheme.GOLD_LIGHT if id == my_id else UITheme.CREAM
		var suffix := ""

		if claims.has(id):
			var place := claims.find(id) + 1
			if id == race_winner:
				suffix = "  [color=#5fd6a3]✓ SET #1[/color]"
			else:
				suffix = "  [color=#ffd479]🖐 #%d[/color]" % place
		elif phase == Phase.TRADE:
			suffix = "  [color=#a9a4c9]%d papers[/color]" % int(hand_counts.get(id, 3))
			if id == turn_id:
				suffix += "  [color=#ffd479]➜[/color]"
		elif phase == Phase.PICK:
			suffix = "  [color=#a9a4c9]%d/3 picked[/color]" % int(pick_counts.get(id, 0))

		lines += "[color=#%s]%s[/color]%s\n" % [color.to_html(false), display, suffix]

	if lines.is_empty():
		lines = "[color=#a9a4c9]Waiting for players...[/color]"

	players_label.text = lines
	player_count_label.text = "%d / %d PLAYERS" % [order.size(), GameData.MAX_PLAYERS]

	if phase == Phase.TRADE:
		var next_id := _next_active(turn_id)
		hint_label.text = "Passing to %s. First to 3 matching papers calls SET." % _name_of(next_id)
	elif phase == Phase.RACE:
		hint_label.text = "Touch the winner's hand! First touch takes place #2."
	elif phase == Phase.PICK:
		hint_label.text = "Pick 3 papers. First tap wins."


func _update_score() -> void:
	score_label.text = str(int(player_scores.get(my_id, 0)))


func _update_standings() -> void:
	var ids := order.duplicate()
	ids.sort_custom(_score_sort)

	var lines: Array[String] = []
	lines.append("[center][color=#a9a4c9][font_size=13]T A B L E   S T A N D I N G S[/font_size][/color][/center]")

	var place := 0
	var last_score := -1

	for i in ids.size():
		var id := int(ids[i])
		var score := int(player_scores.get(id, 0))

		if score != last_score:
			place = i + 1
			last_score = score

		var medal := ""
		if place == 1:
			medal = "🥇"
		elif place == 2:
			medal = "🥈"
		elif place == 3:
			medal = "🥉"
		else:
			medal = "%d." % place

		var display := _name_of(id)
		if id == my_id:
			display += " (you)"

		var name_color := UITheme.GOLD_LIGHT if place == 1 else UITheme.CREAM
		if id == my_id and place != 1:
			name_color = UITheme.SUCCESS

		var gained := int(round_gain.get(id, 0))
		var gain_text := ""
		if gained > 0:
			gain_text = "  [color=#5fd6a3]+%d[/color]" % gained

		lines.append("%s  [color=#%s]%s[/color]   [color=#a9a4c9]%d pts[/color]%s" % [
			medal,
			name_color.to_html(false),
			display,
			score,
			gain_text
		])

	if lines.size() <= 1:
		standings_label.text = ""
		return

	standings_label.text = "\n".join(lines)


func _score_sort(a, b) -> bool:
	var score_a := int(player_scores.get(int(a), 0))
	var score_b := int(player_scores.get(int(b), 0))
	if score_a == score_b:
		return int(a) < int(b)
	return score_a > score_b


# ================================================================
# REACTIONS
# ================================================================

func _build_reaction_bar() -> void:
	for child in reaction_bar.get_children():
		reaction_bar.remove_child(child)
		child.queue_free()

	var caption := Label.new()
	caption.text = "REACT"
	caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	caption.add_theme_font_size_override("font_size", 11)
	caption.add_theme_color_override("font_color", UITheme.MUTED)
	reaction_bar.add_child(caption)

	for emoji in REACTIONS:
		var button := Button.new()
		button.text = emoji
		button.theme_type_variation = "EmojiButton"
		button.custom_minimum_size = Vector2(42, 40)
		button.focus_mode = Control.FOCUS_NONE
		button.tooltip_text = str(REACTION_HINTS.get(emoji, "React"))
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.pressed.connect(_on_reaction_pressed.bind(emoji))
		reaction_bar.add_child(button)


func _on_reaction_pressed(emoji: String) -> void:
	if not REACTIONS.has(emoji):
		return

	AudioDirector.play_sfx("reaction")

	if multiplayer.is_server():
		broadcast_reaction.rpc(emoji, my_id)
	else:
		request_reaction.rpc_id(1, emoji)


@rpc("any_peer", "reliable")
func request_reaction(emoji: String) -> void:
	if not multiplayer.is_server():
		return
	if not REACTIONS.has(emoji):
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender <= 0:
		return
	broadcast_reaction.rpc(emoji, sender)


@rpc("authority", "call_local", "reliable")
func broadcast_reaction(emoji: String, player_id: int) -> void:
	_show_reaction(player_id, emoji)


func _show_reaction(player_id: int, emoji: String) -> void:
	reaction_emoji.text = emoji
	reaction_name.text = "%s reacted" % _name_of(player_id)

	if phase == Phase.END and talk_panel.visible:
		talk_feed.append_text("%s  [b]%s[/b] reacted\n" % [emoji, _name_of(player_id)])

	if _reaction_tween and _reaction_tween.is_valid():
		_reaction_tween.kill()

	reaction_toast.visible = true
	reaction_toast.modulate.a = 0.0

	var emoji_tween := create_tween()
	emoji_tween.set_trans(Tween.TRANS_BACK)
	emoji_tween.set_ease(Tween.EASE_OUT)
	reaction_emoji.pivot_offset = reaction_emoji.size * 0.5
	reaction_emoji.scale = Vector2(0.4, 0.4)
	emoji_tween.tween_property(reaction_emoji, "scale", Vector2.ONE, 0.35)

	_reaction_tween = create_tween()
	_reaction_tween.tween_property(reaction_toast, "modulate:a", 1.0, 0.15)
	_reaction_tween.tween_interval(1.8)
	_reaction_tween.tween_property(reaction_toast, "modulate:a", 0.0, 0.35)
	_reaction_tween.tween_callback(func() -> void: reaction_toast.visible = false)


# ================================================================
# MISC
# ================================================================

func _on_server_disconnected() -> void:
	get_tree().change_scene_to_file(LOBBY_SCENE)


func _leave_game() -> void:
	AudioDirector.play_music("lobby")

	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		var enet_peer := multiplayer.multiplayer_peer as ENetMultiplayerPeer
		enet_peer.close()

	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	get_tree().change_scene_to_file(LOBBY_SCENE)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_leave_game()


func _on_music_button_pressed() -> void:
	AudioDirector.toggle_music()


func _sync_music_button(enabled: bool) -> void:
	music_button.text = "🔊" if enabled else "🔇"
	music_button.tooltip_text = "Music on/off (M)"


func _wire_ui_sounds(root: Node) -> void:
	for child in root.find_children("*", "Button", true, false):
		if child is Button:
			child.pressed.connect(_play_click)


func _play_click() -> void:
	AudioDirector.play_sfx("click")
