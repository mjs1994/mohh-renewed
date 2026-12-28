extends Reference
static func client_only(platform=""):
	if platform=="": platform=OS.get_name()
	return platform in ["Vita","PSVita","Switch"]
static func browser_actions(platform=""):
	return [0,2,3,4] if client_only(platform) else [0,1,2,3,4]
