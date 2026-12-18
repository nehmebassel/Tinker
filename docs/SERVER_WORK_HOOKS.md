# Server-work hooks for the files the main session owns

The server-work branch doesn't edit `app.gd`, `level_screen.gd`, `world_select.gd`, `settings_screen.gd`,
`ads.gd`, `ad_overlay.gd`, `simulation.gd`, parts or levels. These are the calls those files need so
the new server features reach players. Each hook is small and independent. Every one is safe on an
older server, because the client calls already handle 404 and offline. Apply them on the game branch
after server-work merges.

Already wired without a hook (nothing to do):

- **Tries pool rules:** `Tries._sync()` reads `App.economy.cfg.tries` on every call, so the console's
  start, +per pass, max pool and wait hours apply as soon as `/config` arrives. `Tries.refill()` now
  means "a level was passed" (+`bonus_per_pass`), which `_reward_solve` already calls.
- **Server address:** `Api.base_url()` follows the console's `server.api_base_url` (https only). A
  Settings address typed by the player still wins.
- **Boards:** `board_screen.gd` / `board_drawer.gd` show the stars, world and friends boards by themselves.
- **Day reset:** `daily_store.gd` uses `today` / `day_offset_s` from `/config`.

---

## 1. world_select.gd: Friends button (item 43)

In `_build_top()`, after the Sandbox button is added to `actions`:

```gdscript
	if App.economy.social_on("friends"):
		var fr := UiKit.button("Friends", Color("ffd43b"), UiKit.INK, ACTIONS_H - 28)
		fr.name = "FriendsButton"
		fr.custom_minimum_size.x = 260
		fr.pressed.connect(func() -> void: FriendsPanel.open(get_tree().current_scene))
		actions.add_child(fr)
```

`FriendsPanel` (game/scripts/ui/friends_screen.gd) is a full-screen overlay with friend code, add,
remove, WhatsApp/Facebook share and the friends list. It closes itself.

## 2. level_screen.gd: send every campaign solve to the server (items 32, 34)

Boards rank verified progress, so a solve has to be sent even when coins are off. In `_reward_solve()`,
replace the coins block:

```gdscript
	if mode == "campaign" and level_number > 0 and App.settings.base_url() != "":
		var r: Dictionary = await App.wallet.earn_campaign(level_number, placements.duplicate(), _solve_ms)
		if r["ok"]:
			var bits: Array[String] = []
			if int(r.get("stars", 0)) > 0:
				bits.append("%d★" % int(r["stars"]))
			if int(r.get("coins_added", 0)) > 0:
				bits.append("+%d coins" % int(r["coins_added"]))
			if not bits.is_empty():
				_toast("  ".join(bits))
```

Also move it out of the `if not _eco(): return` guard. The refill line stays where it is. Set
`_solve_ms` for campaign runs too, the same way the Daily does, so `ms` is a real solve time. Offline,
`earn_campaign` answers `{"ok": false, "error": "offline"}` and nothing is shown.

Stars shown before the server answers (local guess, same rule as the server):
`Stars.for_level(level_number, placements.size())`.

## 3. level_screen.gd: free test runs (item 37, console switch off by default)

In `_start_run()`, replace the try spend:

```gdscript
	if _has_app():
		var key := "c%d" % level_number if mode == "campaign" else mode
		if not App.tries.use_free_test(key):
			App.tries.use(_now())
		tries_badge.queue_redraw()
```

Then make the out-of-tries check let a free run through:
`if _has_app() and App.tries.left(_now()) <= 0 and App.tries.free_test_left(key) <= 0:`.
When the switch is off, `use_free_test` returns false and the old behaviour is unchanged.

## 4. level_screen.gd + app.gd: rewarded ad for a hint (Ads tab)

The console can make a rewarded ad give a hint (`economy.ad_reward_hints`, 0 by default). The server
keeps the earned hint (`wallet.free_hints`) and spends it before coins on the next `/wallet/spend hint`.

app.gd, next to `ad_for_try()`:

```gdscript
func ad_for_hint(number: int) -> Dictionary:
	var r: Dictionary = await wallet.ad_reward("hint", ads.last_provider)
	if r["ok"]:
		r = await buy_hint(number)  # free: the server uses the hint the ad gave
	return r
```

level_screen.gd, in the offers list (next to the existing hint row, ~line 1460):

