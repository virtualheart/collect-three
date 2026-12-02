extends Control

const UITheme := preload("res://ui/ui_theme.gd")

const PORT := 13679
const MAX_PLAYERS := 8
const MIN_PLAYERS := 3
const GAME_SCENE := "res://game.tscn"

var peer := ENetMultiplayerPeer.new()

## id -> display name
var players: Dictionary = {}
## id -> chosen movie title
var movies: Dictionary = {}
var player_ready: Dictionary = {}

var is_host := false
var is_in_room := false
var my_name := ""
var can_start_game := false

@onready var menu_panel: PanelContainer = %MenuPanel
@onready var room_panel: PanelContainer = %RoomPanel
@onready var create_room_button: Button = %CreateRoomButton
@onready var join_room_button: Button = %JoinRoomButton
@onready var ip_address: LineEdit = %IpAddress
@onready var player_name_edit: LineEdit = %PlayerName
@onready var movie_select: OptionButton = %MovieSelect
@onready var player_list_label: Label = %PlayerListLabel
@onready var player_count_label: Label = %PlayerCountLabel
@onready var room_movie_select: OptionButton = %RoomMovieSelect
@onready var ready_button: Button = %ReadyButton
@onready var back_button: Button = %BackButton
@onready var status_label: Label = %StatusLabel
@onready var play_button: Button = %PlayButton
@onready var music_button: Button = %MusicButton
@onready var find_rooms_button: Button = %FindRoomsButton
@onready var nearby_rooms: OptionButton = %NearbyRooms
@onready var share_row: VBoxContainer = %ShareRow
@onready var share_label: Label = %ShareLabel
@onready var copy_address_button: Button = %CopyAddressButton
@onready var help_overlay: Control = %HelpOverlay
@onready var help_button: Button = %HelpButton
@onready var close_help_button: Button = %CloseHelpButton
@onready var help_text: RichTextLabel = %HelpText
@onready var play_computer_button: Button = %PlayComputerButton
@onready var computer_players: OptionButton = %ComputerPlayers

var discovered_rooms: Array = []
var _syncing_room_ui := false


func _ready() -> void:
	theme = UITheme.build()

	# Drop any connection left over from a finished game.
	_close_network()

	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

	player_name_edit.text_submitted.connect(_on_name_submitted)
	music_button.pressed.connect(_on_music_button_pressed)
	AudioDirector.music_state_changed.connect(_sync_music_button)

	_build_movie_lists()
	_build_offline_sizes()

	find_rooms_button.pressed.connect(_on_find_rooms_pressed)
	play_computer_button.pressed.connect(_on_play_computer_pressed)
	nearby_rooms.item_selected.connect(_on_nearby_room_selected)
	copy_address_button.pressed.connect(_on_copy_address_pressed)
	help_button.pressed.connect(_show_help)
	close_help_button.pressed.connect(_hide_help)
	movie_select.item_selected.connect(_on_menu_movie_selected)
	room_movie_select.item_selected.connect(_on_room_movie_selected)
	NetServices.rooms_changed.connect(_on_rooms_changed)
	NetServices.upnp_finished.connect(_on_upnp_finished)
	help_text.text = _build_help_text()

	_sync_music_button(AudioDirector.music_enabled)
	_wire_ui_sounds(self)

	AudioDirector.play_music("lobby")
	_show_main_menu()


func _build_movie_lists() -> void:
	movie_select.clear()
	for movie in GameData.MOVIES:
		movie_select.add_item(movie)
	movie_select.select(randi_range(0, GameData.MOVIES.size() - 1))

	room_movie_select.clear()
	for movie in GameData.MOVIES:
		room_movie_select.add_item(movie)


func _build_offline_sizes() -> void:
	computer_players.clear()
	for total in range(MIN_PLAYERS, MAX_PLAYERS + 1):
		var bots := total - 1
		computer_players.add_item("OFFLINE TABLE — %d PLAYERS (%d bots)" % [total, bots])
	computer_players.select(0)


