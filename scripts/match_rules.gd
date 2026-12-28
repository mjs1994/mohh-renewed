extends Reference
const DEFAULTS={"dm":[30,600,5],"tdm":[50,600,5],"infiltration":[3,720,5],"demolition":[25,150,5],"hold_the_line":[200,480,5],"battlelines":[200,600,5],"domination":[500,600,5],"campaign":[2,0,1]} # campaign: the difficulty 1 to 3, no clock
static func defaults(id):
	var values=DEFAULTS.get(id,DEFAULTS.dm)
	return {"score_limit":values[0],"time_limit":values[1],"round_limit":values[2]}
static func sanitize(id,data):
	var result=defaults(id)
	if not data is Dictionary: return result
	for key in result:
		var value=data.get(key,result[key])
		if not typeof(value) in [TYPE_INT,TYPE_REAL] or is_nan(float(value)) or is_inf(float(value)): continue
		result[key]=int(clamp(int(value),0 if key=="time_limit" else 1,3600 if key=="time_limit" else (15 if key=="round_limit" else 10000)))
	if id=="campaign": result={"score_limit":int(clamp(result.score_limit,1,3)),"time_limit":result.time_limit,"round_limit":1}
	return result
static func apply(mode,data,reset_clock=true):
	var rules=sanitize(mode.mode_id,data)
	mode.score_limit=rules.score_limit
	mode.time_limit=float(rules.time_limit)
	mode.round_limit=rules.round_limit
	if mode.mode_id=="hold_the_line": mode.target_hold_time=float(rules.score_limit)
	if reset_clock: mode.time_remaining=mode.time_limit
