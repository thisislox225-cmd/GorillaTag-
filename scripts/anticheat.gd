extends RefCounted
## Server-side anti-cheat. Runs only where the room is hosted (the dedicated server or the
## player who hosts). Clients cannot be trusted, so everything is checked here:
##   - poses: teleporting, speed hacks, impossible arm reach, NaN/garbage numbers
##   - RPC floods: colour, equip, fire, voice, auth are rate limited per player
##   - strikes decay over time; too many in a short while kicks, and repeat offenders are
##     locked out of this server for longer each time
## Everything is logged to user://admin_log.txt. Numbers live in Config (AC_*).

const Config := preload("res://scripts/config.gd")

var game: Node
var _pose: Dictionary = {}       # peer id -> state
var _strikes: Dictionary = {}    # peer id -> {n, t}
var _buckets: Dictionary = {}    # "id:key" -> [tokens, last]
var _kicks: Dictionary = {}      # identity key -> kick count
var cooldown: Dictionary = {}    # identity key -> unix time they may return


func forget(id: int) -> void:
    _pose.erase(id)
    _strikes.erase(id)
    for k in _buckets.keys():
        if str(k).begins_with(str(id) + ":"):
            _buckets.erase(k)


func _now() -> float:
    return Time.get_ticks_msec() / 1000.0


func strike(id: int, reason: String, weight := 1.0) -> void:
    var now := _now()
    var s: Dictionary = _strikes.get(id, {"n": 0.0, "t": now})
    s["n"] = maxf(0.0, float(s["n"]) - (now - float(s["t"])) / Config.AC_DECAY_SECONDS) + weight
    s["t"] = now
    _strikes[id] = s
    if game != null:
        game.call("_admin_log", "ANTICHEAT peer %d strike %.1f/%.0f: %s" % [id, float(s["n"]), Config.AC_KICK_STRIKES, reason])
    if float(s["n"]) >= Config.AC_KICK_STRIKES:
        _strikes.erase(id)
        if game != null:
            game.call("_ac_kick", id, reason)


func note_kick(key: String) -> float:
    ## Returns how long (seconds) this identity is locked out. Doubles with every kick.
    var n: int = int(_kicks.get(key, 0)) + 1
    _kicks[key] = n
    var secs: float = Config.AC_LOCKOUT_SECONDS * pow(2.0, float(n - 1))
    cooldown[key] = Time.get_unix_time_from_system() + secs
    return secs


func locked_out(key: String) -> float:
    var until: float = float(cooldown.get(key, 0.0))
    return maxf(0.0, until - Time.get_unix_time_from_system())


func rate_ok(id: int, key: String, per_second: float, burst: float) -> bool:
    ## Token bucket. False = drop this call (and the sender earns a small strike).
    var now := _now()
    var k := "%d:%s" % [id, key]
    var b: Array = _buckets.get(k, [burst, now])
    b[0] = minf(burst, float(b[0]) + (now - float(b[1])) * per_second)
    b[1] = now
    if float(b[0]) < 1.0:
        _buckets[k] = b
        strike(id, "flooding " + key, 0.25)
        return false
    b[0] = float(b[0]) - 1.0
    _buckets[k] = b
    return true


func _finite(t: Transform3D) -> bool:
    var o := t.origin
    if not (is_finite(o.x) and is_finite(o.y) and is_finite(o.z)):
        return false
    if absf(o.x) > 5000.0 or absf(o.y) > 5000.0 or absf(o.z) > 5000.0:
        return false
    var bx := t.basis.x
    return is_finite(bx.x) and is_finite(bx.y) and is_finite(bx.z) and t.basis.get_scale().length() < 5.0


func check_pose(id: int, h: Transform3D, l: Transform3D, r: Transform3D) -> Array:
    ## Returns the pose to use ([h, l, r]) or [] to ignore this update.
    if not (_finite(h) and _finite(l) and _finite(r)):
        strike(id, "garbage pose", 2.0)
        return []
    var now := _now()
    var st: Dictionary = _pose.get(id, {})
    if st.is_empty():
        st = {"head": h.origin, "t": now, "pending": Vector3(INF, INF, INF), "wdist": 0.0, "wtime": 0.0}
        _pose[id] = st
    else:
        var dt: float = clampf(now - float(st["t"]), 0.0, 1.0)
        var dist: float = h.origin.distance_to(st["head"])
        var allowed: float = Config.AC_MAX_SPEED * dt + Config.AC_SLACK
        if dist > allowed:
            var pend: Vector3 = st["pending"]
            if is_finite(pend.x) and h.origin.distance_to(pend) < Config.AC_SLACK:
                pass     # they really did move there (respawn, new round): accept, strike already counted
            else:
                st["pending"] = h.origin
                st["t"] = now
                strike(id, "teleport %.0f m in %.2f s" % [dist, dt])
                return []
        st["pending"] = Vector3(INF, INF, INF)
        st["wdist"] = float(st["wdist"]) + minf(dist, allowed)
        st["wtime"] = float(st["wtime"]) + dt
        if float(st["wtime"]) >= 2.0:
            var avg: float = float(st["wdist"]) / float(st["wtime"])
            if avg > Config.AC_MAX_AVG_SPEED:
                strike(id, "speed %.1f m/s" % avg)
            st["wdist"] = 0.0
            st["wtime"] = 0.0
        st["head"] = h.origin
        st["t"] = now
    var out_l := l
    var out_r := r
    var far := false
    for i in 2:
        var hand: Transform3D = l if i == 0 else r
        var d: Vector3 = hand.origin - h.origin
        if d.length() > Config.AC_MAX_REACH:
            if d.length() > Config.AC_MAX_REACH * 2.0:
                far = true
            hand.origin = h.origin + d.normalized() * Config.AC_MAX_REACH
        if i == 0:
            out_l = hand
        else:
            out_r = hand
    if far:
        strike(id, "arms far longer than a gorilla's", 0.5)
    return [h, out_l, out_r]