func _selected_movie() -> String:
	var index := movie_select.selected
	if index < 0 or index >= GameData.MOVIES.size():
		return str(GameData.MOVIES[0])
	return str(GameData.MOVIES[index])


func _movie_index(movie: String) -> int:
	for i in GameData.MOVIES.size():
		if str(GameData.MOVIES[i]) == movie:
			return i
	return -1


func _show_main_menu() -> void:
	is_in_room = false
	is_host = false

	NetServices.stop_hosting()

	menu_panel.visible = true
	room_panel.visible = false
	share_row.visible = false
	help_overlay.visible = false
	nearby_rooms.visible = false
	nearby_rooms.clear()
	discovered_rooms.clear()

	status_label.text = "Host a table, find a room nearby, or join by address."
	status_label.add_theme_color_override("font_color", UITheme.MUTED)


func _show_waiting_room() -> void:
	menu_panel.visible = false
	room_panel.visible = true
	share_row.visible = is_host

	if is_host:
		status_label.text = "Room is open. Waiting for everyone to ready up."
		play_button.visible = true
		play_button.disabled = true
		play_button.text = "START GAME"
		_update_share_label()
	else:
		status_label.text = "Connected. Waiting for the host to start..."
		play_button.visible = false

	status_label.add_theme_color_override("font_color", UITheme.MUTED)
	_sync_room_movie_select()
	_update_player_list()


func _on_create_room_button_pressed() -> void:
	my_name = _get_my_name()

	GameData.vs_computer = false

	if my_name.is_empty():
		_set_error("Please enter a username first.")
		return

	_close_network()

	peer = ENetMultiplayerPeer.new()

	var error := peer.create_server(PORT, MAX_PLAYERS)

	if error != OK:
		print("Could not create server. Error: ", error)
		_set_error("Could not open a room on port %d." % PORT)
		return

	multiplayer.multiplayer_peer = peer

	is_host = true
	is_in_room = true

	var my_id := multiplayer.get_unique_id()

	players.clear()
	movies.clear()
	player_ready.clear()
	players[my_id] = my_name
	movies[my_id] = _selected_movie()
	player_ready[my_id] = false

	print("Room created! Host ID: ", my_id, " name: ", my_name, " movie: ", movies[my_id])

	NetServices.start_hosting(my_name, PORT, players.size())
	_show_waiting_room()
	_update_player_list()


func _on_join_room_button_pressed() -> void:
	my_name = _get_my_name()

	GameData.vs_computer = false

	if my_name.is_empty():
		_set_error("Please enter a username first.")
		return

	var target_ip: String = NetServices.clean_address(ip_address.text)

	if target_ip.is_empty() and nearby_rooms.selected >= 0 and nearby_rooms.item_count > 0:
		var room_index := nearby_rooms.selected
		if room_index < discovered_rooms.size():
			target_ip = str(discovered_rooms[room_index].get("ip", ""))

	if target_ip.is_empty():
		_set_error("Enter the host address, or tap FIND ROOMS.")
		return

	_close_network()

	peer = ENetMultiplayerPeer.new()

	var error := peer.create_client(target_ip, PORT)

	if error != OK:
		print("Could not connect. Error: ", error)
		_set_error("Could not reach a room at %s." % target_ip)
		return

	multiplayer.multiplayer_peer = peer

	is_host = false
	is_in_room = true

	print("Connecting to room as: ", my_name, " wanting movie: ", _selected_movie())

	_show_waiting_room()
	status_label.text = "Connecting to %s..." % target_ip
	status_label.add_theme_color_override("font_color", UITheme.MUTED)


func _get_my_name() -> String:
	var entered_name: String = player_name_edit.text.strip_edges()
	if entered_name.is_empty():
		return ""
	return entered_name


