extends Node
## Experimental voice chat. Off until MIC is turned on from the computer.
## Sound is sent as small 8-bit compressed chunks (about 12 KB/s per speaker)
## and played back from the speaker's head, so it fades with distance.

const RATE := 12000
const CHUNK := 480                  # 40 ms
const BUS := "VoiceCapture"
const GAIN := 2.0
const GATE := 0.012

var game: Node
var capture: AudioEffectCapture
var mic_player: AudioStreamPlayer
var _mic_ready := false
var _in_rate := 48000.0
var _acc_sum := 0.0
var _acc_n := 0
var _phase := 0.0
var _pending := PackedFloat32Array()
var _hang := 0.0
var _speakers: Dictionary = {}      # peer id -> {"player": AudioStreamPlayer3D, "pb": AudioStreamGeneratorPlayback}


func _ready() -> void:
    if game != null and game.get("mode") == "server":
        return
    Settings.changed.connect(_settings_changed)
    _settings_changed()


func _settings_changed() -> void:
    if Settings.mic_mode != "off":
        _start_mic()
    elif _mic_ready and mic_player != null:
        mic_player.stop()
        _mic_ready = false
    for id in _speakers:
        var p: AudioStreamPlayer3D = _speakers[id]["player"]
        p.unit_size = 14.0 if Settings.voice_far else 5.0


func _start_mic() -> void:
    if _mic_ready:
        return
    if not bool(ProjectSettings.get_setting("audio/driver/enable_input", false)):
        push_warning("Voice: audio input is disabled in the project settings.")
        return
    if OS.get_name() == "Android":
        OS.request_permission("RECORD_AUDIO")
        if not get_tree().on_request_permissions_result.is_connected(_on_permission):
            get_tree().on_request_permissions_result.connect(_on_permission)
    var idx := AudioServer.get_bus_index(BUS)
    if idx == -1:
        idx = AudioServer.bus_count
        AudioServer.add_bus(idx)
        AudioServer.set_bus_name(idx, BUS)
        capture = AudioEffectCapture.new()
        AudioServer.add_bus_effect(idx, capture)
        AudioServer.set_bus_mute(idx, true)      # never play your own mic back
    else:
        capture = AudioServer.get_bus_effect(idx, 0) as AudioEffectCapture
    if mic_player == null:
        mic_player = AudioStreamPlayer.new()
        mic_player.stream = AudioStreamMicrophone.new()
        mic_player.bus = BUS
        add_child(mic_player)
    mic_player.play()
    _in_rate = AudioServer.get_mix_rate()
    _mic_ready = true


func _on_permission(permission: String, granted: bool) -> void:
    if permission == "android.permission.RECORD_AUDIO" and granted and mic_player != null:
        mic_player.stop()
        mic_player.play()


func _talking() -> bool:
    if Settings.mic_mode == "on":
        return true
    if Settings.mic_mode == "ptt":
        var hands: Array = game.call("hand_nodes")
        if hands.size() > 0 and hands[0] is XRController3D:
            return (hands[0] as XRController3D).is_button_pressed("grip_click")
        return Input.is_key_pressed(KEY_V)
    return false


func _process(delta: float) -> void:
    _update_speakers()
    if not _mic_ready or capture == null:
        return
    var avail := capture.get_frames_available()
    if avail <= 0:
        return
    var frames := capture.get_buffer(avail)
    var in_room: bool = bool(game.get("in_room")) and multiplayer.has_multiplayer_peer() and multiplayer.get_peers().size() > 0
    if not in_room or not _talking():
        _pending.clear()
        return
    var step := _in_rate / float(RATE)
    for f in frames:
        _acc_sum += (f.x + f.y) * 0.5
        _acc_n += 1
        _phase += 1.0
        if _phase >= step:
            _phase -= step
            _pending.append(_acc_sum / float(_acc_n))
            _acc_sum = 0.0
            _acc_n = 0
    while _pending.size() >= CHUNK:
        var chunk := _pending.slice(0, CHUNK)
        _pending = _pending.slice(CHUNK)
        _send(chunk, delta)


func _send(chunk: PackedFloat32Array, delta: float) -> void:
    var sum := 0.0
    for v in chunk:
        sum += v * v
    var rms := sqrt(sum / float(chunk.size()))
    if Settings.mic_mode == "on":
        if rms >= GATE:
            _hang = 0.4
        else:
            _hang -= 0.04
            if _hang <= 0.0:
                return
    var out := PackedByteArray()
    out.resize(chunk.size())
    var denom := log(256.0)
    for i in chunk.size():
        var x := clampf(chunk[i] * GAIN, -1.0, 1.0)
        var y := signf(x) * log(1.0 + 255.0 * absf(x)) / denom
        out[i] = clampi(int(round(y * 127.0)) + 128, 0, 255)
    rpc("_net_voice", out)


@rpc("any_peer", "call_remote", "unreliable")
func _net_voice(data: PackedByteArray) -> void:
    if multiplayer.is_server() and game != null:
        var sender := multiplayer.get_remote_sender_id()
        if sender != multiplayer.get_unique_id():
            if data.size() > 640 or not game.ac.rate_ok(sender, "voice", 60.0, 90.0):
                return
    if game == null or game.get("mode") == "server" or not Settings.voice_on:
        return
    var id := multiplayer.get_remote_sender_id()
    var sp: Dictionary = _speaker(id)
    if sp.is_empty():
        return
    var pb: AudioStreamGeneratorPlayback = sp["pb"]
    var n := mini(data.size(), pb.get_frames_available())
    if n <= 0:
        return
    var buf := PackedVector2Array()
    buf.resize(n)
    for i in n:
        var y := (float(data[i]) - 128.0) / 127.0
        var x := signf(y) * (pow(256.0, absf(y)) - 1.0) / 255.0
        buf[i] = Vector2(x, x)
    pb.push_buffer(buf)


func _speaker(id: int) -> Dictionary:
    if _speakers.has(id):
        return _speakers[id]
    if not (game.get("players") as Dictionary).has(id):
        return {}
    var gen := AudioStreamGenerator.new()
    gen.mix_rate = RATE
    gen.buffer_length = 0.5
    var p := AudioStreamPlayer3D.new()
    p.stream = gen
    p.unit_size = 14.0 if Settings.voice_far else 5.0
    p.max_distance = 80.0
    add_child(p)
    p.play()
    var entry := {"player": p, "pb": p.get_stream_playback()}
    _speakers[id] = entry
    return entry


func _update_speakers() -> void:
    var players: Dictionary = game.get("players")
    for id in _speakers.keys():
        if not players.has(id):
            (_speakers[id]["player"] as Node).queue_free()
            _speakers.erase(id)
            continue
        var head: Transform3D = players[id].get("head_xf")
        (_speakers[id]["player"] as Node3D).global_position = head.origin
