extends CanvasLayer
## On-screen controls for phones: a joystick (left), drag-to-look (right half of the screen),
## a JUMP button, a FLASH (flashlight) button and a MENU button. Created by game.gd only when
## the game runs on a touchscreen without a headset.

signal menu_pressed

var move := Vector2.ZERO            # x = right, y = forward (-1..1)
var jump_held := false
var flash_pressed := false          # true for one frame after FLASH is tapped
var _look := Vector2.ZERO           # accumulated look movement, in pixels

var _stick_id := -1
var _stick_origin := Vector2.ZERO
var _stick_pos := Vector2.ZERO
var _look_id := -1
var _jump_id := -1
var _flash_id := -1
var _menu_id := -1
var _ui: Control
var _scale := 1.0
var hidden_for_menu := false


func _ready() -> void:
    layer = 50
    _ui = Control.new()
    _ui.set_anchors_preset(Control.PRESET_FULL_RECT)
    _ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _ui.draw.connect(_draw_ui)
    add_child(_ui)


func _process(_d: float) -> void:
    flash_pressed = false
    _scale = clampf(minf(_ui.size.x, _ui.size.y) / 720.0, 0.8, 2.2)
    _ui.queue_redraw()


func consume_look() -> Vector2:
    var l := _look
    _look = Vector2.ZERO
    return l


# ---- button rectangles (screen pixels) -------------------------------------
func _jump_center() -> Vector2:
    return Vector2(_ui.size.x - 150.0 * _scale, _ui.size.y - 150.0 * _scale)


func _flash_center() -> Vector2:
    return Vector2(_ui.size.x - 300.0 * _scale, _ui.size.y - 110.0 * _scale)


func _menu_rect() -> Rect2:
    return Rect2(_ui.size.x - 150.0 * _scale, 20.0 * _scale, 130.0 * _scale, 64.0 * _scale)


func _stick_zone(p: Vector2) -> bool:
    return p.x < _ui.size.x * 0.4 and p.y > _ui.size.y * 0.35


func _input(event: InputEvent) -> void:
    var t := event as InputEventScreenTouch
    if t != null:
        if t.pressed:
            _press(t.index, t.position)
        else:
            _release(t.index)
        return
    var d := event as InputEventScreenDrag
    if d == null:
        return
    if d.index == _stick_id:
        var v := d.position - _stick_origin
        var radius := 90.0 * _scale
        if v.length() > radius:
            v = v.normalized() * radius
        _stick_pos = _stick_origin + v
        move = Vector2(v.x, -v.y) / radius
    elif d.index == _look_id:
        _look += d.relative


func _press(index: int, p: Vector2) -> void:
    if _menu_rect().has_point(p):
        _menu_id = index
        menu_pressed.emit()
        return
    if hidden_for_menu:
        return
    if p.distance_to(_jump_center()) < 80.0 * _scale:
        _jump_id = index
        jump_held = true
    elif p.distance_to(_flash_center()) < 55.0 * _scale:
        _flash_id = index
        flash_pressed = true
    elif _stick_zone(p) and _stick_id == -1:
        _stick_id = index
        _stick_origin = p
        _stick_pos = p
    elif _look_id == -1:
        _look_id = index


func _release(index: int) -> void:
    if index == _stick_id:
        _stick_id = -1
        move = Vector2.ZERO
    elif index == _look_id:
        _look_id = -1
    elif index == _jump_id:
        _jump_id = -1
        jump_held = false
    elif index == _flash_id:
        _flash_id = -1
    elif index == _menu_id:
        _menu_id = -1


func release_all() -> void:
    _stick_id = -1
    _look_id = -1
    _jump_id = -1
    _flash_id = -1
    move = Vector2.ZERO
    jump_held = false


# ---- drawing --------------------------------------------------------------------
func _draw_ui() -> void:
    var font := ThemeDB.fallback_font
    var s := _scale
    # menu button is always there
    var mr := _menu_rect()
    _ui.draw_rect(mr, Color(0, 0, 0, 0.45), true)
    _ui.draw_rect(mr, Color(0.2, 1.0, 0.2, 0.9), false, 2.0)
    _ui.draw_string(font, mr.position + Vector2(18.0 * s, 42.0 * s), "MENU", HORIZONTAL_ALIGNMENT_LEFT, -1, int(28.0 * s), Color(0.6, 1.0, 0.6))
    if hidden_for_menu:
        return
    var base := _stick_origin if _stick_id != -1 else Vector2(170.0 * s, _ui.size.y - 170.0 * s)
    var knob := _stick_pos if _stick_id != -1 else base
    _ui.draw_circle(base, 90.0 * s, Color(0, 0, 0, 0.28))
    _ui.draw_arc(base, 90.0 * s, 0.0, TAU, 48, Color(0.2, 1.0, 0.2, 0.7), 3.0)
    _ui.draw_circle(knob, 38.0 * s, Color(0.2, 1.0, 0.2, 0.55))
    var jc := _jump_center()
    _ui.draw_circle(jc, 80.0 * s, Color(0.2, 1.0, 0.2, 0.5 if jump_held else 0.25))
    _ui.draw_arc(jc, 80.0 * s, 0.0, TAU, 48, Color(0.2, 1.0, 0.2, 0.9), 3.0)
    _ui.draw_string(font, jc + Vector2(-42.0 * s, 10.0 * s), "JUMP", HORIZONTAL_ALIGNMENT_LEFT, -1, int(30.0 * s), Color(0.8, 1.0, 0.8))
    var fc := _flash_center()
    _ui.draw_circle(fc, 55.0 * s, Color(1.0, 0.9, 0.3, 0.25))
    _ui.draw_arc(fc, 55.0 * s, 0.0, TAU, 40, Color(1.0, 0.9, 0.3, 0.9), 3.0)
    _ui.draw_string(font, fc + Vector2(-32.0 * s, 8.0 * s), "LIGHT", HORIZONTAL_ALIGNMENT_LEFT, -1, int(22.0 * s), Color(1.0, 0.95, 0.6))
