import asyncio
import json
import math
import secrets
import string
import time
import hashlib
import hmac
import os
from weakref import WeakKeyDictionary
import sqlite3
import logging
import socket as _socket

logging.basicConfig(level=logging.INFO, format='%(asctime)s %(message)s')
log = logging.getLogger(__name__)

# Entitlements
ENTITLEMENTS_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'war_entitlements.json')

# All icon keys the client can offer, grouped by how they unlock. Kept in step
# with DEV/icon_order.md by tests/test_protocol_contracts.py.
FREE_ICONS = {
    'jimbo', 'blueprint', 'brainstorm', 'verity', 'sock_and_buskin',
    'photograph', 'drool', 'stencil', 'spades', 'hearts', 'clubs', 'diamonds',
    'spades_hc', 'hearts_hc', 'clubs_hc', 'diamonds_hc',
    'ralsei', 'eight_ball', 'even_steven', 'odd_todd', 'missing',
    'azure', 'flowery', 'pig', 'persona',
    'raised_fist', 'popcorn', 'gift_card', 'stamp', 'superposition',
    'fibonacci', 'scholar', 'ride_the_bus', 'pareidolia', 'brutalists_heart',
    'chud', 'sob', 'tasque_manager',
    'mizzle', 'ironclad', 'rodeo_abandoned_by_god', 'three_cheers_one', 'three_cheers_two',
    'printer',
}

SPECIAL_ICONS = {
    'bean', 'zaino', 'doc', 'murphy', 'thunderedge', 'soulware',
    'sheila', 'astra', 'lizie', 'inky', 'revo', 'argel', 'baggute',
    'amolyte', 'gabby', 'willow',
    'george_the_rat', 'fir', 'belenos_bear', 'vagabond',
    'the_unseen_explosion', 'roffle',
}

def _ach(threshold=None, stat=None, reserved=False):
    """One achievement definition.

    threshold - client sends incrementAchievement and the server accumulates
                until this many; None means a one-off claim.
    stat      - (name, count) the relay awards by itself from game_results;
                names live in STAT_QUERIES.
    reserved  - defined but not handed out yet (no client tracking or sheet
                row), so claims for it are ignored. Admin grants still work.
    """
    return {'threshold': threshold, 'stat': stat, 'reserved': reserved}

# Key -> definition. The icon a key unlocks is the key itself; add 'icon' here
# if an achievement ever needs to hand out a different one.
ACHIEVEMENTS = {
    'jolly':         _ach(),
    'oops':          _ach(),
    'droll':         _ach(),
    'meta':          _ach(stat=('matches', 100)),
    'brilliant':     _ach(stat=('wins', 10)),
    'blunder':       _ach(stat=('losses', 10)),
    'the_soul':      _ach(),
    'oneshot':       _ach(threshold=100),
    'egg':           _ach(),
    'bloodstone':    _ach(threshold=100),
    'pizza':         _ach(threshold=250),
    'riff_raff':     _ach(),
    'garygpt':       _ach(),
    'missing_joker': _ach(),
    'cola':          _ach(),
    'osage':         _ach(threshold=1000),
    'stone':         _ach(threshold=100),
    'gold':          _ach(threshold=100),
    'steel':         _ach(threshold=100),
    'wild':          _ach(threshold=100),
    'mult':          _ach(threshold=100),
    'lucky':         _ach(threshold=100),
    'white_stake':   _ach(threshold=10),
    'red_stake':     _ach(threshold=10),
    'green_stake':   _ach(threshold=10),
    'blue_stake':    _ach(threshold=10),
    'black_stake':   _ach(threshold=10),
    'purple_stake':  _ach(threshold=10),
    'orange_stake':  _ach(threshold=10),
    'gold_stake':    _ach(threshold=10),
    'jimbo_stake':   _ach(),             # auto-granted when all 8 vanilla stakes earned
    'red_deck':      _ach(threshold=10),
    'blue_deck':     _ach(threshold=10),
    'yellow_deck':   _ach(threshold=10),
    'green_deck':    _ach(threshold=10),
    'black_deck':    _ach(threshold=10),
    'ghost_deck':    _ach(threshold=10),
    'painted_deck':  _ach(threshold=10),
    'plasma_deck':   _ach(threshold=10),
    'red_seal':      _ach(threshold=100),
    'blue_seal':     _ach(threshold=100),
    'gold_seal':     _ach(threshold=100),
    'ultrakill_v1':  _ach(threshold=250),
    'purple_seal':   _ach(threshold=100),
    'eyes':          _ach(),
    'hack':          _ach(),
    'hit_the_road':  _ach(),
    'supernova':     _ach(),
    'anaglyph_deck': _ach(threshold=10),
    'black_hole':    _ach(),
    'canio':         _ach(),
    'chicot':        _ach(),
    'perkeo':        _ach(),
    'tribuolet':     _ach(),
    'yorick':        _ach(),
    'windows_7':     _ach(),
}

# Stake keys that must all be earned to auto-grant jimbo_stake.
VANILLA_STAKE_KEYS = frozenset({
    'white_stake', 'red_stake', 'green_stake', 'blue_stake',
    'black_stake', 'purple_stake', 'orange_stake', 'gold_stake',
})

# Derived views, so handlers never carry a second copy of these lists.
ACHIEVEMENT_ICONS      = {k: v.get('icon') or k for k, v in ACHIEVEMENTS.items()}
ACHIEVEMENT_THRESHOLDS = {k: v['threshold'] for k, v in ACHIEVEMENTS.items() if v['threshold']}
KNOWN_ICONS            = FREE_ICONS | SPECIAL_ICONS | set(ACHIEVEMENT_ICONS)

STAT_QUERIES = {
    'matches': "SELECT COUNT(*) FROM game_results WHERE user_id=?",
    'wins':    "SELECT COUNT(*) FROM game_results WHERE user_id=? AND won=1",
    'losses':  "SELECT COUNT(*) FROM game_results WHERE user_id=? AND won=0",
}

def get_user_entitlements(username):
    if not username:
        return []
    row = db.execute("SELECT id FROM users WHERE username=? COLLATE NOCASE", (username,)).fetchone()
    if not row:
        return []
    rows = db.execute("SELECT key FROM user_entitlements WHERE user_id=?", (row['id'],)).fetchall()
    return [r['key'] for r in rows]

def get_achievement_progress(username):
    """key -> how far the account is towards each counted achievement.

    Threshold achievements (the ones the client increments) read their counter
    row; stat achievements are derived from game_results. Keys the account has
    not started report 0 so the client can show the target regardless.
    """
    row = db.execute("SELECT id FROM users WHERE username=? COLLATE NOCASE", (username,)).fetchone()
    if not row:
        return {}
    uid = row['id']
    out = {key: 0 for key in ACHIEVEMENT_THRESHOLDS}
    for r in db.execute("SELECT key, count FROM achievement_counters WHERE user_id=?", (uid,)):
        if r['key'] in out:
            out[r['key']] = r['count']
    for key, defn in ACHIEVEMENTS.items():
        if defn['stat']:
            statname, _target = defn['stat']
            got = db.execute(STAT_QUERIES[statname], (uid,)).fetchone()[0]
            out[key] = got
    return out

def validate_icon(username, icon_key):
    if not icon_key or icon_key == 'default':
        return icon_key or 'default'
    # Reject keys that aren't registered icons at all.
    if icon_key not in KNOWN_ICONS:
        return 'default'
    # Entitlement gating is enforced on the client at selection time;
    # for cross-player display we trust any known key.
    return icon_key

def grant_achievement(username, ach_key):
    if not username:
        return False
    icon_key = ACHIEVEMENT_ICONS.get(ach_key)
    if not icon_key:
        return False
    row = db.execute("SELECT id FROM users WHERE username=? COLLATE NOCASE", (username,)).fetchone()
    if not row:
        return False
    existing = db.execute("SELECT 1 FROM user_entitlements WHERE user_id=? AND key=?", (row['id'], icon_key)).fetchone()
    if existing:
        return False
    db.execute("INSERT INTO user_entitlements (user_id, key) VALUES (?,?)", (row['id'], icon_key))
    db.commit()
    log.info(f"achievement {ach_key} granted")
    return True

def increment_achievement_counter(uid, key, amount):
    """Add amount to the counter; return True if the threshold is now met."""
    threshold = ACHIEVEMENT_THRESHOLDS.get(key)
    if not threshold or amount <= 0:
        return False
    db.execute(
        "INSERT INTO achievement_counters (user_id, key, count) VALUES (?,?,?) "
        "ON CONFLICT(user_id, key) DO UPDATE SET count = count + excluded.count",
        (uid, key, amount)
    )
    db.commit()
    row = db.execute(
        "SELECT count FROM achievement_counters WHERE user_id=? AND key=?",
        (uid, key)
    ).fetchone()
    return bool(row and row['count'] >= threshold)

STATUS_FILE = '/tmp/war_relay_status.json'

def _write_status():
    names = sorted(set(
        info['username'] for info in clients.values() if info.get('username')
    ))
    try:
        with open(STATUS_FILE, 'w') as f:
            json.dump({'total': len(clients), 'users': names}, f)
    except Exception:
        pass

HOST          = "0.0.0.0"
PORT          = int(os.environ.get("WAR_PORT", 7777))
CODE_LEN      = 5
CODE_CHARS    = string.ascii_uppercase + string.digits
CODE_TTL      = 300
MSG_MAX       = 65536
HD_WIDTHS     = (1280, 1600, 1920, 2560, 3200, 3840)
FRAME_MAX     = 1536 * 1024
SD_FRAME_MAX  = 346_000  # LZ4 at 960px or less
WRITE_BUF_MAX = 196_608  # queued bytes per connection
MAX_UNACKED   = 6        # frames per player
TOKEN_TTL     = 60 * 60 * 24 * 30  # 30 days
SESSION_CAP   = 1
PING_INTERVAL = 15    # seconds between heartbeat pings sent to each client
PONG_TIMEOUT  = 20    # seconds to wait for pong before treating connection as dead
HOST_TTL      = 60    # seconds to hold a lobby after the host drops (reconnect window)
GRACE_SECS    = int(os.environ.get("WAR_GRACE_SECS", "60"))  # override for testing: WAR_GRACE_SECS=3

# Attrition gamemode: HP damage per order-of-magnitude score difference.
# Must match SCALE in gamemodes/attrition.lua.
ATTRITION_HP_SCALE = 10
# Fixed HP cost when the blind timer expires in an Attrition match.
ATTRITION_TIMER_DAMAGE = 20

def is_attrition(lobby):
    return (lobby.get('options', {}).get('gamemode') or lobby.get('gamemode')) == 'attrition'

BLIND_SLOTS = ('Small', 'Big', 'Boss')

def _slot_index(name):
    try:
        return BLIND_SLOTS.index(name) + 1
    except (ValueError, TypeError):
        return None

def blind_choices(lobby):
    """What each player picked for this blind: None, {'kind':'blind','slot':x} or
    {'kind':'skip'}. Both have to agree before anything happens, so a skip can
    never land on one client only."""
    c = lobby.get('_choice')
    if not isinstance(c, dict):
        c = {'host': None, 'guest': None}
        lobby['_choice'] = c
    return c

async def _tell(lobby, role, msg):
    w = lobby.get(role)
    if w:
        await send(w, msg)

def is_peace(lobby):
    # options wins; the value handed to create() is the fallback so a lobby is
    # classified right from the moment it's made, not only after the host's
    # first config message lands.
    return (lobby.get('options', {}).get('gamemode') or lobby.get('gamemode')) == 'peace'

def attrition_pvp_damage(winner_log, loser_log):
    """HP damage dealt to the PvP loser based on log-score difference."""
    diff = max(0.0, winner_log - loser_log)
    return max(1, int(diff * ATTRITION_HP_SCALE))

DB_PATH = os.environ.get("WAR_DB", "/opt/war.db")

# database

def db_connect():
    con = sqlite3.connect(DB_PATH, check_same_thread=False)
    con.row_factory = sqlite3.Row
    con.execute("PRAGMA journal_mode=WAL")
    con.execute("PRAGMA foreign_keys=ON")
    return con

def db_init(con):
    con.executescript("""
        CREATE TABLE IF NOT EXISTS users (
            id          INTEGER PRIMARY KEY AUTOINCREMENT,
            username    TEXT    UNIQUE NOT NULL COLLATE NOCASE,
            salt        TEXT    NOT NULL,
            verifier    TEXT    NOT NULL,
            avatar_data TEXT    DEFAULT NULL
        );

        CREATE TABLE IF NOT EXISTS sessions (
            token       TEXT    PRIMARY KEY,
            user_id     INTEGER NOT NULL REFERENCES users(id),
            expires_at  INTEGER NOT NULL
        );

        CREATE TABLE IF NOT EXISTS game_results (
            id          INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id     INTEGER NOT NULL REFERENCES users(id),
            gamemode    TEXT    NOT NULL,
            won         INTEGER NOT NULL,
            ante        INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS user_entitlements (
            id      INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id INTEGER NOT NULL REFERENCES users(id),
            key     TEXT    NOT NULL,
            UNIQUE(user_id, key)
        );
    """)
    con.commit()

