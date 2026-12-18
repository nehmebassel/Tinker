class_name Economy
extends RefCounted
## Economy — the business rules the server sends in GET /config ("economy"), all set in the admin
## console (/admin/ui): which features are on, prices, rewards, ads and products. Offline or before
## the first fetch everything paid is OFF (cfg empty), so the game never offers what it can't deliver.

var cfg: Dictionary = {}


func set_config(c: Variant) -> void:
	cfg = c if c is Dictionary else {}


func on(feature: String) -> bool:
	var f: Dictionary = cfg.get("features", {})
	if feature != "coins" and not bool(f.get("coins", false)) and feature in ["daily_bonus", "extra_tries", "hints", "skip", "referrals"]:
		return false
	return bool(f.get(feature, false))


func num(key: String, fallback: int = 0) -> int:
	return int(cfg.get("economy", {}).get(key, fallback))


func ads() -> Dictionary:
	return cfg.get("ads", {})


func payments() -> Dictionary:
	return cfg.get("payments", {})


func products() -> Array:
	return cfg.get("products", [])


func product(id: String) -> Dictionary:
	for p in products():
		if str(p.get("id", "")) == id:
			return p
	return {}


## Server facts sent with the economy (GET /config → economy.server): the game's date, the board size
## and the address the API may move to (item 35). Empty before the first fetch.
func server() -> Dictionary:
	var s: Variant = cfg.get("server", {})
	return s if s is Dictionary else {}


## Rows on a board, set in the admin console (Server & boards). 100 until the server says otherwise.
func board_size() -> int:
	return int(server().get("board_size", 100))


## Friends, sharing and sign-in switches (admin console: Friends & sign-in).
func social() -> Dictionary:
	var s: Variant = cfg.get("social", {})
	return s if s is Dictionary else {}


func social_on(key: String) -> bool:
	return bool(social().get(key, false))


## Products of one kind (coins, no_ads, skin, world_pack, entitlement…).
func products_of(kind: String) -> Array:
	return products().filter(func(p: Dictionary) -> bool: return str(p.get("kind", "coins")) == kind)


## The running app's economy, or an empty one (tests, tools).
static func current() -> Economy:
	var tree := Engine.get_main_loop() as SceneTree
	var app: Node = tree.root.get_node_or_null("App") if tree and tree.root else null
	if app and app.get("economy") is Economy:
		return app.economy
	return Economy.new()
