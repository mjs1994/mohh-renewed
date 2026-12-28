extends Reference

# Engine.editor_hint is false while playing a scene from the editor. The editor
# runtime feature permits those runs; exported/debug templates never receive it.
# Packaged is also explicit so desktop pack validation/server editor runtimes
# cannot expose tools when running an exported PCK.
static func enabled():
	return OS.has_feature("editor") and not OS.has_feature("packaged") and not OS.get_cmdline_args().has("--main-pack")
