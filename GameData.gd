extends Node
##
## Shared data between the lobby and the game table.
##

const MOVIES := [
	"Titanic", "Inception", "Avatar", "Rocky", "Jaws", "Alien",
	"Frozen", "Shrek", "Gladiator", "Casablanca", "Psycho", "Heat",
	"Up", "Coco", "Brave", "Rambo", "Grease", "Matilda",
	"Amelie", "Joker", "Tenet", "Dune", "Elf", "Her",
	"Saw", "Babe", "Rush", "Se7en", "Big", "Twister",
	"Speed", "Commando", "Scarface", "Goodfellas", "Interstellar",
	"Parasite", "Whiplash", "Moonlight", "Spotlight", "Birdman",
]

const MAX_PLAYERS := 8
const MIN_PLAYERS := 3
const MATCH_TARGET := 1500

const BOT_NAMES := ["Ana", "Ben", "Cleo", "Dev", "Eli", "Fay", "Gus"]

## id -> display name (the person)
var players: Dictionary = {}
## id -> movie title (the papers they are collecting)
var movies: Dictionary = {}
var vs_computer := false


func random_movie(exclude: Array = []) -> String:
	var pool: Array = []
	for movie in MOVIES:
		if not exclude.has(movie):
			pool.append(movie)
	if pool.is_empty():
		return "Movie %d" % randi_range(1, 999)
	return str(pool.pick_random())


func free_movie(used: Dictionary) -> String:
	var taken: Array = []
	for key in used.keys():
		taken.append(used[key])
	return random_movie(taken)
