extends Node
## Horror director: ambient audio, heartbeat when an infected player is
## close, lightning-like flicker of the moon and random distant noises.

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


func _ready() -> void:
    drone = _player("drone.wav", -9.0, true)
    beat = _player("heartbeat.wav", -4.0, false)
    sting = _player("stinger.wav", -2.0, false)
    whisper = _player("whisper.wav", -14.0, false)
    if drone.stream != null:
        drone.play()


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


func _process(delta: float) -> void:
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
        _flicker -= delta
        if _flicker <= 0.0:
            moon.light_energy = 0.25
            _flicker = randf_range(6.0, 20.0) if randf() > 0.3 else 0.06
        else:
            moon.light_energy = lerpf(moon.light_energy, 0.25, delta * 6.0)
