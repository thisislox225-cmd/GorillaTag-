extends RefCounted
## Tuning knobs. Everything you are likely to want to change lives here.

# ---- Networking --------------------------------------------------------
# "menu"   : show the in-game menu (quick play / rooms / codes / cosmetics)
# "host"   : skip the menu, host a public room (command line: --host)
# "join"   : skip the menu, connect to DEFAULT_ADDRESS (command line: --join=IP)
# "server" : headless dedicated server (command line: --server)
const DEFAULT_MODE := "menu"
const DEFAULT_ADDRESS := "127.0.0.1"
const PORT := 7777
const MAX_PLAYERS := 12
const NET_RATE := 30.0          # pose updates per second per player

# ---- Rounds (infection mode) ------------------------------------------
const MIN_PLAYERS := 2
const COUNTDOWN := 5.0
const ROUND_TIME := 120.0
const INTERMISSION := 6.0
const TAG_DISTANCE := 0.45      # metres between an infected hand/head and a target
const TAG_IMMUNITY := 1.0       # seconds

# ---- Gorilla Tag locomotion (values from the original GorillaLocomotion Player prefab)
const GRAVITY := 9.81
const VELOCITY_HISTORY := 8     # frames averaged to get your launch velocity
const MAX_ARM_LENGTH := 1.5     # hands are clamped to this distance from the head
const UNSTICK_DISTANCE := 1.0   # a pinned hand further than this from the controller is released
const VELOCITY_LIMIT := 0.4     # slower than this (m/s) and you don't launch
const MAX_JUMP_SPEED := 6.5     # m/s cap
const JUMP_MULT := 1.1
# Infected players launch faster (from the Roblox GorillaTag round config: fastJumpLimit 8.5, fastJumpMultiplier 1.3)
const INFECTED_MAX_JUMP_SPEED := 8.5
const INFECTED_JUMP_MULT := 1.3
const HAND_RADIUS := 0.05       # "minimumRaycastDistance"
const HEAD_RADIUS := 0.15
const SLIDE_FACTOR := 0.03      # how much a hand slides when braced with both hands
const PRECISION := 0.995
# ---- Anti-cheat (scripts/anticheat.gd, runs on the room's host) ------------
const AC_ENABLED := true
const AC_MAX_SPEED := 45.0          # m/s: faster than this between two updates = teleport (falling is ~35)
const AC_SLACK := 2.0               # metres of grace on top of that
const AC_MAX_AVG_SPEED := 18.0      # m/s averaged over 2 s: faster = speed hack
const AC_MAX_REACH := 1.85          # metres a hand may be from the head (MAX_ARM_LENGTH plus lag)
const AC_KICK_STRIKES := 6.0        # strikes (they fade one per AC_DECAY_SECONDS) before a kick
const AC_DECAY_SECONDS := 10.0
const AC_LOCKOUT_SECONDS := 600.0   # first kick = 10 minutes out of this server, doubles every time
const KILL_Y := -70.0           # falling below this respawns you

# ---- Map ----------------------------------------------------------------
# Forest pit floor, found from the map data (ground is around y = -0.6 there)
const SPAWN_CENTER := Vector3(67.1, 12.3, -83.1)
const SPAWN_SPREAD := 3.0
# The Stump = the tree room with the computer (found in the map data: the computer is at about 6.5, 9.4, -13.6).
const SPAWN_IN_STUMP := true                      # spawn in the Stump instead of the forest pit
const STUMP_CENTER := Vector3(67.1, 11.3, -83.1)    # floor level of the tree room
const STUMP_SAFE_RADIUS := 5.5                    # horizontal size of the safe zone
const STUMP_SAFE_BELOW := 1.5                     # safe zone goes this far below the floor
const STUMP_SAFE_ABOVE := 6.0                     # ...and this far above it
# Meshes using these materials get no collision (foliage you shouldn't stick to)
const NO_COLLISION_MATERIALS := ["leaves", "bush", "branch"]
# The big sky ball (daytime clouds) around the map: drawn, but you cannot stand on or hit it.
# horror.gd dims it at night. Past MAP_RADIUS you are outside the world and get put back.
const SKY_NODE := "Sphere"
const MAP_RADIUS := 335.0
# The stump computer: where you stand before joining a room (found from the map data).
# The rig is lowered a little so the keyboard sits at hand height for a standing player.
const COMPUTER_STAND := Vector3(68.22, 11.30, -82.69)
const COMPUTER_YAW := -1.1818                      # radians: turns the player to face the screen
const COMPUTER_CAM_POS := Vector3(67.84, 12.31, -82.94)     # desktop (no headset) view of the screen
const COMPUTER_CAM_LOOK := Vector3(68.876, 11.992, -83.365)
const COMPUTER_FILL_POS := Vector3(68.7, 12.7, -83.0)       # light over the computer
const COMPUTER_RIG_Y_OFFSET := -0.3