def db_migrate(con):
    cols = {r[1] for r in con.execute("PRAGMA table_info(users)")}
    if 'last_login' in cols:
        con.execute("ALTER TABLE users DROP COLUMN last_login")
        con.commit()
    if 'created_at' in cols:
        con.execute("ALTER TABLE users DROP COLUMN created_at")
        con.commit()
    if 'avatar_data' not in cols:
        con.execute("ALTER TABLE users ADD COLUMN avatar_data TEXT DEFAULT NULL")
        con.commit()
    cols = {r[1] for r in con.execute("PRAGMA table_info(sessions)")}
    if 'created_at' in cols:
        con.execute("ALTER TABLE sessions DROP COLUMN created_at")
        con.commit()
    # remove old score column if it exists
    cols = {r[1] for r in con.execute("PRAGMA table_info(game_results)")}
    if 'played_at' in cols:
        con.execute("ALTER TABLE game_results DROP COLUMN played_at")
        con.commit()
    if 'score' in cols:
        con.execute("ALTER TABLE game_results DROP COLUMN score")
        con.commit()
    if not con.execute("SELECT name FROM sqlite_master WHERE type='table' AND name='user_stats'").fetchone():
        con.execute("""CREATE TABLE user_stats (
            user_id    INTEGER NOT NULL REFERENCES users(id),
            gamemode   TEXT    NOT NULL,
            best_score REAL    NOT NULL DEFAULT 0,
            PRIMARY KEY (user_id, gamemode)
        )""")
        con.commit()
    if not con.execute("SELECT name FROM sqlite_master WHERE type='table' AND name='user_entitlements'").fetchone():
        con.execute("""CREATE TABLE user_entitlements (
            id      INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id INTEGER NOT NULL REFERENCES users(id),
            key     TEXT    NOT NULL,
            UNIQUE(user_id, key)
        )""")
        con.commit()
    con.execute("DROP TABLE IF EXISTS audit_log")
    con.commit()
    if not con.execute("SELECT name FROM sqlite_master WHERE type='table' AND name='achievement_counters'").fetchone():
        con.execute("""CREATE TABLE achievement_counters (
            user_id  INTEGER NOT NULL REFERENCES users(id),
            key      TEXT    NOT NULL,
            count    INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (user_id, key)
        )""")
        con.commit()
    # Migrate war_entitlements.json → user_entitlements table (runs once).
    if os.path.exists(ENTITLEMENTS_FILE):
        try:
            with open(ENTITLEMENTS_FILE) as f:
                data = json.load(f)
            for uname, keys in data.get('account_locks', {}).items():
                row = con.execute("SELECT id FROM users WHERE username=? COLLATE NOCASE", (uname,)).fetchone()
                if row:
                    for k in keys:
                        con.execute("INSERT OR IGNORE INTO user_entitlements (user_id, key) VALUES (?,?)", (row['id'], k))
            for uname, achs in data.get('achievements', {}).items():
                row = con.execute("SELECT id FROM users WHERE username=? COLLATE NOCASE", (uname,)).fetchone()
                if row:
                    for ach_key, earned in achs.items():
                        if earned:
                            icon_key = ACHIEVEMENT_ICONS.get(ach_key, ach_key)
                            con.execute("INSERT OR IGNORE INTO user_entitlements (user_id, key) VALUES (?,?)", (row['id'], icon_key))
            con.commit()
            os.rename(ENTITLEMENTS_FILE, ENTITLEMENTS_FILE + '.migrated')
            log.info("entitlements migrated from JSON to DB")
        except Exception as e:
            log.warning(f"entitlements migration failed: {e}")

db = db_connect()
db_init(db)
db_migrate(db)

# helpers

def now():
    return int(time.time())

def sha256(s):
    return hashlib.sha256(s.encode()).hexdigest()

def make_token():
    return hashlib.sha256(os.urandom(32)).hexdigest()

def verify_password(verifier, candidate_verifier):
    return hmac.compare_digest(verifier, candidate_verifier)

def gen_code():
    while True:
        code = ''.join(secrets.choice(CODE_CHARS) for _ in range(CODE_LEN))
        if code not in lobbies:
            return code

def gen_seed():
    return ''.join(secrets.choice(string.ascii_uppercase + string.digits) for _ in range(8))

def parse_score(s):
    try:
        return float(str(s))
    except (TypeError, ValueError):
        return 0.0

def cleanup_stale():
    t = now()
    dead = []
    for code, lobby in lobbies.items():
        host_w  = lobby.get('host')
        guest_w = lobby.get('guest')
        host_live  = host_w  is not None and host_w  in clients
        guest_live = guest_w is not None and guest_w in clients
        # Keep lobbies while at least one live player is connected;
        # expire once both slots are empty/dead and old enough.
        if not host_live and not guest_live and t - lobby['created'] > CODE_TTL:
            dead.append(code)
    for c in dead:
        del lobbies[c]

def new_game_state():
    return {
        'is_in_game':              False,
        'seed':                    None,
        # per-player
        'host_lives':              4,
        'guest_lives':             4,
        'host_score':              0.0,
        'guest_score':             0.0,
        'host_log_score':          0.0,
        'guest_log_score':         0.0,
        'host_hands_left':         4,
        'guest_hands_left':        4,
        'host_ready_blind':        False,
        'guest_ready_blind':       False,
        'host_first_ready':        False,
        'guest_first_ready':       False,
        'host_played_this_blind':  0,
        'guest_played_this_blind': 0,
        'host_round_lives_blocker':False,
        'guest_round_lives_blocker':False,
        'host_timer_lives_blocker': False,
        'guest_timer_lives_blocker':False,
        '_blind_timer_task':        None,
        '_timer_start':             None,
        '_timer_secs':              0,
        '_timer_late_role':         None,
        '_timer_paused':            False,
        '_timer_paused_remaining':  None,
        'host_ante':               1,
        'guest_ante':              1,
        'host_skips':              0,
        'guest_skips':             0,
        '_host_skips_seen':        0,
        '_guest_skips_seen':       0,
        '_skip_timer_bonus':       0,
        '_in_pvp_blind':           False,
        '_in_peace_blind':         False,
        '_peace_chip_target':      0.0,
        '_peace_blind_cleared':    False,
        '_first_ready_at':         None,
        '_blind_fired':            False,
        # Peace mode shop / skip barriers
        'host_ready_shop':         False,
        'guest_ready_shop':        False,
        'host_ready_skip':         False,
        'guest_ready_skip':        False,
        '_host_best':              0.0,
        '_guest_best':             0.0,
        # Mid-game reconnect grace window
        '_grace_role':             None,   # role of the dropped player
        '_grace_start':            None,
        '_grace_paused':           False,
        '_grace_pause_at':         None,
        '_grace_elapsed_paused':   0,
        '_grace_task':             None,
        '_grace_paused_timer':     False,  # True if grace froze the blind timer
    }

# state

lobbies = {}   # code -> lobby dict
clients = {}   # writer -> {code, role, user_id, username}
_guest_counter = 0

# network helpers

def next_sequence(info):
    seq = info.get('_seq', 0)
    info['_seq'] = seq + 1
    return seq

def write_message(writer, msg):
    info = clients.get(writer)
    if info is not None:
        msg = {**msg, '_seq': next_sequence(info)}
    writer.write((json.dumps(msg, separators=(',', ':')) + '\n').encode())

async def send(writer, msg):
    try:
        write_message(writer, msg)
        await writer.drain()
    except Exception:
        pass

async def broadcast(lobby, msg, exclude=None):
    for role in ('host', 'guest'):
        w = lobby.get(role)
        if w and w != exclude:
            await send(w, msg)

def get_enemy_writer(lobby, role):
    return lobby['guest'] if role == 'host' else lobby['host']

def get_enemy_role(role):
    return 'guest' if role == 'host' else 'host'

# auth handlers

async def handle_register(writer, msg):
    username = (msg.get('username') or '').strip()
    salt     = msg.get('salt')
    verifier = msg.get('verifier')

    if not username or not salt or not verifier:
        await send(writer, {'action': 'auth_error', 'reason': 'missing_fields'})
        return
    if len(username) < 2 or len(username) > 24:
        await send(writer, {'action': 'auth_error', 'reason': 'bad_username'})
        return

    try:
        db.execute(
            "INSERT INTO users (username, salt, verifier) VALUES (?,?,?)",
            (username, salt, verifier)
        )
        db.commit()
        await send(writer, {'action': 'registered', 'username': username})
    except sqlite3.IntegrityError:
        # Allow re-registration only when an admin cleared the credentials.
        row = db.execute(
            "SELECT id, salt, verifier FROM users WHERE username=? COLLATE NOCASE",
            (username,)
        ).fetchone()
        if row and not row['salt'] and not row['verifier']:
            db.execute(
                "UPDATE users SET salt=?, verifier=? WHERE id=?",
                (salt, verifier, row['id'])
            )
            db.commit()
            await send(writer, {'action': 'registered', 'username': username})
        else:
            await send(writer, {'action': 'auth_error', 'reason': 'username_taken'})

async def handle_get_salt(writer, msg):
    username = (msg.get('username') or '').strip()
    row = db.execute("SELECT salt FROM users WHERE username=?", (username,)).fetchone()
    if not row:
        fake = sha256(username + "war_fake_salt")[:32]
        await send(writer, {'action': 'salt', 'salt': fake})
        return
    await send(writer, {'action': 'salt', 'salt': row['salt']})

async def handle_login(writer, msg):
    username = (msg.get('username') or '').strip()
    verifier = msg.get('verifier')

    row = db.execute("SELECT id, verifier FROM users WHERE username=?", (username,)).fetchone()
    if not row or not verify_password(row['verifier'], verifier):
        await send(writer, {'action': 'auth_error', 'reason': 'bad_credentials'})
        return

    existing = db.execute(
        "SELECT token FROM sessions WHERE user_id=? ORDER BY expires_at ASC",
        (row['id'],)
    ).fetchall()
    if len(existing) >= SESSION_CAP:
        for old in existing[:len(existing) - SESSION_CAP + 1]:
            db.execute("DELETE FROM sessions WHERE token=?", (old['token'],))

    token   = make_token()
    expires = now() + TOKEN_TTL
    db.execute(
        "INSERT INTO sessions (token, user_id, expires_at) VALUES (?,?,?)",
        (token, row['id'], expires)
    )
    db.commit()
    clients[writer]['user_id']  = row['id']
    clients[writer]['username'] = username
    clients[writer]['account_name'] = username
    # Fetch avatar to include in response
    av_row = db.execute("SELECT avatar_data FROM users WHERE id=?", (row['id'],)).fetchone()
    avatar = av_row['avatar_data'] if av_row and av_row['avatar_data'] else "default"
    entitlements = get_user_entitlements(username)
    clients[writer]['_sent_entitlements'] = set(entitlements)
    await send(writer, {'action': 'logged_in', 'token': token, 'username': username,
                        'avatar': avatar, 'entitlements': entitlements,
                        'counters': get_achievement_progress(username)})

async def handle_token_login(writer, msg):
    token = msg.get('token')
    row = db.execute(
        "SELECT s.user_id, u.username, u.avatar_data, s.expires_at FROM sessions s "
        "JOIN users u ON u.id=s.user_id WHERE s.token=?",
        (token,)
    ).fetchone()
    if not row or row['expires_at'] < now():
        await send(writer, {'action': 'auth_error', 'reason': 'invalid_token'})
        return
    db.execute("UPDATE sessions SET expires_at=? WHERE token=?", (now() + TOKEN_TTL, token))
    db.commit()
    clients[writer]['user_id']  = row['user_id']
    clients[writer]['username'] = row['username']
    clients[writer]['account_name'] = row['username']
    avatar = row['avatar_data'] if row['avatar_data'] else "default"
    entitlements = get_user_entitlements(row['username'])
    clients[writer]['_sent_entitlements'] = set(entitlements)
    await send(writer, {'action': 'logged_in', 'username': row['username'],
                        'avatar': avatar, 'entitlements': entitlements,
                        'counters': get_achievement_progress(row['username'])})

async def handle_logout(writer, msg):
    token = msg.get('token')
    if token:
        db.execute("DELETE FROM sessions WHERE token=?", (token,))
        db.commit()
    clients[writer].pop('account_name', None)
    await send(writer, {'action': 'logged_out'})

async def handle_stats(writer, msg):
    username = (msg.get('username') or '').strip()
    gamemode = msg.get('gamemode')

    row = db.execute("SELECT id FROM users WHERE username=?", (username,)).fetchone()
    if not row:
        await send(writer, {'action': 'error', 'reason': 'no_user'})
        return

    uid = row['id']
    if gamemode:
        stats = db.execute("""
            SELECT COUNT(*) as played, SUM(won) as wins, MAX(ante) as best_ante
            FROM game_results WHERE user_id=? AND gamemode=?
        """, (uid, gamemode)).fetchone()
    else:
        stats = db.execute("""
            SELECT COUNT(*) as played, SUM(won) as wins, MAX(ante) as best_ante
            FROM game_results WHERE user_id=?
        """, (uid,)).fetchone()

    await send(writer, {
        'action':   'stats',
        'username': username,
        'gamemode': gamemode,
        'played':   stats['played']   or 0,
        'wins':     stats['wins']     or 0,
        'best_ante':stats['best_ante'] or 0,
    })

async def award_stat_achievements(writer, uid, uname):
    """Grant any live stat achievement whose count has come up, and tell the
    player. One loop over ACHIEVEMENTS, so 'win N games' style keys are data."""
    for key, defn in ACHIEVEMENTS.items():
        stat = defn['stat']
        if not stat or defn['reserved']:
            continue
        name, target = stat
        query = STAT_QUERIES.get(name)
        if not query:
            log.warning(f"achievement {key}: unknown stat {name}")
            continue
        count = db.execute(query, (uid,)).fetchone()[0]
        if count >= target and grant_achievement(uname, key):
            await send(writer, {'action': 'achievementUnlocked', 'key': ACHIEVEMENT_ICONS[key]})

