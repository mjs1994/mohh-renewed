extends Reference

const KEYS=["matches","wins","losses","draws","kills","deaths","damage","headshots","score"]
var path="user://personal_stats.json"
var data={}

static func new_id():
	var random=RandomNumberGenerator.new()
	random.randomize()
	return "%08x%08x%08x%08x" % [random.randi(),random.randi(),random.randi(),random.randi()]

func _init(save_path="user://personal_stats.json"):
	path=save_path
	for candidate in [path,path+".bak"]:
		var file=File.new()
		if file.open(candidate,File.READ)!=OK: continue
		var previous_errors=Engine.print_error_messages
		Engine.print_error_messages=false
		var parsed=JSON.parse(file.get_as_text())
		Engine.print_error_messages=previous_errors
		file.close()
		if parsed.error==OK and parsed.result is Dictionary and parsed.result.get("schema",0)==1 and parsed.result.get("totals") is Dictionary and parsed.result.get("completed") is Array and str(parsed.result.get("profile_id","")).length()==32:
			data=parsed.result
			if candidate!=path: Directory.new().remove(path)
			break
	if data.empty(): data={"schema":1,"profile_id":new_id(),"totals":{},"completed":[]}
	for key in KEYS:
		var value=data.totals.get(key,0)
		if not typeof(value) in [TYPE_INT,TYPE_REAL]: value=0
		data.totals[key]=max(0,int(value)) if key!="score" else int(value)
	save()

func save():
	var dir=Directory.new()
	dir.make_dir_recursive(path.get_base_dir())
	var file=File.new()
	if file.open(path+".tmp",File.WRITE)!=OK: return false
	file.store_string(JSON.print(data,"  "))
	file.close()
	if dir.file_exists(path):
		if dir.file_exists(path+".bak"): dir.remove(path+".bak")
		if dir.rename(path,path+".bak")!=OK: return false
	if dir.rename(path+".tmp",path)!=OK:
		dir.rename(path+".bak",path)
		return false
	return true

func record(match_id,mode,row):
	if match_id=="" or match_id in data.completed: return false
	var previous=data.duplicate(true)
	data.completed.append(match_id)
	while data.completed.size()>1024: data.completed.pop_front()
	data.totals.matches+=1
	var won=str(row.get("team",""))==str(mode.winner) if mode.team_based else str(row.get("name",""))==str(mode.winner)
	data.totals["draws" if mode.winner=="Draw" else ("wins" if won else "losses")]+=1
	for key in ["kills","deaths","damage","headshots","score"]:
		var value=row.get(key,0)
		if not typeof(value) in [TYPE_INT,TYPE_REAL] or is_nan(float(value)) or is_inf(float(value)): value=0
		data.totals[key]+=int(clamp(value,-1000000000 if key=="score" else 0,1000000000))
	if not save():
		data=previous
		return false
	return true