func _on_play_computer_pressed() -> void:
	_close_network()

	var my_display := _get_my_name()
	if my_display.is_empty():
		my_display = "You"

	var total_players := MIN_PLAYERS + maxi(computer_players.selected, 0)
	total_players = clampi(total_players, MIN_PLAYERS, MAX_PLAYERS)

	var table_names := {1: my_display}
	var table_movies := {1: _selected_movie()}

	var bot_pool: Array = GameData.BOT_NAMES.duplicate()
	bot_pool.shuffle()

	for i in range(total_players - 1):
		var bot_id := i + 2
		table_names[bot_id] = str(bot_pool[i % bot_pool.size()])
		table_movies[bot_id] = GameData.free_movie(table_movies)

	GameData.vs_computer = true
	GameData.players = table_names
	GameData.movies = table_movies

	print("Starting offline game vs computer: ", GameData.players, " movies: ", GameData.movies)

	AudioDirector.play_sfx("start")
	var error: Error = get_tree().change_scene_to_file(GAME_SCENE)
	print("Scene change result: ", error)


func _on_name_submitted(_text: String) -> void:
	if not is_in_room:
		_on_create_room_button_pressed()


func _on_player_name_text_changed(new_text: String) -> void:
	my_name = new_text.strip_edges()

	if my_name.is_empty() or not is_in_room:
		return

	if is_host:
		var my_id := multiplayer.get_unique_id()
		if players.has(my_id):
			players[my_id] = my_name
			_send_lobby_to_all()
	else:
		_send_name_to_server(my_name)


func _on_menu_movie_selected(_index: int) -> void:
	if not is_in_room:
		return

	if is_host:
		var my_id := multiplayer.get_unique_id()
		if players.has(my_id):
			_try_set_movie(my_id, _selected_movie())
			_send_lobby_to_all()
			_sync_menu_movie_select()
	else:
		request_movie.rpc_id(1, _selected_movie())


func _on_room_movie_selected(index: int) -> void:
	if _syncing_room_ui or not is_in_room:
		return

	var movie := str(room_movie_select.get_item_text(index))

	if is_host:
		var my_id := multiplayer.get_unique_id()
		if players.has(my_id):
			_try_set_movie(my_id, movie, true)
			_send_lobby_to_all()
	else:
		request_movie.rpc_id(1, movie)


func _sync_menu_movie_select() -> void:
	if not is_instance_valid(movie_select):
		return
	var my_id := multiplayer.get_unique_id()
	var movie := str(movies.get(my_id, _selected_movie()))
	var index := _movie_index(movie)
	_syncing_room_ui = true
	if index >= 0:
		movie_select.select(index)
	_syncing_room_ui = false


func _sync_room_movie_select() -> void:
	if not is_instance_valid(room_movie_select):
		return

	var my_id := multiplayer.get_unique_id()
	var movie := str(movies.get(my_id, _selected_movie()))
	var index := _movie_index(movie)

	_syncing_room_ui = true
	if index >= 0:
		room_movie_select.select(index)
	_syncing_room_ui = false


func _try_set_movie(player_id: int, movie: String, quiet: bool = false) -> bool:
	if not movies.has(player_id):
		return false

	for id in movies:
		if int(id) == player_id:
			continue
		if str(movies[id]) == movie:
			if not quiet:
				_set_error("That movie is already taken — pick another.")
			return false

	movies[player_id] = movie
	return true


@rpc("any_peer", "reliable")
func request_movie(movie: String) -> void:
	if not multiplayer.is_server():
		return

	var sender := multiplayer.get_remote_sender_id()
	if not players.has(sender):
		return

	if not _try_set_movie(sender, movie):
		movie_rejected.rpc_id(sender, movie, str(movies.get(sender, "")))
		return

	_send_lobby_to_all()


@rpc("authority", "reliable")
func movie_rejected(requested: String, current: String) -> void:
	_set_error("%s is taken — you keep %s." % [requested, current])
	_sync_menu_movie_select()
	_sync_room_movie_select()


func _lobby_payload() -> Array:
	var player_data: Array = []
	for id in players:
		player_data.append({
			"id": id,
			"name": players[id],
			"movie": str(movies.get(id, "")),
			"ready": player_ready.get(id, false),
		})
	return player_data


func _on_peer_connected(id: int) -> void:
	print("Player connected! ID: ", id)

	if not multiplayer.is_server():
		return

	if players.size() >= MAX_PLAYERS:
		return

	players[id] = "Player " + str(players.size() + 1)
	movies[id] = GameData.free_movie(movies)
	player_ready[id] = false
	print("Added player: ", players[id], " movie: ", movies[id])

	_update_player_list()
	_send_lobby_to_all()