async def handle_record_result(lobby, winner_role):
    # One row per lobby. A forfeit can arrive after the match already ended
    # (last life lost to the timer, final round), and a second insert would
    # hand both players an extra win/loss.
    if lobby.get('_result_recorded'):
        return {}
    lobby['_result_recorded'] = True
    gm      = lobby.get('gamemode', 'vanilla')
    results = {}
    for role in ('host', 'guest'):
        uid = lobby.get(f'{role}_user_id')
        won  = 1 if role == winner_role else 0
        ante = lobby.get(f'{role}_ante', 1)
        if uid:
            db.execute(
                "INSERT INTO game_results (user_id, gamemode, won, ante) VALUES (?,?,?,?)",
                (uid, gm, won, ante)
            )
            match_best = lobby.get(f'_{role}_best', 0.0)
            prev_row = db.execute(
                "SELECT best_score FROM user_stats WHERE user_id=? AND gamemode=?",
                (uid, gm)
            ).fetchone()
            prev_best  = prev_row['best_score'] if prev_row else 0.0
            new_record = match_best > prev_best
            if new_record:
                db.execute(
                    "INSERT INTO user_stats (user_id, gamemode, best_score) VALUES (?,?,?) "
                    "ON CONFLICT(user_id, gamemode) DO UPDATE SET best_score=excluded.best_score",
                    (uid, gm, match_best)
                )
            results[role] = {
                'score':      match_best,
                'prev_best':  prev_best,
                'new_record': new_record,
                'tied':       (match_best > 0) and (match_best == prev_best),
            }
        else:
            results[role] = None
    db.commit()
    # Relay-awarded achievements (wins/losses/matches). New ones need a row in
    # ACHIEVEMENTS with a stat, nothing else.
    for role in ('host', 'guest'):
        uid = lobby.get(f'{role}_user_id')
        w   = lobby.get(role)
        if not uid or not w:
            continue
        urow  = db.execute("SELECT username FROM users WHERE id=?", (uid,)).fetchone()
        uname = urow['username'] if urow else None
        if uname:
            await award_stat_achievements(w, uid, uname)
    log.info(f"match over lobby={lobby.get('_code','?')} winner={winner_role}")
    return results

async def end_match(lobby, winner_role, peace_loss=False):
    """The one way a match ends.

    Every path that can drop a player to zero lives (blind clock, failed round,
    PvP resolution) goes through here, because more than one of them can fire
    for the same death — a player can fail a blind while the clock for the next
    one is still running. `handle_record_result` already refuses a second DB
    row, but the win/loseGame sends used to sit outside that guard, so the
    loser got a second end screen on top of the first.

    Also stops the blind clock: it is "hurry up and ready the next blind", and
    there is no next blind for a match that just ended.
    """
    if lobby.get('_result_recorded'):
        return
    task = lobby.pop('_blind_timer_task', None)
    # Not when we *are* that task (timer expiry calls this): cancelling the
    # running task would throw CancelledError into the awaits below and skip
    # the end-screen sends entirely.
    if task and not task.done() and task is not asyncio.current_task():
        task.cancel()
    _clear_timer_pause(lobby)
    lobby['is_in_game'] = False
    # Peace failure: both players lose, no winner. peaceFailed is already sent.
    if peace_loss:
        lobby['_result_recorded'] = True
        await handle_record_result(lobby, 'host')   # records both as losses
        return
    score_results = await handle_record_result(lobby, winner_role)
    winner_msg, loser_msg = _make_gameover_msgs(lobby, winner_role, score_results)
    winner_w = lobby.get(winner_role)
    loser_w  = lobby.get(get_enemy_role(winner_role))
    if winner_w: await send(winner_w, winner_msg)
    if loser_w:  await send(loser_w,  loser_msg)

# ── Mid-game reconnect grace window ──────────────────────────────────────────
# When a player drops during a live match, the relay holds the lobby for
# GRACE_SECS rather than closing it immediately. The still-connected player
# sees a countdown and can pause it. If the dropped player reconnects in time
# the blind timer is restored and play continues; if not, the present player
# wins.

async def _grace_pause_blind_timer(lobby):
    """Freeze the blind clock for the duration of the grace window."""
    task = lobby.get('_blind_timer_task')
    if not task or task.done():
        return
    if lobby.get('_timer_paused'):
        return
    elapsed   = time.time() - (lobby.get('_timer_start') or time.time())
    remaining = max(0.0, (lobby.get('_timer_secs') or 0) - elapsed)
    task.cancel()
    lobby.pop('_blind_timer_task', None)
    lobby['_timer_paused']           = True
    lobby['_timer_paused_remaining'] = remaining
    lobby['_grace_paused_timer']     = True
    late_role = lobby.get('_timer_late_role')
    # Only the still-connected player receives this.
    await _broadcast_blind_timer(lobby, math.ceil(remaining), late_role, paused=True)
    log.info(f"lobby {lobby.get('_code','?')} blind timer paused for grace, {remaining:.1f}s remaining")

async def start_reconnect_grace(lobby, dropped_role):
    code         = lobby.get('_code', '?')
    waiting_role = get_enemy_role(dropped_role)
    waiting_w    = lobby.get(waiting_role)

    lobby['_grace_role']           = dropped_role
    lobby['_grace_start']          = time.time()
    lobby['_grace_paused']         = False
    lobby['_grace_pause_at']       = None
    lobby['_grace_elapsed_paused'] = 0

    await _grace_pause_blind_timer(lobby)

    if waiting_w:
        await send(waiting_w, {'action': 'peer_disconnected', 'countdown': GRACE_SECS})

    task = asyncio.ensure_future(_grace_coro(lobby, code, dropped_role))
    lobby['_grace_task'] = task
    log.info(f"lobby {code} grace started for {dropped_role} ({GRACE_SECS}s)")

async def _grace_coro(lobby, code, dropped_role):
    try:
        while True:
            await asyncio.sleep(1)
            if lobbies.get(code) is not lobby:
                return   # lobby gone
            if lobby.get('_grace_role') != dropped_role:
                return   # reconnected
            if lobby.get('_grace_paused'):
                continue
            if _grace_remaining(lobby) <= 0:
                break
    except asyncio.CancelledError:
        return
    finally:
        lobby.pop('_grace_task', None)

    if lobby.get('_grace_role') == dropped_role:
        log.info(f"lobby {code} grace expired for {dropped_role}")
        lobby['_grace_role'] = None
        waiting_role = get_enemy_role(dropped_role)
        waiting_w    = lobby.get(waiting_role)
        if waiting_w:
            await send(waiting_w, {'action': 'stopGame', 'cause': 'timeout'})
        await end_match(lobby, waiting_role)

async def handle_rejoin_match(writer, msg):
    code  = (msg.get('code') or '').upper().strip()
    lobby = lobbies.get(code)
    info  = clients.get(writer, {})

    if not lobby:
        await send(writer, {'action': 'error', 'reason': 'no_lobby'})
        return

    grace_role = lobby.get('_grace_role')
    if not grace_role:
        await send(writer, {'action': 'error', 'reason': 'no_lobby'})
        return

    # Only the player who dropped can reclaim their slot.
    id_key = f'{grace_role}_user_id'
    if not info.get('user_id') or info['user_id'] != lobby.get(id_key):
        await send(writer, {'action': 'error', 'reason': 'no_lobby'})
        return

    # Cancel the grace countdown.
    task = lobby.pop('_grace_task', None)
    if task and not task.done():
        task.cancel()
    lobby['_grace_role']           = None
    lobby['_grace_paused']         = False
    lobby['_grace_pause_at']       = None
    lobby['_grace_elapsed_paused'] = 0

    # Restore the writer into the lobby slot.
    lobby[grace_role] = writer
    clients[writer] = {**clients[writer], 'code': code, 'role': grace_role}
    if msg.get('mod_version'):   clients[writer]['mod_version']   = msg['mod_version']
    if msg.get('smods_version'): clients[writer]['smods_version'] = msg['smods_version']

    waiting_role = get_enemy_role(grace_role)
    waiting_w    = lobby.get(waiting_role)

    # Resume the blind timer if grace froze it, then tell both clients.
    if lobby.pop('_grace_paused_timer', False) and lobby.get('_timer_paused'):
        remaining = lobby.get('_timer_paused_remaining') or 0
        late_role = lobby.get('_timer_late_role')
        lobby['_timer_paused']           = False
        lobby['_timer_paused_remaining'] = None
        if remaining > 0:
            lobby['_timer_start']       = time.time()
            lobby['_timer_secs']        = remaining
            lobby['_blind_timer_task']  = asyncio.create_task(
                _blind_timer_coro(lobby, late_role, remaining)
            )
            await _broadcast_blind_timer(lobby, math.ceil(remaining), late_role)
        else:
            await _broadcast_blind_timer(lobby, 0)

    # State snapshot for the reconnecting client.
    timer_secs   = 0
    timer_mine   = False
    timer_paused = False
    bt_task = lobby.get('_blind_timer_task')
    if bt_task and not bt_task.done():
        t_elapsed    = time.time() - (lobby.get('_timer_start') or time.time())
        timer_secs   = max(0, math.ceil((lobby.get('_timer_secs') or 0) - t_elapsed))
        timer_mine   = (lobby.get('_timer_late_role') == grace_role)
        timer_paused = lobby.get('_timer_paused', False)
    elif lobby.get('_timer_paused'):
        timer_secs   = max(0, math.ceil(lobby.get('_timer_paused_remaining') or 0))
        timer_mine   = (lobby.get('_timer_late_role') == grace_role)
        timer_paused = True

    await send(writer, {
        'action':        'rejoin_match',
        'host_lives':    lobby.get('host_lives', 0),
        'guest_lives':   lobby.get('guest_lives', 0),
        'in_pvp_blind':  lobby.get('_in_pvp_blind', False),
        'timer_secs':    timer_secs,
        'timer_is_mine': timer_mine,
        'timer_paused':  timer_paused,
    })
    if waiting_w:
        await send(waiting_w, {'action': 'peer_reconnected'})
    log.info(f"lobby {code} {grace_role} rejoined mid-match")

async def handle_pause_reconnect_timer(lobby, role):
    if not lobby.get('_grace_role'):
        return   # no grace window active
    if lobby.get('_grace_role') == role:
        return   # the dropped player can't pause their own countdown
    if lobby.get('_grace_paused'):
        return
    lobby['_grace_paused']   = True
    lobby['_grace_pause_at'] = time.time()
    remaining = math.ceil(_grace_remaining(lobby))
    w = lobby.get(role)
    if w:
        await send(w, {'action': 'reconnect_timer_paused', 'remaining': remaining})
    log.info(f"lobby {lobby.get('_code','?')} reconnect timer paused by {role}, ~{remaining}s remaining")

async def handle_resume_reconnect_timer(lobby, role):
    if not lobby.get('_grace_role'):
        return
    if lobby.get('_grace_role') == role:
        return
    if not lobby.get('_grace_paused'):
        return
    pause_at = lobby.get('_grace_pause_at')
    if pause_at is not None:
        lobby['_grace_elapsed_paused'] = lobby.get('_grace_elapsed_paused', 0) + (time.time() - pause_at)
    lobby['_grace_paused']   = False
    lobby['_grace_pause_at'] = None
    remaining = math.ceil(_grace_remaining(lobby))
    w = lobby.get(role)
    if w:
        await send(w, {'action': 'reconnect_timer_resumed', 'remaining': remaining})
    log.info(f"lobby {lobby.get('_code','?')} reconnect timer resumed by {role}, ~{remaining}s remaining")

# lobby management

async def handle_create(writer, msg):
    cleanup_stale()
    code = gen_code()
    info = clients.get(writer, {})
    lobby = {
        'host':          writer,
        'guest':         None,
        'host_user_id':  info.get('user_id'),
        'guest_user_id': None,
        'created':       now(),
        'gamemode':      msg.get('gamemode', 'vanilla'),
        'options':       {'death_on_round_loss': True},   # lives, seed, back, stake, challenge, toggles
        '_code':         code,
        'spectators':        set(),
        'viewer_numbers':    WeakKeyDictionary(),
        'host_lobby_ready':  False,
        'guest_lobby_ready': False,
        'host_pfp':          validate_icon(info.get('username'), msg.get('pfp', 'default')),
        **new_game_state(),
    }
    lobbies[code] = lobby
    clients[writer] = {**info, 'code': code, 'role': 'host',
                       'mod_version':   msg.get('mod_version'),
                       'smods_version': msg.get('smods_version')}
    await send(writer, {'action': 'created', 'code': code})
    log.info(f"lobby {code} created")

async def handle_join(writer, msg):
    code  = (msg.get('code') or '').upper().strip()
    lobby = lobbies.get(code)
    if not lobby:
        await send(writer, {'action': 'error', 'reason': 'no_lobby'})
        return
    if lobby['guest']:
        if lobby['guest'] in clients:
            if msg.get('spectate_if_full') is True:
                await handle_spectate(writer, msg)
            else:
                await send(writer, {'action': 'error', 'reason': 'full'})
            return
        # stale slot — reconnected before heartbeat cleaned it up
        lobby['guest']             = None
        lobby['host_lobby_ready']  = False
        lobby['guest_lobby_ready'] = False
    info = clients.get(writer, {})

    if not info.get('username'):
        global _guest_counter
        _guest_counter += 1
        guest_username = f"GUEST{_guest_counter:03d}"
        clients[writer]['username'] = guest_username
    else:
        guest_username = info['username']

    host_info     = clients.get(lobby['host'], {})
    host_username = host_info.get('username', 'Host')
    guest_pfp = validate_icon(info.get('username'), msg.get('pfp', 'default'))

    info['pfp']            = guest_pfp
    lobby['guest']         = writer
    lobby['guest_user_id'] = info.get('user_id')
    # Reset readiness for both when a new guest joins
    lobby['host_lobby_ready']  = False
    lobby['guest_lobby_ready'] = False
    clients[writer] = {**clients[writer], 'code': code, 'role': 'guest',
                       'mod_version':   msg.get('mod_version'),
                       'smods_version': msg.get('smods_version')}

    await send(writer, {
        'action': 'joined', 'code': code,
        'host_username': host_username,
        'pfp': lobby.get('host_pfp', 'default'),
        'mod_version':   host_info.get('mod_version'),
        'smods_version': host_info.get('smods_version'),
    })
    await send(lobby['host'], {
        'action': 'guest_joined',
        'username': guest_username,
        'pfp': guest_pfp,
        'mod_version':   msg.get('mod_version'),
        'smods_version': msg.get('smods_version'),
    })
    # Push current lobby options to the new guest so they have pvp_start_ante,
    # timer_seconds, etc. from the moment they join (not just future changes).
    if lobby['options']:
        await send(writer, {'action': 'lobbyOptions', **lobby['options']})
    publish_viewers(lobby, writer)
    log.info(f"lobby {code} guest joined")

