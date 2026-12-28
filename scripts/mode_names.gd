extends Reference
# Short names of the game modes for the lists of games, ours and the PSP's.
const SHORT = {"dm": "DM", "tdm": "TDM", "infiltration": "CTF", "demolition": "DEM", "hold_the_line": "HTL", "battlelines": "BTL", "domination": "DOM", "campaign": "COOP"}
static func short(id): return SHORT.get(str(id), str(id).to_upper().left(4))