func _on_peer_disconnected(id: int) -> void:
	print("Player disconnected! ID: ", id)

	if not multiplayer.is_server():
		return

	if players.has(id):
		players.erase(id)
		movies.erase(id)
		player_ready.erase(id)

	_update_player_list()
	_send_lobby_to_all()


func _on_connected_to_server() -> void:
	print("SUCCESS: Connected to server! Sending username: ", my_name)

	status_label.text = "Connected. Waiting for the host..."
	status_label.add_theme_color_override("font_color", UITheme.SUCCESS)

	update_my_name.rpc_id(1, my_name, _selected_movie())


func _on_connection_failed() -> void:
	print("FAILED: Could not connect to server!")

	is_in_room = false
	is_host = false

	_show_main_menu()
	_set_error("No room available at that address.")


func _send_name_to_server(player_name: String) -> void:
	if multiplayer.multiplayer_peer == null:
		return

	if multiplayer.is_server():
		var my_id := multiplayer.get_unique_id()
		players[my_id] = player_name
		_send_lobby_to_all()
		return

	update_my_name.rpc_id(1, player_name, str(movies.get(multiplayer.get_unique_id(), _selected_movie())))


@rpc("any_peer", "reliable")
func update_my_name(player_name: String, wanted_movie: String = "") -> void:
	if not multiplayer.is_server():
		return

	var sender_id := multiplayer.get_remote_sender_id()

	var clean_name: String = player_name.strip_edges()

	if clean_name.is_empty():
		clean_name = "Player " + str(players.size())

	players[sender_id] = clean_name

	if not wanted_movie.is_empty() and movies.has(sender_id):
		if str(movies[sender_id]) != wanted_movie:
			if not _try_set_movie(sender_id, wanted_movie, true):
				# Someone already has that title: hand out a free one.
				movies[sender_id] = GameData.free_movie(movies)

	print("Player ", sender_id, " username: ", clean_name, " movie: ", movies.get(sender_id, "?"))

	_send_lobby_to_all()


func _send_lobby_to_all() -> void:
	if not multiplayer.is_server():
		return

	receive_lobby_data.rpc(_lobby_payload())


@rpc("authority", "call_local", "reliable")
func receive_lobby_data(player_data: Array) -> void:
	players.clear()
	movies.clear()
	player_ready.clear()

	for player in player_data:
		var id: int = int(player["id"])
		players[id] = str(player["name"])
		movies[id] = str(player.get("movie", ""))
		player_ready[id] = bool(player.get("ready", false))

	_sync_room_movie_select()
	_update_player_list()


func _update_player_list() -> void:
	if not is_instance_valid(player_list_label):
		return

	player_count_label.text = "%d / %d PLAYERS" % [players.size(), MAX_PLAYERS]

	var list_text := ""
	var player_number := 1

	for id in players:
		var player_name: String = str(players[id])
		var is_ready := bool(player_ready.get(id, false))
		var is_me := int(id) == multiplayer.get_unique_id()

		var suffix := ""
		if is_me:
			suffix = "  (you)"

		var movie := str(movies.get(id, "—"))
		var status := "✓ READY" if is_ready else "· NOT READY"

		list_text += "%d.  %s%s\n      🎬 %s   %s\n" % [
			player_number,
			player_name,
			suffix,
			movie,
			status,
		]

		player_number += 1

	if list_text.is_empty():
		list_text = "Waiting for players..."

	player_list_label.text = list_text

	var my_id := multiplayer.get_unique_id()
	ready_button.text = "CANCEL READY" if player_ready.get(my_id, false) else "READY UP"

	if is_host:
		NetServices.update_hosting_info(str(players.get(my_id, my_name)), players.size())

	if is_host:
		can_start_game = _all_players_ready()
		play_button.disabled = not can_start_game
		play_button.tooltip_text = "" if can_start_game else "Need %d+ players, a movie each, all ready." % MIN_PLAYERS