# game state helpers

async def lose_life(lobby, role, cause='round', amount=1):
    # already at zero — a timer death and round-resolution can both fire
    # and use separate blockers, so without this lives can go negative
    if lobby.get(f'{role}_lives', 1) <= 0:
        return
    blocker_key = f'{role}_round_lives_blocker' if cause == 'round' else f'{role}_timer_lives_blocker'
    if lobby.get(blocker_key):
        return
    lobby[f'{role}_lives'] = max(0, lobby[f'{role}_lives'] - amount)
    lobby[blocker_key] = True
    lives = lobby[f'{role}_lives']

    # Send playerInfo to the player who lost a life
    w = lobby[role]
    if w:
        await send(w, {'action': 'playerInfo', 'lives': lives})

    # Send enemyInfo update to the opponent
    enemy_role = get_enemy_role(role)
    enemy_w = lobby.get(enemy_role)
    if enemy_w:
        await send(enemy_w, {
            'action':    'enemyInfo',
            'handsLeft': lobby[f'{role}_hands_left'],
            'score':     str(lobby[f'{role}_score']),
            'skips':     lobby[f'{role}_skips'],
            'lives':     lives,
        })

async def reset_per_blind(lobby):
    task = lobby.pop('_blind_timer_task', None)
    if task and not task.done():
        task.cancel()
    _clear_timer_pause(lobby)
    lobby['host_ready_blind']        = False
    lobby['guest_ready_blind']       = False
    lobby['_blind_fired']            = False
    lobby['host_first_ready']        = False
    lobby['guest_first_ready']       = False
    lobby['host_played_this_blind']  = 0
    lobby['guest_played_this_blind'] = 0
    lobby['host_round_lives_blocker']  = False
    lobby['guest_round_lives_blocker'] = False
    lobby['host_timer_lives_blocker']  = False
    lobby['guest_timer_lives_blocker'] = False
    lobby['host_score']              = 0.0
    lobby['guest_score']             = 0.0
    lobby['host_log_score']          = 0.0
    lobby['guest_log_score']         = 0.0
    lobby['host_hands_left']         = 4
    lobby['guest_hands_left']        = 4
    lobby['_choice']                 = {'host': None, 'guest': None}
    lobby['_in_pvp_blind']           = False
    lobby['_in_peace_blind']         = False
    lobby['_peace_chip_target']      = 0.0
    lobby['_peace_blind_cleared']    = False
    lobby['host_ready_shop']         = False
    lobby['guest_ready_shop']        = False
    lobby['host_ready_skip']         = False
    lobby['guest_ready_skip']        = False
    lobby['_first_ready_at']         = None

# game action handlers

async def handle_start_game(lobby, role, msg):
    if role != 'host':
        return
    if not lobby['guest']:
        return

    opts  = lobby['options']
    lives = int(opts.get('lives', 4))

    # Same Deck/Stake (default on): the host's run choices are the match's run
    # choices. Off: each player runs their own deck, stake, sleeve and compat
    # payloads, which the guest sends through 'guestChoices'.
    # Same Seed (default on): one seed for the match. Off: the guest gets its
    # own, either the one it typed or a fresh random one.
    same_deck = opts.get('same_deck', True) is not False
    same_seed = opts.get('same_seed', True) is not False

    host_seed  = opts.get('seed') or gen_seed()
    guest_seed = host_seed
    if not same_seed:
        guest_seed = opts.get('guest_seed') or gen_seed()

    def pick(for_guest, key, default=None):
        if for_guest and not same_deck:
            v = opts.get('guest_' + key)
            if v is not None:
                return v
        v = opts.get(key)
        return default if v is None else v

    lobby['seed']       = host_seed
    lobby['guest_seed'] = guest_seed
    lobby['is_in_game'] = True

    # Reset all game state
    state = new_game_state()
    state['host_lives']  = lives
    state['guest_lives'] = lives
    state['is_in_game']  = True
    state['seed']        = host_seed
    for k, v in state.items():
        lobby[k] = v
    lobby['guest_seed'] = guest_seed
    # A fresh match can record its own result even if this lobby object already
    # played one out.
    lobby['_result_recorded'] = False

    common  = {'action': 'startGame', 'lives': lives,
               'gamemode': opts.get('gamemode', 'vanilla'),
               'ruleset':  opts.get('ruleset',  'standard'),
               'layer_options': opts.get('layer_options', {})}
    host_w  = lobby.get('host')
    guest_w = lobby.get('guest')

    if host_w: await send(host_w, {
        **common,
        'seed':      host_seed,
        'back':      pick(False, 'back', 'Red Deck'),
        'stake':     pick(False, 'stake', 1),
        'challenge': pick(False, 'challenge'),
        'sleeve':    pick(False, 'sleeve'),
        # Decksmith deck spec / Revo's Vault printer pick (nested tables or a
        # key string) — forwarded verbatim, the clients validate them.
        'decksmith': pick(False, 'decksmith'),
        'printer':   pick(False, 'printer'),
        # Modded run-select pages (compat/runselect.lua): a key -> pick map.
        'pages':     pick(False, 'pages'),
    })
    if guest_w: await send(guest_w, {
        **common,
        'seed':      guest_seed,
        'back':      pick(True, 'back', 'Red Deck'),
        'stake':     pick(True, 'stake', 1),
        'challenge': pick(True, 'challenge'),
        'sleeve':    pick(True, 'sleeve'),
        'decksmith': pick(True, 'decksmith'),
        'printer':   pick(True, 'printer'),
        'pages':     pick(True, 'pages'),
    })
    log.info(f"lobby {lobby['_code']} startGame seed={host_seed} "
             f"guest_seed={guest_seed} lives={lives} same_deck={same_deck} "
             f"same_seed={same_seed}")

async def _fire_start_blind(lobby):
    # One startBlind per blind. A stray repeat ready (a rebuilt select button,
    # a client re-sending after a dropped socket) used to fire a second one
    # mid-blind, which reset the live round on the client that received it.
    if lobby.get('_blind_fired'):
        return
    lobby['_blind_fired'] = True

    first = None
    if lobby.get('host_first_ready'):    first = 'host'
    elif lobby.get('guest_first_ready'): first = 'guest'

    lobby['_in_pvp_blind'] = True
    if is_peace(lobby):
        lobby['_in_pvp_blind']   = False
        lobby['_in_peace_blind'] = True
        lobby['_peace_blind_cleared'] = False
        lobby['_peace_chip_target'] = 0.0
    for k, v in {
        'host_score': 0.0, 'guest_score': 0.0,
        'host_hands_left': 4, 'guest_hands_left': 4,
        'host_played_this_blind': False, 'guest_played_this_blind': False,
        'host_round_lives_blocker': False, 'guest_round_lives_blocker': False,
    }.items():
        lobby[k] = v

    out = {'action': 'startBlind'}
    if first:
        out['firstPlayer'] = first
    # The blind being played, so a client that is on a different one (after a
    # skip it did not take, or a reconnect) is pulled onto this one instead of
    # walking into its own.
    slot = BLIND_SLOTS[(lobby.get('_blind_slot_index') or 1) - 1]
    out['slot'] = slot
    await broadcast(lobby, out)
    log.info(f"lobby {lobby['_code']} startBlind first={first}")

async def _broadcast_blind_timer(lobby, secs, late_role=None, paused=False):
    # The clock lives on the relay: both clients display the same deadline and
    # only the late player is on it. seconds=0 means "no timer running".
    msg = {'action': 'blindTimer', 'seconds': secs, 'late': late_role}
    if paused:
        msg['paused'] = True
    await broadcast(lobby, msg)

def _clear_timer_pause(lobby):
    # A pause can outlive its clock (unready, both-ready, next blind). Left set,
    # a stray resumeTimer would resurrect a timer for a blind that already ended
    # and cost a life nobody was sitting on.
    lobby['_timer_paused']           = False
    lobby['_timer_paused_remaining'] = None

def _grace_remaining(lobby):
    start = lobby.get('_grace_start')
    if start is None:
        return 0.0
    paused   = lobby.get('_grace_elapsed_paused', 0)
    pause_at = lobby.get('_grace_pause_at')
    if pause_at is not None:
        paused += time.time() - pause_at
    return max(0.0, GRACE_SECS - (time.time() - start - paused))

async def _blind_timer_coro(lobby, late_role, secs):
    try:
        await asyncio.sleep(secs)
        if lobby.get(f'{late_role}_ready_blind'):
            return  # second player readied just in time
        await lose_life(lobby, late_role, cause='timer',
                        amount=ATTRITION_TIMER_DAMAGE if is_attrition(lobby) else 1)
        log.info(f"lobby {lobby['_code']} blind timer: {late_role} lost"
                 f" {'HP' if is_attrition(lobby) else 'a life'}"
                 f" ({lobby.get(f'{late_role}_lives', 0)} remaining)")
        # If that life was the last one, end the game now (end_match refuses a
        # second send if the match already ended some other way).
        if lobby.get(f'{late_role}_lives', 1) <= 0:
            await end_match(lobby, get_enemy_role(late_role))
    except asyncio.CancelledError:
        pass
    finally:
        lobby.pop('_blind_timer_task', None)
        # If cancelled due to a pause, the pause handler already broadcast the
        # paused state and owns _timer_paused/_timer_paused_remaining — don't
        # stomp them or send a secs=0 that would reset the client HUD.
        if not lobby.get('_timer_paused'):
            lobby['_timer_paused'] = False
            lobby['_timer_paused_remaining'] = None
            await _broadcast_blind_timer(lobby, 0)

async def handle_pause_timer(lobby, role, msg):
    late_role = lobby.get('_timer_late_role')
    if role == late_role:
        log.info(f"pauseTimer rejected: role={role} is late_role")
        return
    if lobby.get('_timer_paused'):
        log.info(f"pauseTimer rejected: already paused")
        return
    task = lobby.get('_blind_timer_task')
    if not task or task.done():
        log.info(f"pauseTimer rejected: no active task (task={task})")
        return
    elapsed   = time.time() - (lobby.get('_timer_start') or time.time())
    remaining = max(0.0, (lobby.get('_timer_secs') or 0) - elapsed)
    task.cancel()
    lobby.pop('_blind_timer_task', None)
    lobby['_timer_paused']           = True
    lobby['_timer_paused_remaining'] = remaining
    log.info(f"lobby {lobby.get('_code')} timer paused by {role}, {remaining:.1f}s remaining")
    await _broadcast_blind_timer(lobby, math.ceil(remaining), late_role, paused=True)

async def handle_resume_timer(lobby, role, msg):
    late_role = lobby.get('_timer_late_role')
    if role == late_role: return          # only the waiting (non-late) player can resume
    if not lobby.get('_timer_paused'): return
    remaining = lobby.get('_timer_paused_remaining') or 0
    lobby['_timer_paused']           = False
    lobby['_timer_paused_remaining'] = None
    if remaining <= 0:
        await lose_life(lobby, late_role, cause='timer',
                        amount=ATTRITION_TIMER_DAMAGE if is_attrition(lobby) else 1)
        await _broadcast_blind_timer(lobby, 0)
        if lobby.get(f'{late_role}_lives', 1) <= 0:
            await end_match(lobby, get_enemy_role(late_role))
        return
    # Reset elapsed-time tracking so a subsequent pause computes correctly.
    lobby['_timer_start'] = time.time()
    lobby['_timer_secs']  = remaining
    lobby['_blind_timer_task'] = asyncio.create_task(
        _blind_timer_coro(lobby, late_role, remaining)
    )
    # Tell both clients the timer is live again at the remaining seconds.
    await _broadcast_blind_timer(lobby, math.ceil(remaining), late_role)