```gdscript
		if _hint_available() and _hint_shown < 0 and eco.num("ad_reward_hints") > 0 and _ads_left():
			rows.append(_offer("OfferHintAd", "Watch an ad for a hint", 0, func() -> void:
				if not await App.ads.show_rewarded("hint"):
					_toast("No reward: the ad was closed early")
					return
				var r: Dictionary = await App.ad_for_hint(level_number)
				if r["ok"]:
					_show_hint()
				else:
					_toast(str(r["error"]), true)))
```

And when `App.wallet.free_hints > 0`, label the paid hint row "Hint (free)" with cost 0. The server
already charges nothing for it.

## 5. ads.gd: networks, placements, caps and audience (Ads tab)

`/config` → `economy.ads` now carries:

- `networks`: only switched-on networks, each with its public ids (`app_id_android`, `rewarded_unit`,
  `interstitial_unit`, `banner_unit`, `app_open_unit`, `sdk_key`, `game_id_android`, ...) and
  `test_mode`, `rating`, `npa`;
- `placements`: `rewarded|interstitial|banner|app_open` → `enabled`, `order` (network ids, only
  switched-on ones), `cooldown_seconds`, `per_session_max`, `per_day_max`, `min_level`, and `screens`
  for the banner;
- `audience`: `min_age` 13, `families_program` false, `max_content_rating` "T", `npa_unknown_age`,
  `npa_under_18`, `tag_under_age_of_consent`;
- `provider`: `house | h5 | admob | networks`.

The old `admob_app_id` / `admob_rewarded_unit` / `admob_interstitial_unit` are still sent, mirrored from
the AdMob card, so 0.3.x keeps working.

Client-side caps for `maybe_interstitial()` (the server can't see interstitials before they show):

```gdscript
var _session := {}   # placement -> shown this session
var _last_at := {}   # placement -> unix seconds

func _allowed(placement: String) -> bool:
	var pl: Dictionary = App.economy.ads().get("placements", {}).get(placement, {})
	if pl.is_empty():
		return true  # older server: only the old switches apply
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
	if day_cap > 0 and _today_count(placement) >= day_cap:  # keep a {date, counts} dict in user://ads.json
		return false
	return true

func _shown(placement: String) -> void:
	_session[placement] = int(_session.get(placement, 0)) + 1
	_last_at[placement] = int(Time.get_unix_time_from_system())
	# + bump the persisted per-day count
```

Call `_allowed("interstitial")` at the top of `maybe_interstitial()` after the existing checks,
`_shown("interstitial")` after the ad, and send the format:
`App.wallet.post("/ads/impression", {"provider": ..., "format": "interstitial"})`. Banner and app-open
send `"banner"` / `"app_open"`. In `show_rewarded()`, check `_allowed("rewarded")` too. The server also
checks the rewarded cooldown and daily cap, and answers 429 with a message to show.

`provider()` must treat `"networks"` like `"admob"`: no SDK plugin → `"house"`. Book impressions under
the network id that filled (for example `"applovin"`), never `"networks"`. The server accepts any
network id from the Ads tab, and anything else counts as house.

**Still needed for real network ads on Android (not in this branch):** an ad SDK plugin in the Android
export. The smallest path is AdMob mediation: the Godot AdMob plugin the code already looks for
(`PoingGodotAdMob`) plus the mediation adapters for the other networks, added in the Android Gradle
build. Then ads.gd passes the audience to every request:

- `max_ad_content_rating` from `audience.max_content_rating`;
- `tag_for_under_age_of_consent` from `audience.tag_under_age_of_consent`;
- `npa=1` (non-personalised) when `audience.npa_unknown_age`, because the game asks no age;
- `tag_for_child_directed_treatment` false.

Turn on test devices while `networks.<id>.test_mode` is true. Each network's sign-up, terms and the
Play Console declarations are Bassel's (docs/play/DATA_SAFETY.md).

## 6. settings_screen.gd: server address hint (item 35)

The console address is now the default, so the Settings field is an override. Change its placeholder
in `_ready()` where `_url` is made:

```gdscript
	_url = _edit(App.settings.server_url, "Leave empty to use Tinker's server")
```

and show the address in use under it: `App.api.base_url()`. No change to `_save()`.

## 7. Replay-clip sharing (item 43): built on feel-work

`GET /replay/{player}/{level}` (server/src/campaign.js) answers a player's best verified solution by
public id, with no device id. `GET /r/{player}/{level}` is the share link: it opens `/play/?replay=player.level`.
The game reads `?replay=`, loads the level in watch mode (no tries, no rewards, no saves), runs the
machine and offers "Try it". The solved panel shows Share once the server has the solve. Solves saved
before this change have no `player` field, so their replay links answer 404 until the player solves
the level again with fewer parts or more stars.
