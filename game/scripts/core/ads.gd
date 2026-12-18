class_name Ads
extends Node
## Ads — rewarded and interstitial ads behind one call, provider chosen in the admin console:
##   house : a built-in placeholder ad (AdOverlay). Works everywhere, earns nothing; used until an ad
##           network is connected, and as the fallback when a network has no ad to show.
##   h5    : Google H5 Games Ads in the browser build (adBreak API, AdSense "ca-pub-" id from config).
##   admob : Google AdMob in the Android app. Needs the AdMob plugin + ad units (not bundled yet:
##           falls back to house until it is).
##   networks: the console's Ads tab (several networks behind AdMob mediation). Same as admob on the
##           device: no SDK plugin -> house.
## Per placement (console Ads tab -> economy.ads.placements): on/off, min level, cooldown, per-session
## and per-day caps. The per-day counts live in user://ads.json. The server also caps rewarded ads.
## show_rewarded() returns true only if the player watched to the end (then the server grants).

var levels_since_interstitial := 0
## Who actually showed the last rewarded ad ("h5" / "admob" / "house"): a network that had no ad falls
## back to the house ad, which must be booked as house (no revenue), not as the network (Codex PR #9).
var last_provider := "house"
var _h5_loaded := false
var blocked := ""  # why the last show_rewarded() showed nothing ("" = it ran), for the caller's toast
var _session := {}  # placement -> shown this session
var _last_at := {}  # placement -> unix seconds
const DAY_FILE := "user://ads.json"


func provider() -> String:
	var p := str(App.economy.ads().get("provider", "house"))
	if p == "h5" and not OS.has_feature("web"):
		return "house"
	if p in ["admob", "networks"] and not Engine.has_singleton("PoingGodotAdMob"):
		return "house"
	return p


func show_rewarded(what: String) -> bool:
	blocked = ""
	if not _allowed("rewarded"):
		blocked = "No more ads right now. Try again later."
		return false
	_shown("rewarded")
	match provider():
		"h5":
			var r := await _h5_break("reward", what)
			if r != "unavailable":
				last_provider = "h5"
				return r == "viewed"
	last_provider = "house"
	return await AdOverlay.play(get_tree().root, true, what)


## Between levels, every N levels, unless ads are off or the player has a no-ads pass.
func maybe_interstitial() -> void:
	levels_since_interstitial += 1
	if not App.economy.on("interstitial_ads") or App.wallet.no_ads:
		return
	if levels_since_interstitial < maxi(1, int(App.economy.ads().get("interstitial_every_levels", 4))):
		return
	if not _allowed("interstitial"):
		return
	levels_since_interstitial = 0
	_shown("interstitial")
	var p := provider()
	var shown := false
	if p == "h5":
		shown = (await _h5_break("next", "")) == "viewed"
	if not shown:
		await AdOverlay.play(get_tree().root, false, "")
	App.wallet.post("/ads/impression", {"provider": p if shown else "house", "format": "interstitial"})


## Console caps for one placement (rewarded | interstitial | banner | app_open). An older server sends
## no placements: then only the old switches apply.
func _allowed(placement: String) -> bool:
	var pls: Variant = App.economy.ads().get("placements", {})
	var pl: Dictionary = pls.get(placement, {}) if pls is Dictionary and pls.get(placement) is Dictionary else {}
	if pl.is_empty():
		return true
	if not bool(pl.get("enabled", true)):
		return false
	if App.save.solved_count() + 1 < int(pl.get("min_level", 1)):
		return false
	var now := int(Time.get_unix_time_from_system())
	if now - int(_last_at.get(placement, 0)) < int(pl.get("cooldown_seconds", 0)):
		return false
	var cap := int(pl.get("per_session_max", 0))
	if cap > 0 and int(_session.get(placement, 0)) >= cap:
		return false
	var day_cap := int(pl.get("per_day_max", 0))
	if day_cap > 0 and int(_day().get("counts", {}).get(placement, 0)) >= day_cap:
		return false
	return true


func _shown(placement: String) -> void:
	_session[placement] = int(_session.get(placement, 0)) + 1
	_last_at[placement] = int(Time.get_unix_time_from_system())
	var d := _day()
	d["counts"][placement] = int(d["counts"].get(placement, 0)) + 1
	var f := FileAccess.open(DAY_FILE, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(d))


## Today's per-placement counts (local date); a new day starts from zero.
func _day() -> Dictionary:
	var today := Time.get_date_string_from_system()
	var d: Variant = null
	if FileAccess.file_exists(DAY_FILE):
		d = JSON.parse_string(FileAccess.get_file_as_string(DAY_FILE))
	if not (d is Dictionary) or str(d.get("date", "")) != today or not (d.get("counts") is Dictionary):
		d = {"date": today, "counts": {}}
	return d


## H5 Games Ads: inject the adsbygoogle script once, then adBreak(); the JS side writes the outcome
## into window.__tinkerAd, which we poll (JavaScriptBridge callbacks are not needed for this).
func _h5_break(type: String, name: String) -> String:
	var client := str(App.economy.ads().get("h5_client_id", ""))
	if client == "":
		return "unavailable"
	if not _h5_loaded:
		_h5_loaded = true
		var test := "on" if bool(App.economy.ads().get("h5_test_mode", true)) else "off"
		JavaScriptBridge.eval("""(function(){var s=document.createElement('script');s.async=true;
			s.src='https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js?client=%s';
			s.setAttribute('data-ad-client','%s');s.setAttribute('data-adbreak-test','%s');s.crossOrigin='anonymous';
			document.head.appendChild(s);window.adsbygoogle=window.adsbygoogle||[];
			window.adBreak=window.adConfig=function(o){window.adsbygoogle.push(o);};
			adConfig({preloadAdBreaks:'on',sound:'on'});})()""" % [client, client, test], true)
		await get_tree().create_timer(1.5).timeout
	JavaScriptBridge.eval("window.__tinkerAd='pending';", true)
	if type == "reward":
		JavaScriptBridge.eval("""adBreak({type:'reward',name:'%s',
			beforeReward:function(show){window.__tinkerAd='ready';show();},
			adViewed:function(){window.__tinkerAd='viewed';},adDismissed:function(){window.__tinkerAd='dismissed';},
			adBreakDone:function(i){if(window.__tinkerAd==='pending'||window.__tinkerAd==='ready'){window.__tinkerAd=(i&&i.breakStatus==='viewed')?'viewed':'unavailable';}}});""" % name.c_escape(), true)
	else:
		JavaScriptBridge.eval("""adBreak({type:'next',name:'between-levels',
			adBreakDone:function(i){window.__tinkerAd=(i&&i.breakStatus==='viewed')?'viewed':'unavailable';}});""", true)
	var t := 0.0
	while t < 90.0:
		await get_tree().create_timer(0.25).timeout
		t += 0.25
		var s := str(JavaScriptBridge.eval("window.__tinkerAd||''", true))
		if s in ["viewed", "dismissed", "unavailable"]:
			return s
	return "unavailable"