async def handle_ready_blind(lobby, role, msg):
    already = lobby.get(f'{role}_ready_blind')
    ch = blind_choices(lobby)
    # The blind this client is standing on. Taking a blind cancels the partner's
    # pending skip: a skip only happens when both asked for it at the same time.
    slot = msg.get('slot')
    idx  = _slot_index(slot)
    if idx:
        lobby['_blind_slot_index'] = idx
    other = get_enemy_role(role)
    if ch.get(other) and ch[other].get('kind') == 'skip':
        ch[other] = None
        lobby[f'{other}_ready_skip'] = False
        await _tell(lobby, other, {'action': 'skipCancelled'})
    if ch.get(other) and ch[other].get('kind') == 'blind' and idx and ch[other].get('slot'):
        other_idx = _slot_index(ch[other]['slot'])
        if other_idx and other_idx != idx:
            # They are on different blinds, which only a stray skip can cause.
            # All or nothing: nobody skips unless both asked, so both play the
            # earlier blind. The player already waiting on it stays readied; the
            # one who ran ahead is sent back to it.
            keep = min(idx, other_idx)
            behind = role if idx == keep else other
            ahead  = other if idx == keep else role
            ch[behind] = {'kind': 'blind', 'slot': BLIND_SLOTS[keep - 1]}
            ch[ahead]  = None
            lobby[f'{behind}_ready_blind'] = True
            lobby[f'{ahead}_ready_blind']  = False
            await _tell(lobby, ahead, {'action': 'syncBlind', 'slot': BLIND_SLOTS[keep - 1]})
            return
    ch[role] = {'kind': 'blind', 'slot': slot}
    lobby[f'{role}_ready_blind'] = True

    # Pick up any skips that happened on the blind immediately before this one
    # (e.g. skipping the Big blind) where no playHand was sent.
    # Only process when the field is present — absent means the client didn't
    # have new skip data, and we must not reset _skips_seen to 0.
    raw_skips = msg.get('skips')
    if raw_skips is not None:
        try:
            new_skips = int(raw_skips)
        except (TypeError, ValueError):
            new_skips = None
        if new_skips is not None:
            seen = int(lobby.get(f'_{role}_skips_seen', 0) or 0)
            if new_skips > seen:
                lobby['_skip_timer_bonus'] = int(lobby.get('_skip_timer_bonus', 0) or 0) + (new_skips - seen)
            lobby[f'_{role}_skips_seen'] = new_skips
            lobby[f'{role}_skips'] = new_skips

    # Speedrun: first player to ready
    if not lobby['host_first_ready'] and not lobby['guest_first_ready']:
        lobby[f'{role}_first_ready'] = True
        lobby['_first_ready_at'] = time.time()

    if lobby['host_ready_blind'] and lobby['guest_ready_blind']:
        if lobby.get('_blind_fired'):
            # The blind already started and this client readied again — it
            # missed the startBlind broadcast (dropped socket, reconnect).
            # Re-send it to that client only; the opponent is already playing.
            w = lobby.get(role)
            if w:
                # Re-send to the client that missed it, with the target this
                # blind is judged against so its HUD shows the same denominator
                # as the partner's.
                again = {'action': 'startBlind'}
                again['slot'] = BLIND_SLOTS[(lobby.get('_blind_slot_index') or 1) - 1]
                if is_peace(lobby) and lobby.get('_peace_chip_target'):
                    again['peace_target'] = lobby['_peace_chip_target']
                await send(w, again)
            return
        # Both ready: cancel any pending timer and start the blind
        task = lobby.pop('_blind_timer_task', None)
        if task and not task.done():
            task.cancel()
        lobby['_skip_timer_bonus'] = 0  # no timer needed; don't carry skip bonus into next blind
        _clear_timer_pause(lobby)
        await _broadcast_blind_timer(lobby, 0)
        await _fire_start_blind(lobby)
    else:
        # One player ready: start timer if configured
        if already:
            # A repeat ready (client recovery, UI quirk). Answering it with a
            # fresh clock would restart the opponent's countdown, so the second
            # half of this branch is skipped for it.
            return
        lobby[f'{role}_ready_blind'] = True
        enemy_role = get_enemy_role(role)
        timer_secs = int(lobby['options'].get('timer_seconds', 0) or 0)
        # Skips only buy time once. The clock is stretched for the skips logged
        # since the last blind that got a bonus, then the credit is spent, so a
        # match with six skips behind it doesn't hand out a huge clock forever.
        pending = int(lobby.get('_skip_timer_bonus', 0) or 0)
        timer_secs = timer_secs + pending * int(timer_secs / 2)
        lobby['_skip_timer_bonus'] = 0
        if timer_secs > 0:
            old = lobby.pop('_blind_timer_task', None)
            if old and not old.done():
                old.cancel()
            lobby['_blind_timer_task'] = asyncio.create_task(
                _blind_timer_coro(lobby, enemy_role, timer_secs)
            )
            lobby['_timer_start']     = time.time()
            lobby['_timer_secs']      = timer_secs
            lobby['_timer_late_role'] = enemy_role
            lobby['_timer_paused']    = False
            await _broadcast_blind_timer(lobby, timer_secs, enemy_role)

async def handle_unready_blind(lobby, role, msg):
    lobby[f'{role}_ready_blind'] = False
    ch = blind_choices(lobby)
    if ch.get(role) and ch[role].get('kind') == 'blind':
        ch[role] = None
    task = lobby.pop('_blind_timer_task', None)
    if task and not task.done():
        task.cancel()
    _clear_timer_pause(lobby)
    await _broadcast_blind_timer(lobby, 0)

async def handle_play_hand(lobby, role, msg):
    score_str  = str(msg.get('score', '0'))
    hands_left = int(msg.get('handsLeft', 0))
    try:
        new_skips = int(msg.get('skips', 0) or 0)
    except (TypeError, ValueError):
        new_skips = None
    if new_skips is not None:
        # The client sends G.GAME.skips, a run total. Only the increase since
        # the last hand played is a fresh skip worth extra clock.
        seen = int(lobby.get(f'_{role}_skips_seen', 0) or 0)
        if new_skips > seen:
            lobby['_skip_timer_bonus'] = int(lobby.get('_skip_timer_bonus', 0) or 0) + (new_skips - seen)
        lobby[f'_{role}_skips_seen'] = new_skips
        lobby[f'{role}_skips'] = new_skips

    score = parse_score(score_str)
    lobby[f'{role}_score'] = score
    if score > lobby[f'_{role}_best']:
        lobby[f'_{role}_best'] = score
    lobby[f'{role}_hands_left'] = hands_left

    # log_score: log10 of the actual score, sent by the client so that BigNum
    # scores beyond float64 (Amulet 10^800 etc.) compare correctly.
    # Old clients omit it; derive from the capped score as a safe fallback.
    raw_log = msg.get('log_score')
    if raw_log is not None:
        try:
            ls = float(raw_log)
            log_score = ls if math.isfinite(ls) else (math.log10(score) if score > 0 else -1.0)
        except (TypeError, ValueError):
            log_score = math.log10(score) if score > 0 else -1.0
    else:
        log_score = math.log10(score) if score > 0 else -1.0
    lobby[f'{role}_log_score'] = log_score

    # Track how many hands this player has played this blind (for turn-order masking).
    lobby[f'{role}_played_this_blind'] += 1
    my_hands   = lobby[f'{role}_played_this_blind']
    enemy_role = get_enemy_role(role)
    enemy_hands_played = lobby[f'{enemy_role}_played_this_blind']

    hide_score = lobby['options'].get('hide_score_until_played', False)

    # Send enemyInfo to the opponent.
    # Turn order: show my score to the opponent only once they've played as many
    # hands as I have — they see hand N's result only after they've played hand N.
    enemy_w = lobby.get(enemy_role)
    if enemy_w:
        show = (not hide_score) or (enemy_hands_played >= my_hands)
        await send(enemy_w, {
            'action':    'enemyInfo',
            'handsLeft': hands_left,
            'score':     score_str if show else None,
            'noScore':   not show,
            'skips':     lobby[f'{role}_skips'],
            'lives':     lobby[f'{role}_lives'],
        })

    # Send back the opponent's current score to the player who just played.
    # Show it to them if they've now played as many hands as the opponent has.
    my_w = lobby.get(role)
    if my_w:
        show_enemy = (not hide_score) or (my_hands >= enemy_hands_played)
        await send(my_w, {
            'action':    'enemyInfo',
            'handsLeft': lobby[f'{enemy_role}_hands_left'],
            'score':     str(lobby[f'{enemy_role}_score']) if show_enemy else None,
            'noScore':   not show_enemy,
            'skips':     lobby[f'{enemy_role}_skips'],
            'lives':     lobby[f'{enemy_role}_lives'],
        })

    # Only check endPvP when in a PvP blind
    if not lobby['_in_pvp_blind']:
        # Peace mode: combined-score blind check
        if lobby.get('_in_peace_blind') and not lobby.get('_peace_blind_cleared'):
            # Read chip_target from the message on first playHand (host-computed).
            pt = msg.get('peace_target')
            if pt is not None:
                try:
                    pt = float(pt)
                except (TypeError, ValueError):
                    pt = None
                # The host's number is the one both clients display: it computed
                # the scaled target from the blind's own requirement. A guest
                # that plays first is only a fallback until the host speaks.
                if pt and pt > 0 and (role == 'host' or not lobby.get('_peace_chip_target')):
                    if pt != lobby.get('_peace_chip_target'):
                        lobby['_peace_chip_target'] = pt
                        await broadcast(lobby, {'action': 'peaceTarget', 'target': pt})
            target  = float(lobby.get('_peace_chip_target') or 0.0)
            h_score = lobby['host_score']
            g_score = lobby['guest_score']
            combined = h_score + g_score
            h_hands  = lobby['host_hands_left']
            g_hands  = lobby['guest_hands_left']
            if target > 0 and combined >= target:
                lobby['_peace_blind_cleared'] = True
                await broadcast(lobby, {'action': 'peaceBlindCleared'})
                await reset_per_blind(lobby)
                log.info(f"lobby {lobby['_code']} peaceBlindCleared combined={combined:.3g} target={target:.3g}")
            elif h_hands <= 0 and g_hands <= 0:
                # Both out of hands, target not met → both lose
                lobby['_in_peace_blind'] = False
                await broadcast(lobby, {'action': 'peaceFailed'})
                log.info(f"lobby {lobby['_code']} peaceFailed combined={combined:.3g} target={target:.3g}")
                await end_match(lobby, None, peace_loss=True)
        return

    h = lobby['host_hands_left']
    g = lobby['guest_hands_left']
    hls = lobby['host_log_score']
    gls = lobby['guest_log_score']

    ends = (
        (g < 1 and gls < hls) or
        (h < 1 and hls < gls) or
        (h < 1 and g < 1)
    )
    if ends:
        await resolve_pvp(lobby)

def _make_gameover_msgs(lobby, winner_role, score_results):
    loser_role  = get_enemy_role(winner_role)
    winner_w    = lobby.get(winner_role)
    loser_w     = lobby.get(loser_role)
    winner_name = clients.get(winner_w, {}).get('username', '?') if winner_w else '?'
    loser_name  = clients.get(loser_w,  {}).get('username', '?') if loser_w  else '?'
    wr = score_results.get(winner_role) or {}
    lr = score_results.get(loser_role)  or {}
    winner_msg = {
        'action':     'winGame',
        **wr,
        'opp_score':      lr.get('score', 0),
        'opp_new_record': lr.get('new_record', False),
        'opp_name':       loser_name,
        'opp_ante':       lobby.get(f'{loser_role}_ante', 1),
        'opp_lives':      lobby.get(f'{loser_role}_lives', 0),
        'my_ante':        lobby.get(f'{winner_role}_ante', 1),
        'my_lives':       lobby.get(f'{winner_role}_lives', 0),
    }
    loser_msg = {
        'action':     'loseGame',
        **lr,
        'opp_score':      wr.get('score', 0),
        'opp_new_record': wr.get('new_record', False),
        'opp_name':       winner_name,
        'opp_ante':       lobby.get(f'{winner_role}_ante', 1),
        'opp_lives':      lobby.get(f'{winner_role}_lives', 0),
        'my_ante':        lobby.get(f'{loser_role}_ante', 1),
        'my_lives':       lobby.get(f'{loser_role}_lives', 0),
    }
    return winner_msg, loser_msg

async def resolve_pvp(lobby):
    lobby['_in_pvp_blind'] = False
    hs  = lobby['host_score']
    gs  = lobby['guest_score']
    hls = lobby['host_log_score']
    gls = lobby['guest_log_score']
    host_w  = lobby['host']
    guest_w = lobby['guest']

    if hls == gls:
        # Draw — no life lost
        await reset_per_blind(lobby)
        await broadcast(lobby, {'action': 'endPvP', 'lost': False})
        return

    winner_role = 'host' if hls > gls else 'guest'
    loser_role  = get_enemy_role(winner_role)

    damage = attrition_pvp_damage(hls, gls) if is_attrition(lobby) else 1
    await lose_life(lobby, loser_role, 'round', amount=damage)

    if lobby[f'{loser_role}_lives'] <= 0:
        await end_match(lobby, winner_role)
        return

    lobby['host_first_ready']  = False
    lobby['guest_first_ready'] = False
    await reset_per_blind(lobby)

    if host_w:
        await send(host_w,  {'action': 'endPvP', 'lost': winner_role == 'guest'})
    if guest_w:
        await send(guest_w, {'action': 'endPvP', 'lost': winner_role == 'host'})

    log.info(f"lobby {lobby['_code']} endPvP winner={winner_role} h={hs}(log={hls:.3g}) g={gs}(log={gls:.3g})")

async def handle_lobby_ready(writer, msg, lobby, role):
    is_ready = msg.get('action') == 'ready'
    lobby[f'{role}_lobby_ready'] = is_ready

    # Tell the other player about this change
    enemy_w = get_enemy_writer(lobby, role)
    if enemy_w:
        await send(enemy_w, {'action': 'peer_ready', 'ready': is_ready})

    # Auto-start when both players are ready
    if (lobby['host_lobby_ready'] and lobby['guest_lobby_ready']
            and lobby.get('guest') and not lobby.get('is_in_game')):
        lobby['host_lobby_ready']  = False
        lobby['guest_lobby_ready'] = False
        await handle_start_game(lobby, 'host', {})

async def check_jimbo_stake(writer, username):
    """Auto-grant jimbo_stake once a user has all 8 vanilla stake achievements."""
    for key in VANILLA_STAKE_KEYS:
        if not db.execute(
            "SELECT 1 FROM user_entitlements ue JOIN users u ON ue.user_id=u.id "
            "WHERE u.username=? COLLATE NOCASE AND ue.key=?", (username, key)
        ).fetchone():
            return
    if grant_achievement(username, 'jimbo_stake'):
        await send(writer, {'action': 'achievementUnlocked', 'key': ACHIEVEMENT_ICONS['jimbo_stake']})

