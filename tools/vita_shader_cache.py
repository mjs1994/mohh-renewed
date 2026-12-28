"""Native Vita patch: cache compiled GLES2 shader programs on the memory card.

The Vita's PowerVR driver compiles GLSL on the device; one shader variant can take seconds (a single
draw call stalled 15.5 s in a real match) and the 5 minute skirmish also spent ~40 s at startup
mostly in compiles. This patches drivers/gles2/shader_gles2.cpp so that, when the driver exposes
GL_OES_get_program_binary with at least one binary format, every successfully linked program is saved
to user://shader_cache/<md5>.bin and later runs load it with glProgramBinaryOES instead of compiling.

Safety: the whole path is guarded (extension + format count), keyed by md5 of the complete shader source
and the driver's GL_VERSION/GL_RENDERER, every load is verified with GL_LINK_STATUS (a bad file is deleted
and the normal compile runs), and nothing changes when the driver lacks support. Hits, misses, failures and
the extension list are appended to user://shader_cache_stats.txt (cold events only, no per-frame writes).

Applied by tools/build_vita_enet_runtime.py after vita_shader_diagnostics.apply(); idempotent.
"""

MARKER = '// VITA_SHADER_CACHE'

HELPERS = r'''
#ifdef VITA_ENABLED
// VITA_SHADER_CACHE helpers
#include "core/os/dir_access.h"
#include "core/os/os.h"
extern "C" {
void glGetProgramBinaryOES(GLuint program, GLsizei bufSize, GLsizei *length, GLenum *binaryFormat, GLvoid *binary);
void glProgramBinaryOES(GLuint program, GLenum binaryFormat, const GLvoid *binary, GLint length);
}
#ifndef GL_PROGRAM_BINARY_LENGTH_OES
#define GL_PROGRAM_BINARY_LENGTH_OES 0x8741
#endif
#ifndef GL_NUM_PROGRAM_BINARY_FORMATS_OES
#define GL_NUM_PROGRAM_BINARY_FORMATS_OES 0x87FE
#endif

static bool vita_cache_checked = false;
static bool vita_cache_enabled = false;
static String vita_cache_stamp;

static void vita_cache_log(const String &p_line) {
	FileAccess *file = FileAccess::open("user://shader_cache_stats.txt", FileAccess::READ_WRITE);
	if (!file) file = FileAccess::open("user://shader_cache_stats.txt", FileAccess::WRITE);
	if (!file) return;
	file->seek_end();
	file->store_line(p_line);
	file->close();
	memdelete(file);
}

static bool vita_program_cache_ready() {
	if (vita_cache_checked) return vita_cache_enabled;
	vita_cache_checked = true;
	const char *extensions_c = (const char *)glGetString(GL_EXTENSIONS);
	String extensions = extensions_c ? String::utf8(extensions_c) : String();
	GLint formats = 0;
	glGetIntegerv(GL_NUM_PROGRAM_BINARY_FORMATS_OES, &formats);
	const char *version_c = (const char *)glGetString(GL_VERSION);
	const char *renderer_c = (const char *)glGetString(GL_RENDERER);
	vita_cache_stamp = String("VITA_SHADER_CACHE_V1|") + (version_c ? String::utf8(version_c) : String()) + "|" + (renderer_c ? String::utf8(renderer_c) : String());
	vita_cache_enabled = extensions.find("GL_OES_get_program_binary") != -1 && formats > 0;
	vita_cache_log(String("VITA_SHADER_CACHE init enabled=") + (vita_cache_enabled ? "yes" : "no") + " binary_formats=" + itos(formats) + " stamp=" + vita_cache_stamp);
	vita_cache_log(String("EXTENSIONS ") + extensions);
	if (vita_cache_enabled) {
		DirAccess *dir = DirAccess::create(DirAccess::ACCESS_USERDATA);
		if (dir) {
			dir->make_dir_recursive("user://shader_cache");
			memdelete(dir);
		}
	}
	return vita_cache_enabled;
}

static bool vita_program_load(GLuint p_program, const String &p_key) {
	String path = "user://shader_cache/" + p_key + ".bin";
	FileAccess *file = FileAccess::open(path, FileAccess::READ);
	if (!file) return false;
	uint32_t format = file->get_32();
	uint32_t length = file->get_32();
	if (length == 0 || length > 16 * 1024 * 1024 || file->get_len() != (uint64_t)length + 8) {
		file->close();
		memdelete(file);
		return false;
	}
	Vector<uint8_t> data;
	data.resize(length);
	file->get_buffer(data.ptrw(), length);
	file->close();
	memdelete(file);
	uint64_t start = OS::get_singleton()->get_ticks_msec();
	glProgramBinaryOES(p_program, (GLenum)format, data.ptr(), (GLint)length);
	GLint status = 0;
	glGetProgramiv(p_program, GL_LINK_STATUS, &status);
	uint64_t elapsed = OS::get_singleton()->get_ticks_msec() - start;
	if (status != GL_TRUE) {
		vita_cache_log("FAIL load " + p_key + " bytes=" + itos(length) + " ms=" + itos(elapsed));
		DirAccess *dir = DirAccess::create(DirAccess::ACCESS_USERDATA);
		if (dir) {
			dir->remove(path);
			memdelete(dir);
		}
		return false;
	}
	vita_cache_log("HIT " + p_key + " bytes=" + itos(length) + " ms=" + itos(elapsed));
	return true;
}

static void vita_program_store(GLuint p_program, const String &p_key, uint64_t p_compile_ms) {
	GLint length = 0;
	glGetProgramiv(p_program, GL_PROGRAM_BINARY_LENGTH_OES, &length);
	if (length <= 0 || length > 16 * 1024 * 1024) {
		vita_cache_log("SKIP store " + p_key + " binary_length=" + itos(length));
		return;
	}
	Vector<uint8_t> data;
	data.resize(length);
	GLsizei written = 0;
	GLenum format = 0;
	glGetProgramBinaryOES(p_program, length, &written, &format, data.ptrw());
	if (written <= 0) {
		vita_cache_log("SKIP store " + p_key + " written=" + itos(written));
		return;
	}
	FileAccess *file = FileAccess::open("user://shader_cache/" + p_key + ".bin", FileAccess::WRITE);
	if (!file) return;
	file->store_32((uint32_t)format);
	file->store_32((uint32_t)written);
	file->store_buffer(data.ptr(), written);
	file->close();
	memdelete(file);
	vita_cache_log("MISS " + p_key + " compile_ms=" + itos(p_compile_ms) + " bytes=" + itos(written) + " format=" + itos((int)format));
}
#endif
'''

