class_name Api
extends Node
## Api — thin async wrapper over the backend (server/src/app.js). One HTTPRequest per call.
## Every call returns {"ok": bool, "status": int, "body": Variant, "error": String}.
##
## Moving the server (item 35): the admin console's "API address" (Server & boards) reaches the game in
## GET /config (economy.server.api_base_url) and is kept in user://api_base.json, so installed apps follow
## the server to its new home on the next launch. It is used only when the player has not typed their
## own address in Settings and not in the browser build (that page is served by the server itself).
## If the new address can't be reached, the call is retried once on the built-in address and the new
## one is skipped until the next launch, so a wrong setting can't cut players off.

const TIMEOUT_S := 90.0  # score submissions wait for the server-side replay
const REMOTE_PATH := "user://api_base.json"

var settings: Settings
var remote_base := ""  # from the admin console; "" = the built-in / typed address
var _remote_bad := false
var _remote_path := REMOTE_PATH


func _init(p_settings: Settings, remote_path: String = REMOTE_PATH) -> void:
	settings = p_settings
	_remote_path = remote_path
	if FileAccess.file_exists(_remote_path):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(_remote_path))
		if d is Dictionary:
			remote_base = clean_base(str(d.get("api_base_url", "")))


## An admin-console address is used only when it is https and well formed; anything else is ignored.
static func clean_base(url: String) -> String:
	var u := url.strip_edges().trim_suffix("/")
	var re := RegEx.create_from_string("^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._/-]*)?$")
	return u if re.search(u) != null else ""


## Address the next call goes to.
func base_url() -> String:
	_follow_console()
	if remote_base != "" and not _remote_bad and not settings._saved_url and not OS.has_feature("web"):
		return remote_base
	return settings.base_url()


## Picks up a new address from the economy the app already fetched (no hook needed in app.gd).
func _follow_console() -> void:
	var srv := Economy.current().server()
	if not srv.has("api_base_url"):
		return
	var want := clean_base(str(srv["api_base_url"]))
	if want != remote_base:
		remote_base = want
		_remote_bad = false
		var f := FileAccess.open(_remote_path, FileAccess.WRITE)
		if f:
			f.store_string(JSON.stringify({"api_base_url": remote_base}))


func get_json(path: String) -> Dictionary:
	return await _request(HTTPClient.METHOD_GET, path, null)


func post_json(path: String, body: Dictionary) -> Dictionary:
	return await _request(HTTPClient.METHOD_POST, path, body)


func _request(method: int, path: String, body: Variant) -> Dictionary:
	var base := base_url()
	var r := await _send(base, method, path, body)
	if r["status"] == 0 and base == remote_base and base != settings.base_url() and settings.base_url() != "":
		_remote_bad = true  # the new home didn't answer: fall back to the built-in address this session
		r = await _send(settings.base_url(), method, path, body)
	return r


func _send(base: String, method: int, path: String, body: Variant) -> Dictionary:
	if base == "":
		return {"ok": false, "status": 0, "body": null, "error": "No server set. Open Settings."}
	var http := HTTPRequest.new()
	http.timeout = TIMEOUT_S
	# In the browser the page's fetch() already undoes any compression (Cloudflare or Caddy gzip the
	# replies), but the Content-Encoding header stays, so Godot tried to un-gzip the plain text again and
	# the request failed (stream_peer_gzip error). /config never arrived and the web game started with
	# every paid feature off: no Shop, no coins, no attempt rules (Bassel, Dec 21 2026).
	http.accept_gzip = not OS.has_feature("web")
	add_child(http)
	var headers := PackedStringArray(["content-type: application/json", "accept: application/json"])
	var data := JSON.stringify(body) if body != null else ""
	var err := http.request(base + path, headers, method, data)
	if err != OK:
		http.queue_free()
		return {"ok": false, "status": 0, "body": null, "error": "request failed (%d)" % err}
	var res: Array = await http.request_completed
	http.queue_free()
	var result: int = res[0]
	var code: int = res[1]
	var text: String = (res[3] as PackedByteArray).get_string_from_utf8()
	if result != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "status": 0, "body": null, "error": "network error (%d)" % result}
	var parsed: Variant = JSON.parse_string(text) if text != "" else null
	var ok := code >= 200 and code < 300
	var msg := ""
	if not ok:
		msg = str(parsed.get("error", "HTTP %d" % code)) if parsed is Dictionary else "HTTP %d" % code
	return {"ok": ok, "status": code, "body": parsed, "error": msg}
