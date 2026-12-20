extends Node
## Background music. Looks for assets/music/<mood>.(ogg|mp3|wav) and crossfades
## between moods: menu, night, day, chase. Missing files are skipped.

const Config := preload("res://scripts/config.gd")
const MOODS := ["menu", "night", "day", "chase"]
const EXTS := ["ogg", "mp3", "wav"]
const FADE_SPEED := 0.5            # volume units per second

var game: Node
var horror: Node
var players: Dictionary = {}       # mood -> AudioStreamPlayer
var level: Dictionary = {}         # mood -> current 0..1 fade


func _ready() -> void:
    for mood in MOODS:
        var stream: AudioStream = null
        for ext in EXTS:
            var path := "res://assets/music/%s.%s" % [mood, ext]
            if ResourceLoader.exists(path):
                stream = load(path) as AudioStream
                if stream != null:
                    break
        if stream == null:
            continue
        if stream is AudioStreamOggVorbis:
            (stream as AudioStreamOggVorbis).loop = true
        elif stream is AudioStreamMP3:
            (stream as AudioStreamMP3).loop = true
        elif stream is AudioStreamWAV:
            (stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
            (stream as AudioStreamWAV).loop_end = (stream as AudioStreamWAV).data.size() / 2
        var p := AudioStreamPlayer.new()
        p.stream = stream
        p.volume_db = -80.0
        add_child(p)
        p.play()
        players[mood] = p
        level[mood] = 0.0


func _mood() -> String:
    if game == null or not game.in_room:
        return "menu"
    var me: Node = game._local_player()
    if me != null and game.phase == "playing":
        var pid = me.get("peer_id")
        if game.infected.has(pid):
            return "chase"
        var my_pos: Vector3 = me.get("head_xf").origin
        for id in game.infected:
            if game.players.has(id) and game.players[id] != me:
                if my_pos.distance_to(game.players[id].get("head_xf").origin) < 12.0:
                    return "chase"
    if horror != null and float(horror.get("day")) > 0.5:
        return "day"
    return "night"


func _process(delta: float) -> void:
    if players.is_empty():
        return
    var want := _mood()
    # if the wanted mood has no track, fall back so something still plays
    if not players.has(want):
        for alt in ["night", "menu", "day"]:
            if players.has(alt):
                want = alt
                break
    var master := float(Settings.music_volume) / 9.0
    for mood in players:
        var target := 1.0 if mood == want else 0.0
        level[mood] = move_toward(level[mood], target, FADE_SPEED * delta)
        var amp: float = level[mood] * master * 0.8
        (players[mood] as AudioStreamPlayer).volume_db = linear_to_db(amp) if amp > 0.001 else -80.0
