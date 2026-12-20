extends Node
## Player settings edited on the in-world computer. Saved to user://settings.cfg.

signal changed

const PATH := "user://settings.cfg"
const NAME_MAX := 12
const NAME_MIN := 3

var player_name := ""
var color: Array = [5, 5, 5]        # red, green, blue, each 0-9
var color_custom := false           # false = use the stock skins
var turn_mode := "snap"             # off | snap | smooth
var turn_speed := 5                 # 1-9
var mic_mode := "on"                # off | on | ptt
var voice_on := true
var voice_far := false
var music_volume := 6                # 0-9
var queue := "default"              # default | casual | competitive
var group := ""


func _ready() -> void:
    load_settings()


func load_settings() -> void:
    var cfg := ConfigFile.new()
    if cfg.load(PATH) != OK:
        return
    player_name = str(cfg.get_value("s", "name", player_name))
    var c: Variant = cfg.get_value("s", "color", color)
    if c is Array and (c as Array).size() == 3:
        color = [clampi(int(c[0]), 0, 9), clampi(int(c[1]), 0, 9), clampi(int(c[2]), 0, 9)]
    color_custom = bool(cfg.get_value("s", "color_custom", color_custom))
    turn_mode = str(cfg.get_value("s", "turn_mode", turn_mode))
    turn_speed = clampi(int(cfg.get_value("s", "turn_speed", turn_speed)), 1, 9)
    mic_mode = str(cfg.get_value("s", "mic_mode", mic_mode))
    voice_on = bool(cfg.get_value("s", "voice_on", voice_on))
    voice_far = bool(cfg.get_value("s", "voice_far", voice_far))
    music_volume = clampi(int(cfg.get_value("s", "music_volume", music_volume)), 0, 9)
    queue = str(cfg.get_value("s", "queue", queue))
    group = str(cfg.get_value("s", "group", group))


func save_settings() -> void:
    var cfg := ConfigFile.new()
    cfg.set_value("s", "name", player_name)
    cfg.set_value("s", "color", color)
    cfg.set_value("s", "color_custom", color_custom)
    cfg.set_value("s", "turn_mode", turn_mode)
    cfg.set_value("s", "turn_speed", turn_speed)
    cfg.set_value("s", "mic_mode", mic_mode)
    cfg.set_value("s", "voice_on", voice_on)
    cfg.set_value("s", "voice_far", voice_far)
    cfg.set_value("s", "music_volume", music_volume)
    cfg.set_value("s", "queue", queue)
    cfg.set_value("s", "group", group)
    cfg.save(PATH)
    changed.emit()


func effective_name() -> String:
    if player_name != "":
        return player_name
    if PlayFab.display_name != "":
        return PlayFab.display_name
    return "GORILLA"


func try_set_name(n: String) -> String:
    ## Returns "" on success, or a short reason it was refused.
    var clean := ""
    for ch in n.to_upper():
        if (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9"):
            clean += ch
    if clean.length() < NAME_MIN:
        return "NAME MUST BE AT LEAST %d LETTERS OR NUMBERS" % NAME_MIN
    player_name = clean.substr(0, NAME_MAX)
    save_settings()
    return ""


func bump_color(channel: int) -> void:
    color[channel] = (int(color[channel]) + 1) % 10
    color_custom = true
    save_settings()


func color_value() -> Color:
    return Color(0.08 + 0.92 * float(color[0]) / 9.0, 0.08 + 0.92 * float(color[1]) / 9.0, 0.08 + 0.92 * float(color[2]) / 9.0)


func color_array() -> Array:
    ## What gets sent to other players; empty = stock skin.
    if color_custom:
        return color.duplicate()
    return []


func snap_degrees() -> float:
    return 15.0 + 5.0 * float(turn_speed)      # 20 .. 60


func smooth_degrees_per_second() -> float:
    return 40.0 + 20.0 * float(turn_speed)     # 60 .. 220
