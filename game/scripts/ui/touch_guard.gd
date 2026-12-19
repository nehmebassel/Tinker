class_name TouchGuard
extends RefCounted
## TouchGuard: keeps the level screen's list of fingers honest (Bassel, 2026-12-19: on a touch laptop
## and an iPhone a part could not be moved or turned with one finger until he had pinched, and then
## only once).
##
## The level screen remembers which fingers are down in `touches`. If a finger's release never reaches
## it (it lands while a card or overlay is open, or the browser cancels the touch), that finger stays
## "down" for ever. Every new one-finger touch then counts as a second finger, so it pans and zooms the
## board instead of picking up the part.
##
## In the browser Godot's touch index is the DOM Touch.identifier. A capture-phase listener on the
## window records which identifiers the browser itself says are down, so the level screen can forget
## any finger the browser no longer has. Off the web there is nothing to ask, and nothing is pruned.

const _JS := """(function(){if(window.__tinkerTouch)return;var t=window.__tinkerTouch={ids:[]};
function u(e){var a=[];for(var i=0;i<e.touches.length;i++)a.push(e.touches[i].identifier);t.ids=a;}
['touchstart','touchmove','touchend','touchcancel'].forEach(function(n){
window.addEventListener(n,u,{capture:true,passive:true});});})();"""

static var _installed := false


static func install() -> void:
	if _installed or not OS.has_feature("web"):
		return
	_installed = true
	JavaScriptBridge.eval(_JS, true)


## Identifiers of the fingers the browser has down right now, or null when that is unknown.
static func browser_ids() -> Variant:
	if not OS.has_feature("web"):
		return null
	var s := str(JavaScriptBridge.eval("JSON.stringify(window.__tinkerTouch?window.__tinkerTouch.ids:null)", true))
	var v = JSON.parse_string(s)
	if not (v is Array):
		return null
	var out := []
	for x in v:
		out.append(int(x))
	return out


## Indexes in `touches` that are no longer down. `just_pressed` is the finger being handled now.
## Pure, so the tests can feed it what a browser would report.
static func stale(touches: Dictionary, just_pressed: int, active: Variant) -> Array:
	var out := []
	if not (active is Array):
		return out
	# Only trust the browser's list when it uses the same numbers as Godot (it must hold this finger).
	if just_pressed >= 0 and not (active as Array).has(just_pressed):
		return out
	for k in touches.keys():
		if k != just_pressed and not (active as Array).has(int(k)):
			out.append(k)
	return out


## On-screen touch log for live testing, switched on with ?touchlog=1 in the web address.
static func log_wanted() -> bool:
	if not OS.has_feature("web"):
		return false
	var v = JavaScriptBridge.eval("(String(window.location.search||'').indexOf('touchlog=1')>=0||localStorage.getItem('tinker_touchlog')==='1')?'yes':'no'", true)
	console("log_wanted -> %s (%s)" % [str(v), type_string(typeof(v))])
	return str(v) == "yes"


## Mirrors a touch-log line to the browser console (readable in the browser's developer tools).
static func console(line: String) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("console.log(%s)" % JSON.stringify("[touch] " + line), true)