async def handle_claim_achievement(writer, msg):
    key = msg.get('key', '')
    defn = ACHIEVEMENTS.get(key)
    # Only the one-off unlocks are claimable. Counted and stat achievements move
    # through incrementAchievement / game_results, so a claim for one of those
    # would skip the progress it is meant to measure.
    if not defn or defn['reserved'] or defn['threshold'] or defn['stat']:
        return
    username = clients.get(writer, {}).get('username')
    if not username:
        return
    if grant_achievement(username, key):
        await send(writer, {'action': 'achievementUnlocked', 'key': ACHIEVEMENT_ICONS[key]})

async def handle_increment_achievement(writer, msg):
    key    = msg.get('key', '')
    amount = int(msg.get('count', 0))
    defn   = ACHIEVEMENTS.get(key)
    if not defn or defn['reserved'] or not defn['threshold'] or amount <= 0:
        return
    username = clients.get(writer, {}).get('username')
    if not username:
        return
    row = db.execute(
        "SELECT id FROM users WHERE username=? COLLATE NOCASE", (username,)
    ).fetchone()
    if not row:
        return
    reached = increment_achievement_counter(row['id'], key, amount)
    if reached:
        if grant_achievement(username, key):
            await send(writer, {'action': 'achievementUnlocked', 'key': ACHIEVEMENT_ICONS[key]})
        if key in VANILLA_STAKE_KEYS:
            await check_jimbo_stake(writer, username)
    # The icon tooltips show lifetime progress, so refresh it after every move.
    await send(writer, {'action': 'counters', 'counters': get_achievement_progress(username)})

async def handle_fail_round(lobby, role, msg):
    if not lobby['options'].get('death_on_round_loss', True):
        return

    # The blind clock is "hurry up and ready the next blind". A player who just
    # died to a blind has already paid for this round, so disarm it — left
    # running, it billed them a second life when it ran down, and if the blind
    # had taken their last life it sent a second end screen.
    if lobby.get('_timer_late_role') == role:
        task = lobby.pop('_blind_timer_task', None)
        if task and not task.done():
            task.cancel()
        _clear_timer_pause(lobby)
        lobby['_timer_late_role'] = None
        # Explicit 0: a paused clock has no task to do this from its finally.
        await _broadcast_blind_timer(lobby, 0)

    damage = max(1, int(msg.get('damage', 1))) if is_attrition(lobby) else 1
    await lose_life(lobby, role, 'round', amount=damage)

    if lobby[f'{role}_lives'] <= 0:
        await end_match(lobby, get_enemy_role(role))

async def handle_set_ante(lobby, role, msg):
    lobby[f'{role}_ante'] = int(msg.get('ante', 1))

async def handle_set_location(lobby, role, msg):
    location = msg.get('location', '')
    enemy_w  = get_enemy_writer(lobby, role)
    if enemy_w:
        await send(enemy_w, {'action': 'enemyLocation', 'location': location})

async def handle_new_round(lobby, role, msg):
    lobby[f'{role}_round_lives_blocker'] = False

async def handle_game_stats(lobby, role, msg):
    # Final board for the end screen. Stored per role so whichever side finishes
    # last still gets the other's; relayed straight over when both are in.
    stats = {
        'jokers':              list(msg.get('jokers') or []),
        'joker_names':         list(msg.get('joker_names') or []),
        'consumables':         list(msg.get('consumables') or []),
        'deck':                msg.get('deck'),
        'vouchers':            list(msg.get('vouchers') or []),
        'most_played_hand':    msg.get('most_played_hand'),
        'most_played_hand_amt': float(msg.get('most_played_hand_amt') or 0),
        'skips':               float(msg.get('skips') or 0),
        'rerolls':             float(msg.get('rerolls') or 0),
        'purchases':           float(msg.get('purchases') or 0),
        'played':              float(msg.get('played') or 0),
        'discarded':           float(msg.get('discarded') or 0),
        'spent':               float(msg.get('spent') or 0),
        'round':               float(msg.get('round') or 0),
        'hands':               dict(msg.get('hands') or {}),
        'handlist':            list(msg.get('handlist') or []),
    }
    lobby[f'{role}_stats'] = stats
    enemy_role = get_enemy_role(role)
    enemy_w = lobby.get(enemy_role)
    if enemy_w:
        await send(enemy_w, {'action': 'enemyStats', **stats})
    other = lobby.get(f'{enemy_role}_stats')
    if other:
        await send(lobby[role], {'action': 'enemyStats', **other})

async def handle_lobby_options(lobby, role, msg):
    if role != 'host':
        return
    for key in ('lives', 'seed', 'back', 'stake', 'challenge', 'gamemode', 'ruleset',
                'death_on_round_loss', 'hide_score_until_played', 'pvp_start_ante',
                'comeback_gold', 'timer_seconds', 'pvp_boss_effects', 'sleeve',
                'weeworld_showman', 'layer_options', 'decksmith', 'printer', 'pages',
                'same_deck', 'same_seed',
                'fixed_queues',
                'peace_scale_chips', 'peace_sync_deck'):
        if key in msg:
            lobby['options'][key] = msg[key]
    # Relay to guest so they see the config update
    guest_w = lobby.get('guest')
    if guest_w:
        await send(guest_w, {**msg, 'action': 'lobbyOptions'})

# The guest's own run choices. Only meaningful with same_deck off, but always
# accepted so the host's client can show what the guest picked.
GUEST_CHOICE_KEYS = ('guest_back', 'guest_stake', 'guest_seed', 'guest_challenge',
                     'guest_sleeve', 'guest_decksmith', 'guest_printer', 'guest_pages')

async def handle_guest_choices(lobby, role, msg):
    if role != 'guest':
        return
    for key in GUEST_CHOICE_KEYS:
        if key in msg:
            lobby['options'][key] = msg[key]
    host_w = lobby.get('host')
    if host_w:
        out = {'action': 'guestChoices'}
        for key in GUEST_CHOICE_KEYS:
            if key in msg:
                out[key] = msg[key]
        await send(host_w, out)

async def handle_ready_shop(lobby, role, msg):
    """Peace mode: barrier before leaving the shop. Both must confirm."""
    if not is_peace(lobby):
        return
    lobby[f'{role}_ready_shop'] = True
    if lobby.get('host_ready_shop') and lobby.get('guest_ready_shop'):
        lobby['host_ready_shop'] = False
        lobby['guest_ready_shop'] = False
        await broadcast(lobby, {'action': 'shopReady'})
        log.info(f"lobby {lobby['_code']} shopReady")

async def handle_unready_shop(lobby, role, msg):
    """Peace mode: cancel a pending readyShop (player went back into the shop)."""
    lobby[f'{role}_ready_shop'] = False

async def handle_ready_skip(lobby, role, msg):
    """Peace mode: barrier for skipping a blind. Both must agree."""
    if not is_peace(lobby):
        return
    ch = blind_choices(lobby)
    other = get_enemy_role(role)
    if ch.get(other) and ch[other].get('kind') == 'blind':
        # The other player is taking this blind; a skip needs both, so this
        # request is refused instead of silently applied to both.
        ch[role] = None
        lobby[f'{role}_ready_skip'] = False
        await _tell(lobby, role, {'action': 'skipCancelled'})
        return
    ch[role] = {'kind': 'skip'}
    lobby[f'{role}_ready_skip'] = True
    if ch.get('host') and ch.get('guest') \
       and ch['host'].get('kind') == 'skip' and ch['guest'].get('kind') == 'skip':
        ch['host'] = None
        ch['guest'] = None
        lobby['host_ready_skip']  = False
        lobby['guest_ready_skip'] = False
        # Both skipped: move to the next blind and tell both which one it is.
        nxt = min((lobby.get('_blind_slot_index') or 1) + 1, len(BLIND_SLOTS))
        lobby['_blind_slot_index'] = nxt
        await broadcast(lobby, {'action': 'doSkip', 'slot': BLIND_SLOTS[nxt - 1]})
        log.info(f"lobby {lobby['_code']} doSkip agreed -> {BLIND_SLOTS[nxt - 1]}")

async def handle_unready_skip(lobby, role, msg):
    """Peace mode: cancel a pending readySkip."""
    lobby[f'{role}_ready_skip'] = False
    ch = blind_choices(lobby)
    if ch.get(role) and ch[role].get('kind') == 'skip':
        ch[role] = None

async def handle_partner_state(lobby, role, msg):
    """Peace mode: relay hands/discards/money and what the sender is doing next."""
    enemy_w = get_enemy_writer(lobby, role)
    if enemy_w:
        await send(enemy_w, {
            'action':   'partnerState',
            'hands':    msg.get('hands', 0),
            'discards': msg.get('discards', 0),
            'money':    msg.get('money', 0),
            'state':    msg.get('state', 'menu'),
            'ready':    msg.get('ready', False),
            'slot':     msg.get('slot'),
        })

async def handle_deck_change(lobby, role, msg):
    """Peace mode: relay a card change (add/destroy/modify) to the opponent."""
    enemy_w = get_enemy_writer(lobby, role)
    if enemy_w:
        await send(enemy_w, {**msg, 'action': 'deckChange'})

async def handle_deck_snapshot(lobby, role, msg):
    """One-shot full-deck snapshot from one client to the other."""
    enemy_w = get_enemy_writer(lobby, role)
    if enemy_w:
        await send(enemy_w, {**msg, 'action': 'deckSnapshot'})

async def handle_hand_snapshot(lobby, role, msg):
    """One-shot hand-level snapshot from one client to the other."""
    enemy_w = get_enemy_writer(lobby, role)
    if enemy_w:
        await send(enemy_w, {**msg, 'action': 'handSnapshot'})

async def handle_hand_level(lobby, role, msg):
    """Peace mode: relay a hand-level-up (Planet card) to the opponent."""
    enemy_w = get_enemy_writer(lobby, role)
    if enemy_w:
        await send(enemy_w, {**msg, 'action': 'handLevel'})

async def handle_forfeit(writer):
    """A player left a live match through the pause menu's Forfeit button.
    Told apart from a plain 'leave' so the other client can say what happened,
    and the lobby closes the way a mid-game leave closes it. The walk-away is
    recorded as a loss for them and a win for the other player."""
    info = clients.get(writer)
    if not info:
        return
    code  = info.get('code')
    lobby = lobbies.get(code) if code else None
    if lobby:
        role     = info.get('role')
        peer     = get_enemy_writer(lobby, role)
        in_game  = lobby.get('is_in_game', False)
        if in_game:
            winner_role = get_enemy_role(role)
            # Drop any live blind clock first: the lobby is about to go away
            # and a coro still holding it would bill a life to nobody.
            task = lobby.pop('_blind_timer_task', None)
            if task and not task.done():
                task.cancel()
            await handle_record_result(lobby, winner_role)
            log.info(f"lobby {code} forfeited by {role}, win to {winner_role}")
        if peer:
            if in_game:
                await send(peer, {'action': 'stopGame', 'cause': 'forfeit'})
            else:
                await send(peer, {'action': 'peer_left'})
        lobbies.pop(code, None)
    info.pop('code', None)
    info.pop('role', None)

# spectators

def publish_viewers(lobby, recipient=None):
    viewers = sorted((clients[writer] for writer in lobby['spectators']),
                     key=lambda viewer: viewer['viewer_number'])
    names = [viewer.get('account_name') or f"Spectator {viewer['viewer_number']}" for viewer in viewers]
    positions = {viewer['viewer_number']: row for row, viewer in enumerate(viewers, 1)}
    recipients = (recipient,) if recipient else (lobby['host'], lobby['guest'], *lobby['spectators'])
    for writer in recipients:
        if writer in clients and not writer.is_closing():
            try:
                row = positions[clients[writer]['viewer_number']] if writer in lobby['spectators'] else None
                write_message(writer, {
                    'action': 'spectatorRoster', 'code': lobby['_code'],
                    'names': names, 'your_row': row,
                })
            except (OSError, RuntimeError):
                pass

def unsubscribe(writer, info):
    lobby = info.pop('watching', None)
    if lobby is not None:
        lobby['spectators'].discard(writer)
        publish_viewers(lobby)

def player_account_names(lobby):
    names = {}
    for role in ('host', 'guest'):
        name = clients.get(lobby.get(role), {}).get('account_name')
        if name:
            names[role] = name
    return names

def watch_lobby(lobby):
    seats = {}
    for role in ('host', 'guest'):
        player = clients.get(lobby[role])
        if player is not None:
            seats[role] = player.get('username') or role.title()
    return {
        'code'       : lobby['_code'],
        'playing'    : lobby['is_in_game'],
        'seats'      : seats,
        'viewers'    : len(lobby['spectators']),
        'host_ready' : lobby['host_lobby_ready'],
        'guest_ready': lobby['guest_lobby_ready'],
    }

async def promote_guest(lobby):
    guest = lobby['guest']
    info = clients[guest]
    lobby['host']          = guest
    lobby['guest']         = None
    lobby['host_user_id']  = info.get('user_id')
    lobby['guest_user_id'] = None
    # Carry the former guest's pfp into the host slot.
    lobby['host_pfp'] = info.get('pfp', 'default')
    lobby['host_lobby_ready'] = lobby['guest_lobby_ready'] = False
    info['role'] = 'host'
    await send(guest, {
        'action':  'promoted_to_host',
        'code':    lobby['_code'],
        'options': lobby['options'],
    })

