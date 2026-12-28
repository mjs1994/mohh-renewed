"""Native Vita patch: no screen-sized buffers that the game never uses, and a free-memory readout.

Godot's GLES2 renderer gives every 3D viewport a copy of the screen (for shaders that read it) and two chains of smaller
copies (glow, depth of field), even when its usage is "3D Without Effects", which is what mobile platforms and so the Vita ask for.
The game uses none of them. At 75% resolution all buffers together took about 5.5 MB of graphics memory; at 100% without the
unused ones it is about 4.2 MB (colour and depth). "3D Without Effects" now means that. Other usages are unchanged.

VisualServer.get_render_info(101 / 102 / 103) returns the free main / video / contiguous memory in bytes (0 on other engines).

Applied by tools/build_vita_enet_runtime.py after the drawing time patch; idempotent.
"""
MARKER = 'MOHH_LEAN_TARGETS'
TAG = 'mohh_lean_targets_v1'


def _edit(path, pairs):
    text = path.read_text(encoding='utf-8')
    if MARKER in text:
        return
    for old, new in pairs:
        if text.count(old) != 1:
            raise ValueError('Unexpected engine source for lean targets patch (found %d): %r' % (text.count(old), old[:80]))
        text = text.replace(old, new, 1)
    path.write_text(text, encoding='utf-8', newline='\n')


def apply(source):
    _edit(source / 'drivers/gles2/rasterizer_storage_gles2.cpp', [
        ('void RasterizerStorageGLES2::_render_target_allocate(RenderTarget *rt) {\n',
         '// ' + MARKER + ': see tools/vita_lean_targets.py\n'
         'extern const char mohh_lean_targets_tag[];\n'
         'const char mohh_lean_targets_tag[] = "' + TAG + '";\n\n'
         'void RasterizerStorageGLES2::_render_target_allocate(RenderTarget *rt) {\n'),
        ('\tif (!(rt->flags[RasterizerStorage::RENDER_TARGET_NO_SAMPLING])) {\n',
         '\tconst bool mohh_lean = rt->flags[RasterizerStorage::RENDER_TARGET_NO_3D_EFFECTS] && !rt->flags[RasterizerStorage::RENDER_TARGET_NO_3D];\n'
         '\tif (!mohh_lean && !(rt->flags[RasterizerStorage::RENDER_TARGET_NO_SAMPLING])) {\n'),
        ('\tif (!rt->flags[RasterizerStorage::RENDER_TARGET_NO_3D] && rt->width >= 2 && rt->height >= 2) {\n',
         '\tif (!mohh_lean && !rt->flags[RasterizerStorage::RENDER_TARGET_NO_3D] && rt->width >= 2 && rt->height >= 2) {\n'),
    ])
    path = source / 'servers/visual/visual_server_raster.cpp'
    if 'mohh_last_draw_usec' not in path.read_text(encoding='utf-8'):
        return # a PC test engine without the drawing time patch: only the buffers matter there
    _edit(path, [
        ('uint64_t VisualServerRaster::get_render_info(RenderInfo p_info) {\n',
         '#ifdef VITA_ENABLED\n#include <psp2/kernel/sysmem.h>\n#endif\n\n'
         '// ' + MARKER + '\n'
         'static uint64_t mohh_free_memory(int p_kind) {\n'
         '#ifdef VITA_ENABLED\n'
         '\tSceKernelFreeMemorySizeInfo info;\n'
         '\tinfo.size = sizeof(info);\n'
         '\tif (sceKernelGetFreeMemorySize(&info) < 0) return 0;\n'
         '\treturn (uint32_t)(p_kind == 0 ? info.size_user : (p_kind == 1 ? info.size_cdram : info.size_phycont));\n'
         '#else\n\treturn 0;\n#endif\n}\n\n'
         'uint64_t VisualServerRaster::get_render_info(RenderInfo p_info) {\n'
         '\tif ((int)p_info >= 101 && (int)p_info <= 103) return mohh_free_memory((int)p_info - 101);\n'),
    ])