# ---- PlayFab -------------------------------------------------------------
# Your Title ID (PlayFab Game Manager > Settings > API Features). Safe to ship.
# NEVER put the secret key in here - it goes in the PLAYFAB_SECRET_KEY
# environment variable on the machine that runs the game server.
const PLAYFAB_TITLE_ID := "16C709"
# If true, a server refuses anyone it can't verify through PlayFab
const REQUIRE_AUTH := false
# Local testing only: make every player an owner when PlayFab isn't set up
const DEV_ALL_OWNER := false

# ---- Rooms / lobby -------------------------------------------------------
const CODE_LENGTH := 4
const LOBBY_HEARTBEAT := 30.0
const LOBBY_STALE_SECONDS := 100.0
# If UPnP can't open your router, set the public IP people should connect to
const PUBLIC_IP_OVERRIDE := ""
# Roles come from the PlayFab "role" read-only player data: "owner" or "mod"
const OWNER_ROOM_ROLES := ["owner", "mod"]

# ---- Owner room guns -----------------------------------------------------
const GUN_ROLES := ["owner"]
const GUN_RANGE := 60.0
const GUN_COOLDOWN := 0.4
const BAN_CHARGE_SECONDS := 1.0
const BAN_HOURS := 0.0          # 0 = permanent

# ---- Cosmetics -----------------------------------------------------------
const OWNER_OWNS_ALL := true    # the owner role can wear every cosmetic
const MAX_EQUIPPED := 4

# ---- TR33 stalker (scripts/stalker.gd) -------------------------------------
const STALKER_CODE := "TR33"        # joining the room with this code spawns it
const STALKER_PC_ONLY := true       # true = only when playing on the computer (no headset)
const STALKER_DELAY := 6.0          # seconds after joining before it appears
const STALKER_SPAWN_DISTANCE := 16.0
const STALKER_POINT_TIME := 4.0     # seconds spent pointing at your name
const STALKER_SPEED := 3.0          # m/s at first (PC walk speed is 4.5)
const STALKER_RAMP := 0.15          # extra m/s per second of chasing
const STALKER_SPEED_MAX := 6.5
const STALKER_REACH := 0.9          # arm reach, metres
const STALKER_GRAB_TIME := 0.35     # time for the palm to reach your face
const STALKER_EYE_HEIGHT := 1.1     # tune to the rig's size
const STALKER_SIGHT_RANGE := 30.0   # how far it can see you (needs a clear line)
const STALKER_FOV_DEG := 140.0      # width of its view cone
const STALKER_HEAR_PER_SPEED := 4.0 # hearing radius per m/s of your movement
const STALKER_HEAR_MAX := 22.0      # loudest it can hear (sprinting, jumping)
const STALKER_LOSE_TIME := 3.0      # seconds without seeing/hearing you before it searches
const STALKER_SEARCH_TIME := 14.0   # seconds it searches before it finds you anyway
const STALKER_STANDOFF := 3.5       # how close it gets to the Stump while you are safe in it

# ---- Day / night (scripts/horror.gd) -------------------------------------
const DAY_ENABLED := true
const DAY_WAIT_MIN := 150.0         # seconds of night before a day can start
const DAY_WAIT_MAX := 300.0
const DAY_LENGTH_MIN := 50.0        # seconds a day lasts
const DAY_LENGTH_MAX := 90.0
const DAY_FADE := 6.0               # seconds to fade between night and day

# ---- Stump light ------------------------------------------------------------
const STUMP_LIGHT_ENERGY := 2.4
const STUMP_LIGHT_RANGE := 9.0