async def change_seat(writer, msg):
    info = clients[writer]
    if msg['action'] == 'takeSeat':
        lobby = info.get('watching')
        seat = msg.get('seat')
        if (not lobby or lobbies.get(lobby['_code']) is not lobby or lobby['is_in_game']
                or seat != 'guest' or lobby['guest'] is not None or lobby['host'] not in clients):
            await send(writer, {'action': 'seatUnavailable'})
            return
        unsubscribe(writer, info)
        await handle_join(writer, {**msg, 'code': lobby['_code']})
        return

    lobby = lobbies.get(info.get('code'))
    role = info.get('role')
    if not lobby or lobby['is_in_game'] or role not in ('host', 'guest') or lobby[role] is not writer:
        await send(writer, {'action': 'seatUnavailable'})
        return
    peer = lobby[get_enemy_role(role)]
    if peer not in clients or peer.is_closing():
        await send(writer, {'action': 'seatUnavailable', 'reason': 'last_player'})
        return
    lobby[role] = lobby[role + '_user_id'] = None
    lobby['host_lobby_ready'] = lobby['guest_lobby_ready'] = False
    info.pop('code')
    info.pop('role')
    if role == 'host':
        await promote_guest(lobby)
    else:
        await send(peer, {'action': 'peer_left'})
    await handle_spectate(writer, {**msg, 'code': lobby['_code'], 'switched': True})

async def handle_spectate(writer, msg):
    info = clients[writer]
    code = str(msg.get('code', '')).strip().upper()
    lobby = lobbies.get(code)
    if info.get('code') or not lobby:
        await send(writer, {'action': 'watchEnded', 'reason': 'Room unavailable'})
        return
    if msg.get('stream') != 1 or msg.get('codec') != 'lz4':
        await send(writer, {'action': 'watchEnded', 'reason': 'Update War to spectate this room'})
        return
    unsubscribe(writer, info)
    numbers = lobby['viewer_numbers']
    if writer not in numbers:
        lobby['next_viewer'] = lobby.get('next_viewer', 0) + 1
        numbers[writer] = lobby['next_viewer']
    info['viewer_number'] = numbers[writer]
    lobby['spectators'].add(writer)
    info['watching']      = lobby
    info['pane_widths']   = {}
    info['binary_viewer'] = False
    info['h264_synced']   = {}
    info['watch_sent']    = {}
    info['watch_acked']   = {}
    token = info.setdefault('video_token', secrets.token_hex(16))
    await send(writer, {
        'action': 'watchJoined', 'stream': 1,
        'names':       player_account_names(lobby),
        'lobby':       watch_lobby(lobby),
        'switched':    msg.get('switched') is True,
        'video_token': token,
    })
    publish_viewers(lobby)

def handle_watch_ack(writer, msg):
    info = clients[writer]
    if not info.get('watching'):
        return
    for role in ('host', 'guest'):
        ack = msg.get(role)
        if type(ack) is int and info['watch_acked'].get(role, 0) < ack <= info['watch_sent'].get(role, 0):
            info['watch_acked'][role] = ack

async def handle_watch_pull(writer, msg):
    info = clients[writer]
    lobby = info.get('watching')
    if not lobby or lobbies.get(lobby['_code']) is not lobby:
        unsubscribe(writer, info)
        await send(writer, {'action': 'watchEnded', 'reason': 'Room closed'})
        return
    preview = msg.get('lobby_preview') is True
    info['lobby_preview'] = preview
    if msg.get('binary_pictures') is not True:
        unsubscribe(writer, info)
        await send(writer, {'action': 'watchEnded', 'reason': 'Update War to spectate this room'})
        return
    info['binary_viewer'] = True
    info['h264_viewer'] = msg.get('h264') is True
    sizes = msg.get('pane_widths')
    info['pane_widths'] = {
        role: sizes[role] for role in ('host', 'guest')
        if type(sizes.get(role)) is int and 1 <= sizes[role] <= 3840
    } if isinstance(sizes, dict) else {}
    if lobby['is_in_game'] or preview:
        now = asyncio.get_running_loop().time()
        for role in ('host', 'guest'):
            player = clients.get(lobby[role])
            if player is None:
                continue
            player['stream_until'] = now + 2
            player['stream_room']  = lobby
            if now - player.get('stream_refresh', -10) <= 0.25:
                continue
            player['stream_refresh'] = now
            demand = max(clients[w].get('pane_widths', {}).get(role, 960) for w in lobby['spectators'])
            width = next(w for w in (960, *HD_WIDTHS) if w >= demand)
            player['capture_width'] = width
            player['binary_sender'] = True
            token = player.setdefault('video_token', secrets.token_hex(16))
            watching = [clients[w] for w in lobby['spectators']
                        if lobby['is_in_game'] or clients[w].get('lobby_preview')]
            codec = 'h264' if watching and all(v.get('h264_viewer') for v in watching) else 'lz4'
            await send(lobby[role], {
                'action': 'watchCapture', 'stream': 1, 'codec': codec,
                'lobby_preview':   preview,
                'width':           width,
                'binary_pictures': True,
                'video_token':     token,
            })
    await send(writer, {
        'action': 'watchReady',
        'names':  player_account_names(lobby),
        'lobby':  watch_lobby(lobby),
    })

async def handle_video_attach(writer, msg):
    # Replacing a video connection shouldn't cost the player their seat.
    token = msg.get('token')
    if clients[writer].get('code') or type(token) is not str or len(token) != 32:
        return
    owner = next((w for w, i in clients.items() if i.get('video_token') == token), None)
    if owner is None or owner is writer:
        await send(writer, {'action': 'videoRejected'})
        return
    old = clients[owner].get('video_writer')
    clients[owner]['video_writer'] = writer
    clients[writer].update(video_for=owner, binary_sender=True)
    if old is not None and old is not writer:
        old.close()
    await send(writer, {'action': 'videoAttached'})

async def request_keyframe(player):
    info = clients.get(player)
    if info is None:
        return
    now = asyncio.get_running_loop().time()
    if now - info.get('keyframe_asked', -10) < 0.5:
        return
    info['keyframe_asked'] = now
    await send(player, {'action': 'watchKeyframe'})

async def handle_viewer_keyframe(writer, msg):
    info = clients[writer]
    lobby = info.get('watching')
    role = msg.get('role')
    if not lobby or role not in ('host', 'guest') or lobby.get(role) is None:
        return
    info.setdefault('h264_synced', {})[role] = False
    await request_keyframe(lobby[role])

async def handle_watch_frame(writer, msg):
    info = clients[writer]
    player = info.get('video_for')
    if player is not None:
        info = clients.get(player)
        if info is None or info.get('video_writer') is not writer:
            return
        writer = player
    lobby = lobbies.get(info.get('code'))
    data, height = msg.get('pixels'), msg.get('height')
    t = asyncio.get_running_loop().time()
    width, codec = msg.get('width', 480), msg.get('codec')
    streaming = info.get('stream_room') is lobby and t < info.get('stream_until', 0)
    if not lobby or not streaming or lobby.get(info.get('role')) is not writer:
        return
    if not isinstance(data, bytes) or type(height) is not int or type(width) is not int:
        return
    if width not in (480, 720, 960, *HD_WIDTHS) or width > max(960, info.get('capture_width', 960)):
        return
    if not 1 <= height <= min(2160, width * 0.75):
        return

    if codec is None:
        if width != 480 or len(data) != 480 * height * 2:
            return
    elif codec == 'lz4':
        if not 5 <= len(data) <= (FRAME_MAX if width > 960 else SD_FRAME_MAX):
            return
        if int.from_bytes(data[:4], 'little') != width * height * 2:
            return
    elif codec == 'h264':
        if height % 2 or not 4 <= len(data) <= FRAME_MAX:
            return
    else:
        return
    keyframe = codec == 'h264' and msg.get('key') is True

    slots = {}
    supplied = msg.get('slots')
    if not lobby['is_in_game'] and isinstance(supplied, dict):
        for key in ('host', 'guest', 'spectators'):
            box = supplied.get(key)
            if (isinstance(box, list) and len(box) == 4
                    and all(type(n) in (int, float) and -2 <= n <= 3 for n in box)
                    and box[0] < box[2] and box[1] < box[3]):
                slots[key] = box
    role = info['role']
    fields = {'action': 'watchView', 'role': role, 'height': height, 'width': width, 'codec': codec}
    if keyframe:
        fields['key'] = True
    want_key = False
    captured = msg.get('capture_time')
    if type(captured) in (int, float) and 0 <= captured <= 1e12:
        fields['capture_time'] = captured
    if slots:
        fields['slots'] = slots
    fields['pixel_bytes'] = len(data)
    binary_header = None
    for viewer in lobby['spectators']:
        state = clients[viewer]
        if not state.get('binary_viewer') or not (lobby['is_in_game'] or state.get('lobby_preview')):
            continue
        sent = state['watch_sent'].get(role, 0)
        synced = state.setdefault('h264_synced', {})
        if codec == 'h264':
            # After a dropped frame, wait for a keyframe before resuming.
            if not state.get('h264_viewer'):
                continue
            if keyframe:
                synced[role] = True
            elif not synced.get(role):
                want_key = True
                continue
        else:
            synced[role] = False
        # Both copies of the frame share one ack.
        extra = state.get('video_writer')
        # https://docs.python.org/3/library/asyncio-protocol.html#asyncio.WriteTransport.get_write_buffer_size
        targets = [
            w for w in (viewer, extra)
            if w is not None and (w is viewer or w in clients)
            and not w.is_closing() and w.transport.get_write_buffer_size() <= WRITE_BUF_MAX
        ]
        if sent - state['watch_acked'].get(role, 0) >= MAX_UNACKED or not targets:
            if codec == 'h264':
                synced[role] = False
                want_key = True
            continue
        try:
            if binary_header is None:
                binary_header = json.dumps(fields, separators=(',', ':'))[1:].encode() + b'\n'
            for target in targets:
                if target is viewer:
                    header = b'{"frame":%d,"_seq":%d,' % (sent + 1, next_sequence(state))
                else:
                    header = b'{"frame":%d,' % (sent + 1)
                target.write(header + binary_header)
                target.write(data)
            state['watch_sent'][role] = sent + 1
        except (OSError, RuntimeError):
            continue
    if want_key:
        await request_keyframe(writer)


# main dispatch

# Simple peer relay actions (no server logic)
RELAY_ACTIONS = {'hello', 'chat', 'modData'}

