extends SceneTree
func _init():
	var license_file=File.new()
	license_file.open("res://builds/server/LICENSE-GODOT.txt",File.WRITE)
	license_file.store_string(Engine.get_license_text())
	license_file.close()
	license_file.open("res://builds/server/runtime-licenses.json",File.WRITE)
	license_file.store_string(JSON.print({"licenses":Engine.get_license_info(),"copyright":Engine.get_copyright_info()},"  "))
	license_file.close()
	var file=File.new()
	if file.open("res://logs/server_pack_inputs.json",File.READ)!=OK:
		quit(2)
		return
	var parsed=JSON.parse(file.get_as_text())
	file.close()
	if parsed.error!=OK:
		quit(2)
		return
	var packer=PCKPacker.new()
	if packer.pck_start("res://builds/server/heroes-server.pck")!=OK:
		quit(2)
		return
	for path in parsed.result:
		if packer.add_file("res://"+path,"res://"+path)!=OK:
			printerr("SERVER_PACK_INPUT_FAILED "+path)
			quit(2)
			return
	var result=packer.flush()
	print("SERVER_PACK_RESULT files=",parsed.result.size()," result=",result)
	quit(0 if result==OK else 2)
