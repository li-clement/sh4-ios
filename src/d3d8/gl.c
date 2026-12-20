#define GL_LOADER_IMPL
#include "gl.h"
#include "../runtime/rt.h"

#define GL_DEFINE(type, name) type p_##name;
GL_FUNCS(GL_DEFINE)

void gl_load(void) {
#define GL_LOAD_FN(type, name) \
    do { \
        p_##name = (type)SDL_GL_GetProcAddress(#name); \
        if (!p_##name && strcmp(#name, "glClipControl") != 0 && strcmp(#name, "glDrawElementsBaseVertex") != 0) \
            rt_fatal("missing GL function " #name); \
    } while (0);
    GL_FUNCS(GL_LOAD_FN)
#ifdef SH4_GLES3
    if (!p_glClipControl)
        p_glClipControl = (PFNGLCLIPCONTROLPROC)SDL_GL_GetProcAddress("glClipControlEXT");
    if (!p_glDrawElementsBaseVertex)
        p_glDrawElementsBaseVertex = (PFNGLDRAWELEMENTSBASEVERTEXPROC)SDL_GL_GetProcAddress("glDrawElementsBaseVertexEXT");
    if (!p_glDrawElementsBaseVertex)
        p_glDrawElementsBaseVertex = (PFNGLDRAWELEMENTSBASEVERTEXPROC)SDL_GL_GetProcAddress("glDrawElementsBaseVertexOES");
#endif
}
