extends Reference

# Centre the drawn glyph rectangles rather than the font's line box/baseline.
static func bounds(font,value):
	if not font is BitmapFont:
		return Rect2(Vector2(0,-font.get_ascent()),Vector2(font.get_string_size(value).x,font.get_height()))
	var result = Rect2()
	var found = false
	var advance = 0.0
	for i in range(value.length()):
		var code = value.ord_at(i)
		var next = value.ord_at(i+1) if i+1 < value.length() else 0
		var size = font.get_char_tx_size(code)
		if size.x > 0 and size.y > 0:
			var box = Rect2(Vector2(advance,0)+font.get_char_tx_offset(code),size)
			result = result.merge(box) if found else box
			found = true
		advance += font.get_char_size(code,next).x
	return result

static func offset(font,value):
	var box = bounds(font,value)
	return -box.position-box.size*0.5