func _on_ready_button_pressed() -> void:
	if not is_in_room:
		return

	var my_id := multiplayer.get_unique_id()

	if is_host:
		player_ready[my_id] = not bool(player_ready.get(my_id, false))
		_send_lobby_to_all()
	else:
		toggle_ready.rpc_id(1)


@rpc("any_peer", "reliable")
func toggle_ready() -> void:
	if not multiplayer.is_server():
		return

	var sender_id := multiplayer.get_remote_sender_id()

	if not player_ready.has(sender_id):
		player_ready[sender_id] = false

	player_ready[sender_id] = not bool(player_ready[sender_id])

	_send_lobby_to_all()


func _on_back_button_pressed() -> void:
	print(my_name, " left the room.")
	_close_network()
	_show_main_menu()
	status_label.text = "You left the room."
	status_label.add_theme_color_override("font_color", UITheme.MUTED)


@rpc("authority", "call_local", "reliable")
func room_closed() -> void:
	print("Room closed by host.")

	status_label.text = "Host closed the room."
	status_label.add_theme_color_override("font_color", UITheme.DANGER)

	if not is_host:
		is_in_room = false
		is_host = false


func _close_network() -> void:
	NetServices.stop_hosting()

	if multiplayer.multiplayer_peer != null:
		if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
			var enet_peer := multiplayer.multiplayer_peer as ENetMultiplayerPeer
			enet_peer.close()

	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()

	players.clear()
	movies.clear()
	player_ready.clear()


func _on_server_disconnected() -> void:
	print("Host disconnected.")
	_close_network()
	is_in_room = false
	is_host = false
	_show_main_menu()
	_set_error("The host disconnected. Room closed.")


func _on_play_button_pressed() -> void:
	if not is_host:
		return

	if not _all_players_ready():
		_set_error("Everyone needs to be in the room, have a movie, and be ready.")
		return

	print("All players ready. Starting game...")
	AudioDirector.play_sfx("start")

	start_game.rpc(players.duplicate(true), movies.duplicate(true))


@rpc("authority", "call_local", "reliable")
func start_game(roster: Dictionary, movie_map: Dictionary) -> void:
	GameData.players = roster.duplicate(true)
	GameData.movies = movie_map.duplicate(true)
	GameData.vs_computer = false

	print("Saving players for game: ", GameData.players, " movies: ", GameData.movies)

	var error: Error = get_tree().change_scene_to_file(GAME_SCENE)
	print("Scene change result: ", error)


func _all_players_ready() -> bool:
	if players.size() < MIN_PLAYERS:
		return false

	for id in players:
		if str(movies.get(id, "")).is_empty():
			return false
		if not bool(player_ready.get(id, false)):
			return false

	return true


func _set_error(message: String) -> void:
	status_label.text = message
	status_label.add_theme_color_override("font_color", UITheme.DANGER)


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


func _notification(what: int) -> void:
	if what != NOTIFICATION_WM_GO_BACK_REQUEST:
		return

	# Android back button: close popups, leave the room, then quit from menu.
	if is_instance_valid(help_overlay) and help_overlay.visible:
		_hide_help()
	elif is_in_room:
		_on_back_button_pressed()
	else:
		get_tree().quit()


# --------------------------------------------------------------- networking

func _on_find_rooms_pressed() -> void:
	discovered_rooms.clear()
	nearby_rooms.clear()
	nearby_rooms.visible = false
	find_rooms_button.disabled = true
	find_rooms_button.text = "SEARCHING..."

	status_label.text = "Searching this Wi-Fi for open rooms..."
	status_label.add_theme_color_override("font_color", UITheme.MUTED)

	NetServices.find_rooms()

	await get_tree().create_timer(1.8).timeout

	if not is_instance_valid(self):
		return

	find_rooms_button.disabled = false
	find_rooms_button.text = "FIND ROOMS"

	if discovered_rooms.is_empty():
		_set_error("No rooms found. Ask the host for their address.")
	else:
		status_label.text = "Found %d room(s). Pick one, then tap JOIN ROOM." % discovered_rooms.size()
		status_label.add_theme_color_override("font_color", UITheme.SUCCESS)