async def dispatch(writer, msg):
    action = msg.get('action')
    # Any message from the client proves the connection is alive.
    # Reset the heartbeat flag so a brief stall doesn't kill a healthy session.
    info = clients.get(writer)
    if info is not None:
        info['_waiting_pong'] = False

    # spectators
    if action in ('takeSeat', 'giveUpSeat'):
        await change_seat(writer, msg)
        return
    if action == 'spectate':      return await handle_spectate(writer, msg)
    if action == 'unwatch':       return unsubscribe(writer, clients[writer])
    if action == 'watchPull':     return await handle_watch_pull(writer, msg)
    if action == 'watchFrame':    return await handle_watch_frame(writer, msg)
    if action == 'watchAck':      return handle_watch_ack(writer, msg)
    if action == 'videoAttach':   return await handle_video_attach(writer, msg)
    if clients[writer].get('video_for') is not None and action != 'pong':
        return
    if action == 'watchKeyframe': return await handle_viewer_keyframe(writer, msg)
    if clients[writer].get('watching') and action != 'pong':
        return
    # auth
    if   action == 'register':      await handle_register(writer, msg)
    elif action == 'get_salt':      await handle_get_salt(writer, msg)
    elif action == 'login':         await handle_login(writer, msg)
    elif action == 'token_login':   await handle_token_login(writer, msg)
    elif action == 'logout':        await handle_logout(writer, msg)
    elif action == 'stats':         await handle_stats(writer, msg)
    elif action == 'claimAchievement':     await handle_claim_achievement(writer, msg)
    elif action == 'incrementAchievement': await handle_increment_achievement(writer, msg)
    # heartbeat
    elif action == 'pong':
        info = clients.get(writer)
        if info is not None:
            info['_waiting_pong'] = False
    # lobby management
    elif action == 'create':        await handle_create(writer, msg)
    elif action == 'join':          await handle_join(writer, msg)
    elif action == 'rejoin_host':   await handle_rejoin_host(writer, msg)
    elif action == 'rejoin_match':  await handle_rejoin_match(writer, msg)
    elif action == 'forfeit':
        await handle_forfeit(writer)
    elif action == 'leave':
        info = clients.get(writer)
        if not info:
            return
        code  = info.get('code')
        lobby = lobbies.get(code) if code else None
        if lobby:
            role    = info.get('role')
            in_game = lobby.get('is_in_game', False)
            if in_game:
                # Mid-game leave: notify peer, record the result, close lobby.
                # Cancel any running grace coro so it doesn't try to end a closed match.
                grace_task = lobby.pop('_grace_task', None)
                if grace_task and not grace_task.done():
                    grace_task.cancel()
                lobby['_grace_role'] = None
                await broadcast(lobby, {'action': 'peer_left'}, exclude=writer)
                await end_match(lobby, get_enemy_role(role))
                lobbies.pop(code, None)
                log.info(f"lobby {code} closed (role={role} in_game, left)")
            elif role == 'host':
                if lobby.get('guest') is not None:
                    # Promote the guest to host so they don't lose the lobby.
                    await promote_guest(lobby)
                    log.info(f"lobby {code} host left, guest promoted to host")
                else:
                    # No guest — close the empty lobby.
                    lobbies.pop(code, None)
                    log.info(f"lobby {code} closed (host left, no guest)")
            else:
                # Guest leaves: notify host, keep lobby open for a new guest.
                if lobby.get('guest') is writer:
                    lobby['guest'] = None
                lobby['host_lobby_ready']  = False
                lobby['guest_lobby_ready'] = False
                await broadcast(lobby, {'action': 'peer_left'}, exclude=writer)
                remaining = lobby.get('host') is not None
                if not remaining:
                    lobbies.pop(code, None)
                    log.info(f"lobby {code} closed (empty after guest left)")
                else:
                    log.info(f"lobby {code} guest left, lobby held")
        # keep connection alive — reused by next join/create without re-authing
        info.pop('code', None)
        info.pop('role', None)
    elif action in ('ready', 'unready'):
        info  = clients.get(writer)
        if not info: return
        lobby = lobbies.get(info.get('code'))
        if not lobby: return
        await handle_lobby_ready(writer, msg, lobby, info['role'])
    # lobby options (host only, relayed to guest)
    elif action in ('config', 'lobbyOptions'):
        info  = clients.get(writer)
        if not info: return
        lobby = lobbies.get(info.get('code'))
        if not lobby: return
        await handle_lobby_options(lobby, info['role'], msg)
    # the guest's own run choices, used when the lobby allows separate decks
    elif action == 'guestChoices':
        info  = clients.get(writer)
        if not info: return
        lobby = lobbies.get(info.get('code'))
        if not lobby: return
        await handle_guest_choices(lobby, info['role'], msg)
    # reconnect timer pause/resume (waiting player controls the grace countdown)
    elif action == 'pauseReconnectTimer':
        info  = clients.get(writer)
        if not info: return
        lobby = lobbies.get(info.get('code'))
        if not lobby: return
        await handle_pause_reconnect_timer(lobby, info['role'])
    elif action == 'resumeReconnectTimer':
        info  = clients.get(writer)
        if not info: return
        lobby = lobbies.get(info.get('code'))
        if not lobby: return
        await handle_resume_reconnect_timer(lobby, info['role'])
    # game actions
    elif action in RELAY_ACTIONS:
        info  = clients.get(writer)
        if not info: return
        lobby = lobbies.get(info.get('code'))
        if not lobby: return
        if action == 'modData':
            data_bytes = len(json.dumps(msg.get('data')).encode())
            if data_bytes > 4096:
                await send(writer, {'action': 'error', 'reason': 'mod_data_too_large'})
                return
        msg['_from'] = info['role']
        await broadcast(lobby, msg, exclude=writer)
    elif action in ('startGame', 'readyBlind', 'unreadyBlind', 'playHand',
                    'failRound', 'setAnte', 'setLocation', 'newRound', 'gameStats',
                    'setLives', 'pauseTimer', 'resumeTimer',
                    'readyShop', 'unreadyShop', 'readySkip', 'unreadySkip',
                    'deckChange', 'partnerState', 'handLevel', 'deckSnapshot', 'handSnapshot'):
        info  = clients.get(writer)
        if not info: return
        lobby = lobbies.get(info.get('code'))
        if not lobby: return
        role = info['role']
        if   action == 'startGame':    await handle_start_game(lobby, role, msg)
        elif action == 'readyBlind':   await handle_ready_blind(lobby, role, msg)
        elif action == 'unreadyBlind': await handle_unready_blind(lobby, role, msg)
        elif action == 'pauseTimer':   await handle_pause_timer(lobby, role, msg)
        elif action == 'resumeTimer':  await handle_resume_timer(lobby, role, msg)
        elif action == 'playHand':     await handle_play_hand(lobby, role, msg)
        elif action == 'failRound':    await handle_fail_round(lobby, role, msg)
        elif action == 'setAnte':      await handle_set_ante(lobby, role, msg)
        elif action == 'setLocation':  await handle_set_location(lobby, role, msg)
        elif action == 'newRound':     await handle_new_round(lobby, role, msg)
        elif action == 'gameStats':    await handle_game_stats(lobby, role, msg)
        elif action == 'setLives':     await handle_set_lives(lobby, role, msg)
        # Peace mode
        elif action == 'readyShop':    await handle_ready_shop(lobby, role, msg)
        elif action == 'unreadyShop':  await handle_unready_shop(lobby, role, msg)
        elif action == 'readySkip':    await handle_ready_skip(lobby, role, msg)
        elif action == 'unreadySkip':  await handle_unready_skip(lobby, role, msg)
        elif action == 'deckChange':    await handle_deck_change(lobby, role, msg)
        elif action == 'deckSnapshot':  await handle_deck_snapshot(lobby, role, msg)
        elif action == 'handSnapshot':  await handle_hand_snapshot(lobby, role, msg)
        elif action == 'partnerState': await handle_partner_state(lobby, role, msg)
        elif action == 'handLevel':    await handle_hand_level(lobby, role, msg)

async def handle_set_lives(lobby, role, msg):
    enemy_role = get_enemy_role(role)
    if msg.get('my_lives') is not None:
        lobby[f'{role}_lives'] = max(0, int(msg['my_lives']))
        lives = lobby[f'{role}_lives']
        w  = lobby.get(role)
        ew = lobby.get(enemy_role)
        if w:
            await send(w, {'action': 'playerInfo', 'lives': lives})
        if ew:
            await send(ew, {
                'action':    'enemyInfo',
                'handsLeft': lobby.get(f'{role}_hands_left', 0),
                'score':     str(lobby.get(f'{role}_score', 0)),
                'skips':     lobby.get(f'{role}_skips', 0),
                'lives':     lives,
            })
        # A client-reported death (On The Clock expiry, attrition HP) ends the
        # match like every other one. Without this the loser sits at zero lives
        # and no win/loseGame is ever sent.
        if lives <= 0 and lobby.get('is_in_game'):
            await end_match(lobby, enemy_role)
    if msg.get('enemy_lives') is not None:
        lobby[f'{enemy_role}_lives'] = max(0, int(msg['enemy_lives']))
        lives = lobby[f'{enemy_role}_lives']
        w  = lobby.get(enemy_role)
        ew = lobby.get(role)
        if w:
            await send(w, {'action': 'playerInfo', 'lives': lives})
        if ew:
            await send(ew, {
                'action':    'enemyInfo',
                'handsLeft': lobby.get(f'{enemy_role}_hands_left', 0),
                'score':     str(lobby.get(f'{enemy_role}_score', 0)),
                'skips':     lobby.get(f'{enemy_role}_skips', 0),
                'lives':     lives,
            })

# connection lifecycle

async def heartbeat_task(writer, sid):
    await asyncio.sleep(PING_INTERVAL)
    while writer in clients:
        await send(writer, {'action': 'ping'})
        clients[writer]['_waiting_pong'] = True
        await asyncio.sleep(PONG_TIMEOUT)
        if writer not in clients:
            break
        if clients[writer].get('_waiting_pong'):
            log.info(f'sid={sid} pong timeout — closing dead connection')
            try:
                writer.close()
            except Exception:
                pass
            break
        await asyncio.sleep(PING_INTERVAL - PONG_TIMEOUT)

async def handle_rejoin_host(writer, msg):
    code  = (msg.get('code') or '').upper().strip()
    lobby = lobbies.get(code)
    info  = clients.get(writer, {})

    if not lobby:
        await send(writer, {'action': 'error', 'reason': 'no_lobby'})
        return
    # Only the current host can reclaim the seat.
    if not info.get('user_id') or info['user_id'] != lobby.get('host_user_id'):
        await send(writer, {'action': 'error', 'reason': 'no_lobby'})
        return
    # evict any stale writer still in the slot (heartbeat-race)
    old = lobby.get('host')
    if old is not None:
        clients.pop(old, None)
        try:
            old.close()
        except Exception:
            pass
        lobby['host'] = None

    lobby['host'] = writer
    lobby['_host_reconnect_deadline'] = None
    lobby['host_lobby_ready']  = False
    lobby['guest_lobby_ready'] = False
    clients[writer] = {**clients[writer], 'code': code, 'role': 'host'}
    if msg.get('mod_version'):   clients[writer]['mod_version']   = msg['mod_version']
    if msg.get('smods_version'): clients[writer]['smods_version'] = msg['smods_version']

    guest_w        = lobby.get('guest')
    guest_username = clients.get(guest_w, {}).get('username') if guest_w else None

    await send(writer, {
        'action':         'rejoined',
        'code':           code,
        'guest_username': guest_username,
        'options':        lobby.get('options', {}),
        'guest_mod_version':   clients.get(guest_w, {}).get('mod_version') if guest_w else None,
        'guest_smods_version': clients.get(guest_w, {}).get('smods_version') if guest_w else None,
    })
    if guest_w:
        await send(guest_w, {
            'action':   'peer_rejoined',
            'username': info.get('username', 'Host'),
            'mod_version':   clients[writer].get('mod_version'),
            'smods_version': clients[writer].get('smods_version'),
        })
    publish_viewers(lobby, writer)
    log.info(f'lobby {code} host rejoined')

async def handle_client(reader, writer):
    sid = os.urandom(3).hex()
    log.info(f"connect sid={sid}")
    clients[writer] = {'_seq': 0, '_waiting_pong': False}
    _write_status()

    # OS-level TCP keepalive: detect dead sockets at the network layer
    raw = writer.get_extra_info('socket')
    if raw:
        try:
            raw.setsockopt(_socket.SOL_SOCKET, _socket.SO_KEEPALIVE, 1)
            raw.setsockopt(_socket.IPPROTO_TCP, _socket.TCP_KEEPIDLE,  30)
            raw.setsockopt(_socket.IPPROTO_TCP, _socket.TCP_KEEPINTVL, 10)
            raw.setsockopt(_socket.IPPROTO_TCP, _socket.TCP_KEEPCNT,    5)
        except (AttributeError, OSError):
            pass

    hb  = asyncio.ensure_future(heartbeat_task(writer, sid))
    buf = bytearray()
    scanned = 0
    try:
        while True:
            chunk = await reader.read(256 * 1024)
            if not chunk:
                break
            buf.extend(chunk)
            sender = clients.get(writer, {})
            offset = 0
            while True:
                end = buf.find(b'\n', scanned)
                if end < 0:
                    break
                if end - offset > MSG_MAX:
                    return
                line = buf[offset:end]
                offset = scanned = end + 1
                if not line:
                    continue
                try:
                    msg = json.loads(line)
                except Exception:
                    continue
                if isinstance(msg, dict) and msg.get('action') == 'watchFrame':
                    size = msg.get('pixel_bytes')
                    if not sender.get('binary_sender') or type(size) is not int or not 1 <= size <= FRAME_MAX:
                        return
                    end = min(offset + size, len(buf))
                    pixels = bytes(buf[offset:end])
                    offset = scanned = end
                    if len(pixels) < size:
                        pixels += await reader.readexactly(size - len(pixels))
                    msg['pixels'] = pixels
                await dispatch(writer, msg)
            if offset:
                del buf[:offset]
            scanned = len(buf)
            if len(buf) > MSG_MAX:
                break
    except Exception as e:
        log.info(f"error sid={sid}: {e}")
    finally:
        hb.cancel()
        await disconnect(writer)
        try:
            writer.close()
        except Exception:
            pass
        log.info(f"disconnect sid={sid}")

async def disconnect(writer):
    info = clients.pop(writer, None)
    if info is not None:
        unsubscribe(writer, info)
        video = info.get('video_writer')
        if video is not None:
            video.close()
    _write_status()
    if not info:
        return
    code  = info.get('code')
    lobby = lobbies.get(code) if code else None
    if not lobby:
        return

    role    = info.get('role')
    in_game = lobby.get('is_in_game', False)

    if in_game:
        # Null the slot before yielding so broadcast() can't reach a dead writer
        # and handle_rejoin_match knows the slot is free.
        if role == 'host' and lobby.get('host') is writer:
            lobby['host'] = None
        elif role == 'guest' and lobby.get('guest') is writer:
            lobby['guest'] = None
        await broadcast(lobby, {'action': 'peer_left'}, exclude=writer)
        # Other player already in a grace window → both are gone, close.
        if lobby.get('_grace_role') is not None:
            if lobbies.pop(code, None) is not None:
                log.info(f"lobby {code} closed (both players dropped mid-game)")
            return
        # First drop: hold the lobby and start the reconnect window.
        await start_reconnect_grace(lobby, role)
        return

    await broadcast(lobby, {'action': 'peer_left'}, exclude=writer)
    if role == 'guest':
        if lobby.get('guest') is writer:
            lobby['guest'] = None
    else:
        lobby['host'] = None
    lobby['host_lobby_ready']  = False
    lobby['guest_lobby_ready'] = False

    if not lobby.get('host') and not lobby.get('guest'):
        if lobbies.pop(code, None) is not None:
            log.info(f"lobby {code} closed (empty after {role} left)")
    else:
        log.info(f"lobby {code} {role} left, lobby held")

# entry

async def periodic_cleanup():
    while True:
        await asyncio.sleep(60)
        cleanup_stale()
        _write_status()

async def entitlement_sync_task():
    while True:
        await asyncio.sleep(8)
        for writer, info in list(clients.items()):
            username = info.get('username')
            if not username:
                continue
            current = set(get_user_entitlements(username))
            sent    = info.get('_sent_entitlements', set())
            new_keys = current - sent
            for key in new_keys:
                await send(writer, {'action': 'entitlementGranted', 'key': key})
            if new_keys:
                info['_sent_entitlements'] = sent | new_keys

async def main():
    srv = await asyncio.start_server(handle_client, HOST, PORT)
    log.info(f"listening on {HOST}:{PORT}")
    async with srv:
        asyncio.ensure_future(periodic_cleanup())
        asyncio.ensure_future(entitlement_sync_task())
        await srv.serve_forever()

asyncio.run(main())
