extends Reference
# Scale the root render target, retaining the existing logical canvas and
# native screen rectangle. UI is deliberately pixelated along with the world.
var percent = 100
var target_pixels = Vector2.ZERO
func apply(viewport, value):
	var minimum=33 if OS.get_name() in ["Vita","PSVita"] else 25
	percent = int(clamp(value,minimum,100))
	var native_size = OS.window_size
	if native_size.x<1 or native_size.y<1: return
	target_pixels = Vector2(max(1,round(native_size.x*percent/100.0)),max(1,round(native_size.y*percent/100.0)))
	if viewport.size != target_pixels: viewport.size = target_pixels