KEY_AND_LOAD = r'''	// vertex shader

#ifdef VITA_ENABLED
	// VITA_SHADER_CACHE: key = md5(driver stamp + every piece of shader source this program is built from).
	String vita_cache_key;
	bool vita_cache_hit = false;
	uint64_t vita_compile_start = OS::get_singleton()->get_ticks_msec();
	if (vita_program_cache_ready()) {
		String vita_source;
		for (int i = 0; i < strings.size(); i++) vita_source += String::utf8(strings[i]);
		vita_source += String::utf8(vertex_code0.get_data()) + String::utf8(vertex_code1.get_data()) + String::utf8(vertex_code2.get_data());
		vita_source += String::utf8(fragment_code0.get_data()) + String::utf8(fragment_code1.get_data()) + String::utf8(fragment_code2.get_data()) + String::utf8(fragment_code3.get_data());
		if (cc) {
			vita_source += cc->vertex_globals + cc->vertex + cc->fragment_globals + cc->light + cc->fragment;
		}
		vita_cache_key = (vita_cache_stamp + vita_source).md5_text();
		vita_cache_hit = vita_program_load(v.id, vita_cache_key);
	}
	if (!vita_cache_hit) {
#endif

	int string_base_size = strings.size();'''

STORE_AND_CLOSE = r'''#ifdef VITA_ENABLED
		if (vita_cache_key.length() > 0) vita_program_store(v.id, vita_cache_key, OS::get_singleton()->get_ticks_msec() - vita_compile_start);
	} // !vita_cache_hit
#endif

	// get uniform locations'''


def apply(source):
    path = source / 'drivers/gles2/shader_gles2.cpp'
    text = path.read_text()
    if MARKER in text:
        return
    anchor = '// #define DEBUG_OPENGL'
    if text.count(anchor) != 1:
        raise ValueError('Unexpected shader_gles2.cpp layout (DEBUG_OPENGL anchor)')
    text = text.replace(anchor, MARKER + '\n' + HELPERS + '\n' + anchor, 1)
    old_open = '\t// vertex shader\n\n\tint string_base_size = strings.size();'
    if text.count(old_open) != 1:
        raise ValueError('Unexpected shader_gles2.cpp layout (vertex shader anchor)')
    text = text.replace(old_open, KEY_AND_LOAD, 1)
    old_close = '\t// get uniform locations'
    if text.count(old_close) != 1:
        raise ValueError('Unexpected shader_gles2.cpp layout (uniform locations anchor)')
    text = text.replace(old_close, STORE_AND_CLOSE, 1)
    path.write_text(text)
