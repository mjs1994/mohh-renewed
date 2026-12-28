extends Reference
const ACTIVE = Color(0.96,0.95,0.92)
const INACTIVE = Color(0.85,0.85,0.80,0.75)
const DISABLED = Color(0.42,0.45,0.46)
const BUTTON_INACTIVE = Color(0.30,0.30,0.28)
static func text(_selected,enabled=true):
	return Color.white if enabled else DISABLED
static func button_text(selected): return ACTIVE if selected else BUTTON_INACTIVE