func _on_rooms_changed(rooms: Array) -> void:
	discovered_rooms = rooms.duplicate(true)

	nearby_rooms.clear()

	for room in discovered_rooms:
		var room_label := "%s  ·  %d/%d players  ·  %s" % [
			str(room.get("name", "Room")),
			int(room.get("players", 0)),
			MAX_PLAYERS,
			str(room.get("ip", "")),
		]
		nearby_rooms.add_item(room_label)

	nearby_rooms.visible = not discovered_rooms.is_empty()

	if not discovered_rooms.is_empty():
		nearby_rooms.select(0)
		ip_address.text = str(discovered_rooms[0].get("ip", ""))


func _on_nearby_room_selected(index: int) -> void:
	if index >= 0 and index < discovered_rooms.size():
		ip_address.text = str(discovered_rooms[index].get("ip", ""))


func _update_share_label() -> void:
	if not is_instance_valid(share_label):
		return

	var text := NetServices.describe_addresses()

	if NetServices.upnp_status == "Opening a door on your router...":
		text += "\nChecking if internet play is possible..."
	elif NetServices.upnp_active:
		text += "\nInternet play is ready — friends can join from anywhere."
	elif NetServices.upnp_status != "":
		text += "\nNo internet address. Use the same Wi-Fi, or Tailscale."

	share_label.text = text


func _on_upnp_finished(ok: bool, _public_ip: String) -> void:
	_update_share_label()

	if not is_in_room or not is_host:
		return

	if ok:
		status_label.text = "Internet play is ready. Friends can join from anywhere."
		status_label.add_theme_color_override("font_color", UITheme.SUCCESS)
	else:
		status_label.text = "Same Wi-Fi is ready. For internet or mobile data, use Tailscale."
		status_label.add_theme_color_override("font_color", UITheme.MUTED)


func _on_copy_address_pressed() -> void:
	var address := NetServices.address_to_share()

	if address.is_empty():
		_set_error("No address to copy yet.")
		return

	DisplayServer.clipboard_set(address)
	copy_address_button.text = "COPIED!"
	status_label.text = "Copied %s — send it to your friends." % address
	status_label.add_theme_color_override("font_color", UITheme.SUCCESS)

	await get_tree().create_timer(1.5).timeout

	if is_instance_valid(copy_address_button):
		copy_address_button.text = "COPY"


func _show_help() -> void:
	help_overlay.visible = true


func _hide_help() -> void:
	help_overlay.visible = false


func _build_help_text() -> String:
	return """[b]Same Wi-Fi (fastest)[/b]
1. One player taps [b]CREATE ROOM[/b].
2. The room shows an address such as [color=#8ff0c8]192.168.1.5:13679[/color].
3. Everyone else types that address, or taps [b]FIND ROOMS[/b] and picks the room.

[b]Different networks or mobile data[/b]
Phone carriers usually block direct hosting. Two free ways around it:

[color=#ffd479]• Tailscale (easiest)[/color] — every player installs the free Tailscale app and signs in. The room then also shows a [color=#8ff0c8]100.x[/color] address; friends join with that. No port forwarding, works on mobile data.

[color=#ffd479]• Home router[/color] — when the host is on Wi-Fi, the game asks the router to open the port automatically. If the room shows an [b]Internet[/b] address, friends can join from anywhere.

[b]Good to know[/b]
[color=#8ff0c8]•[/color] The host phone is the server — it must stay in the room.
[color=#8ff0c8]•[/color] 3 to 8 players, all on the same app version.
[color=#8ff0c8]•[/color] Every player picks a different movie; 3 papers carry each title.
[color=#8ff0c8]•[/color] The first player with 3 papers of their own movie shouts SET.
[color=#8ff0c8]•[/color] SET ends the trading — everyone else races to touch the winner's hand. The touch order is 2nd, 3rd, 4th...
[color=#8ff0c8]•[/color] Only UDP port 13679 is used.
[color=#8ff0c8]•[/color] No account and no paid server are needed."""
