extends Node
## Horror director: ambient audio, heartbeat when an infected player is
## close, lightning-like flicker of the moon and random distant noises.

const Config := preload("res://scripts/config.gd")
const DIR := "res://assets/audio/"

var game: Node
var moon: DirectionalLight3D
var env: Environment
var drone: AudioStreamPlayer
var beat: AudioStreamPlayer
var sting: AudioStreamPlayer
var whisper: AudioStreamPlayer
var _beat_t := 0.0
var _whisper_t := 12.0
var _flicker := 0.0
var _was_infected := false

# day / night
var day := 0.0                     # 0 = night, 1 = full daylight
var _day_goal := 0.0
var _day_timer := 0.0
var _night := {}
const DAY_SKY := Color(0.55, 0.74, 0.96)
const DAY_AMBIENT := Color(0.62, 0.68, 0.76)
const DAY_FOG := Color(0.72, 0.82, 0.92)
const DAY_SUN := Color(1.0, 0.95, 0.85)


func _ready() -> void:
    drone = _player("drone.wav", -9.0, true)
    beat = _player("heartbeat.wav", -4.0, false)
    sting = _player("stinger.wav", -2.0, false)
    whisper = _player("whisper.wav", -14.0, false)
    if drone.stream != null:
        drone.play()
    _day_timer = randf_range(Config.DAY_WAIT_MIN, Config.DAY_WAIT_MAX)
    if env != null:
        _night = {
            "sky": env.background_color, "amb": env.ambient_light_color, "amb_e": env.ambient_light_energy,
            "fog": env.fog_light_color, "fog_d": env.fog_density, "sat": env.adjustment_saturation,
        }
    if moon != null:
        _night["sun"] = moon.light_color


func _player(file: String, db: float, loop: bool) -> AudioStreamPlayer:
    var p := AudioStreamPlayer.new()
    var s := load(DIR + file) as AudioStream
    if s is AudioStreamWAV and loop:
        var w := s as AudioStreamWAV
        w.loop_mode = AudioStreamWAV.LOOP_FORWARD
        w.loop_begin = 0
        w.loop_end = w.data.size() / 2        # mono, 16-bit
    p.stream = s
    p.volume_db = db
    add_child(p)
    return p


func _local() -> Node3D:
    for id in game.players:
        var pl = game.players[id]
        if pl != null and pl.get("is_local"):
            return pl
    return null


func _update_day(delta: float) -> void:
    if not Config.DAY_ENABLED or env == null or _night.is_empty():
        return
    _day_timer -= delta
    if _day_timer <= 0.0:
        if _day_goal < 0.5:
            _day_goal = 1.0
            _day_timer = randf_range(Config.DAY_LENGTH_MIN, Config.DAY_LENGTH_MAX)
            game.say("The sun comes out...", 6.0)
        else:
            _day_goal = 0.0
            _day_timer = randf_range(Config.DAY_WAIT_MIN, Config.DAY_WAIT_MAX)
            game.say("Night falls.", 6.0)
    day = move_toward(day, _day_goal, delta / maxf(Config.DAY_FADE, 0.1))
    var k := smoothstep(0.0, 1.0, day)
    env.background_color = (_night["sky"] as Color).lerp(DAY_SKY, k)
    env.ambient_light_color = (_night["amb"] as Color).lerp(DAY_AMBIENT, k)
    env.ambient_light_energy = lerpf(float(_night["amb_e"]), 1.0, k)
    env.fog_light_color = (_night["fog"] as Color).lerp(DAY_FOG, k)
    env.fog_density = lerpf(float(_night["fog_d"]), 0.004, k)
    env.adjustment_saturation = lerpf(float(_night["sat"]), 1.0, k)
    if moon != null and _night.has("sun"):
        moon.light_color = (_night["sun"] as Color).lerp(DAY_SUN, k)


var _sky_mats: Array = []          # [material, original emission energy]
var _sky_tried := false


func _update_sky() -> void:
    ## The map's sky ball is the daytime clouds: full brightness by day, nearly black at night.
    if not _sky_tried and game.map_root != null:
        _sky_tried = true
        var sky := game.map_root.find_child(Config.SKY_NODE, true, false) as MeshInstance3D
        if sky != null and sky.mesh != null:
            sky.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
            for s in sky.mesh.get_surface_count():
                var m := sky.mesh.surface_get_material(s) as StandardMaterial3D
                if m == null:
                    continue
                var mc := m.duplicate() as StandardMaterial3D
                mc.disable_fog = true
                sky.set_surface_override_material(s, mc)
                _sky_mats.append([mc, mc.emission_energy_multiplier, mc.albedo_color])
    var k := smoothstep(0.0, 1.0, day)
    var f := lerpf(0.04, 1.0, k)
    for e in _sky_mats:
        var mm: StandardMaterial3D = e[0]
        mm.emission_energy_multiplier = float(e[1]) * f
        mm.albedo_color = (e[2] as Color) * Color(f, f, f, 1.0)


func _process(delta: float) -> void:
    _update_day(delta)
    _update_sky()
    var me := _local()
    if me == null:
        return
    var mine_infected: bool = game.infected.has(me.get("peer_id"))
    if mine_infected and not _was_infected and game.phase == "playing":
        sting.play()
    _was_infected = mine_infected

    # heartbeat: faster and louder the closer the nearest monster is
    var nearest := 999.0
    if not mine_infected and game.phase == "playing":
        var my_pos: Vector3 = me.get("head_xf").origin
        for id in game.infected:
            if game.players.has(id):
                var o = game.players[id]
                if o != me:
                    nearest = minf(nearest, my_pos.distance_to(o.get("head_xf").origin))
    if nearest < 30.0:
        var closeness := 1.0 - nearest / 30.0
        _beat_t -= delta
        if _beat_t <= 0.0:
            beat.volume_db = lerpf(-22.0, 0.0, closeness)
            beat.pitch_scale = lerpf(0.9, 1.4, closeness)
            beat.play()
            _beat_t = lerpf(1.3, 0.45, closeness)
        drone.volume_db = lerpf(-9.0, -3.0, closeness)
    else:
        drone.volume_db = lerpf(drone.volume_db, -9.0, delta)

    _whisper_t -= delta
    if _whisper_t <= 0.0:
        whisper.pitch_scale = randf_range(0.6, 1.1)
        whisper.play()
        _whisper_t = randf_range(15.0, 40.0)

    # the moon stutters, rarely
    if moon != null:
        var base := lerpf(0.25, 1.3, smoothstep(0.0, 1.0, day))
        _flicker -= delta
        if _flicker <= 0.0:
            moon.light_energy = base
            _flicker = randf_range(6.0, 20.0) if randf() > 0.3 else 0.06
        else:
            moon.light_energy = lerpf(moon.light_energy, base, delta * 6.0)
