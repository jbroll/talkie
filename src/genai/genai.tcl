# genai.tcl - Critcl OpenVINO GenAI Whisper Tcl package.
#
# In-process WhisperPipeline binding loaded at runtime with dlopen, so no
# OpenVINO headers or link-time dependencies are needed to build Talkie.
# Batch semantics mirror the sherpa offline recognizers: `process` buffers
# (and resamples) audio, `final-result` decodes the whole utterance.
package require critcl 3.1

critcl::clibraries -ldl
critcl::clibraries -L/home/john/pkg/install/lib -ltclstub

namespace eval genai {}

critcl::ccode {
#include <tcl.h>
#include <dlfcn.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>

/* C API status: OK == 0. Opaque GenAI types stay behind void*. */
typedef int ov_status_e;

typedef ov_status_e (*genai_create_t)(const char*, const char*, size_t, void**, ...);
typedef void (*genai_free_t)(void*);
typedef ov_status_e (*genai_generate_t)(void*, const float*, size_t, const void*, void**);
typedef ov_status_e (*genai_get_text_at_t)(const void*, size_t, char*, size_t*);
typedef ov_status_e (*genai_cfg_create_t)(void**);
typedef ov_status_e (*genai_cfg_set_str_t)(void*, const char*);
typedef ov_status_e (*genai_pipeline_set_cfg_t)(void*, void*);

static struct {
    void *core_handle;
    void *handle;
    genai_create_t pipeline_create;
    genai_free_t pipeline_free;
    genai_generate_t generate;
    genai_get_text_at_t get_text_at;
    genai_free_t results_free;
    genai_cfg_create_t cfg_create;
    genai_cfg_set_str_t cfg_set_language;
    genai_cfg_set_str_t cfg_set_task;
    genai_pipeline_set_cfg_t pipeline_set_cfg;
    genai_free_t cfg_free;
    int loaded;
} G;

static int genai_sym(void *h, const char *name, void **out, char *err, size_t errn) {
    dlerror();
    *out = dlsym(h, name);
    const char *e = dlerror();
    if (!*out || e) { snprintf(err, errn, "genai: dlsym %s failed: %s", name, e ? e : "null"); return -1; }
    return 0;
}

/* Load core (GLOBAL, so its symbols satisfy the GenAI lib) then GenAI. */
static int genai_ensure(const char *libpath, char *err, size_t errn) {
    if (G.loaded) return 0;

    /* Core lives next to the GenAI lib: <genai_dir>/../openvino/libs/. */
    char corepath[4096] = "";
    const char *slash = strrchr(libpath, '/');
    if (slash) {
        size_t n = (size_t)(slash - libpath);
        if (n + 64 < sizeof(corepath)) {
            memcpy(corepath, libpath, n); corepath[n] = '\0';
            strcat(corepath, "/../openvino/libs/libopenvino.so.2641");
        }
    }
    dlerror();
    G.core_handle = corepath[0] ? dlopen(corepath, RTLD_NOW|RTLD_GLOBAL) : NULL;
    if (!G.core_handle) G.core_handle = dlopen("libopenvino.so.2641", RTLD_NOW|RTLD_GLOBAL);
    if (!G.core_handle) G.core_handle = dlopen("libopenvino.so", RTLD_NOW|RTLD_GLOBAL);
    if (!G.core_handle) {
        snprintf(err, errn, "genai: cannot load OpenVINO core (tried %s): %s",
                 corepath[0] ? corepath : "libopenvino.so", dlerror());
        return -1;
    }

    dlerror();
    G.handle = dlopen(libpath, RTLD_NOW);
    if (!G.handle) { snprintf(err, errn, "genai: dlopen %s: %s", libpath, dlerror()); return -1; }

#define GENAI_SYM(field, sym) \
    if (genai_sym(G.handle, sym, (void**)&G.field, err, errn) != 0) return -1;
    GENAI_SYM(pipeline_create, "ov_genai_whisper_pipeline_create")
    GENAI_SYM(pipeline_free, "ov_genai_whisper_pipeline_free")
    GENAI_SYM(generate, "ov_genai_whisper_pipeline_generate")
    GENAI_SYM(get_text_at, "ov_genai_whisper_decoded_results_get_text_at")
    GENAI_SYM(results_free, "ov_genai_whisper_decoded_results_free")
    GENAI_SYM(cfg_create, "ov_genai_whisper_generation_config_create")
    GENAI_SYM(cfg_set_language, "ov_genai_whisper_generation_config_set_language")
    GENAI_SYM(cfg_set_task, "ov_genai_whisper_generation_config_set_task")
    GENAI_SYM(pipeline_set_cfg, "ov_genai_whisper_pipeline_set_generation_config")
    GENAI_SYM(cfg_free, "ov_genai_whisper_generation_config_free")
#undef GENAI_SYM

    G.loaded = 1;
    return 0;
}

typedef struct {
    void *pipeline;
    Tcl_Interp *interp;
    Tcl_Obj *cmdname;
    int rate;               /* input sample rate */
    float *buf; int buf_len; int buf_cap;
    int closed;
} GenaiCtx;

static void genai_delete(ClientData cd) {
    GenaiCtx *ctx = (GenaiCtx*)cd;
    if (!ctx) return;
    ctx->closed = 1;
    if (ctx->pipeline) { G.pipeline_free(ctx->pipeline); ctx->pipeline = NULL; }
    if (ctx->buf) { ckfree((char*)ctx->buf); ctx->buf = NULL; }
    if (ctx->cmdname) { Tcl_DecrRefCount(ctx->cmdname); ctx->cmdname = NULL; }
    ckfree((char*)ctx);
}

/* Linear resample of int16 mono to 16kHz float in [-1,1], appended to ctx. */
static void genai_append(GenaiCtx *ctx, const short *pcm, int n) {
    if (n <= 0) return;
    int out_n = (ctx->rate == 16000) ? n : (int)((double)n * 16000.0 / ctx->rate);
    if (out_n <= 0) return;
    if (ctx->buf_len + out_n > ctx->buf_cap) {
        int newcap = (ctx->buf_len + out_n) * 2;
        ctx->buf = (float*)ckrealloc((char*)ctx->buf, newcap * sizeof(float));
        ctx->buf_cap = newcap;
    }
    if (ctx->rate == 16000) {
        for (int i = 0; i < n; i++) ctx->buf[ctx->buf_len + i] = pcm[i] / 32768.0f;
        ctx->buf_len += n;
        return;
    }
    for (int i = 0; i < out_n; i++) {
        double pos = (double)i * ctx->rate / 16000.0;
        int j = (int)pos;
        double frac = pos - j;
        if (j >= n - 1) { ctx->buf[ctx->buf_len + i] = pcm[n-1] / 32768.0f; continue; }
        ctx->buf[ctx->buf_len + i] = (float)((pcm[j] * (1.0 - frac) + pcm[j+1] * frac) / 32768.0);
    }
    ctx->buf_len += out_n;
}

static int GenaiRecObjCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) {
    GenaiCtx *ctx = (GenaiCtx*)cd;
    if (!ctx || ctx->closed) { Tcl_AppendResult(interp, "recognizer closed", NULL); return TCL_ERROR; }
    if (objc < 2) { Tcl_WrongNumArgs(interp, 1, objv, "subcommand ?args?"); return TCL_ERROR; }
    const char *sub = Tcl_GetString(objv[1]);

    if (strcmp(sub, "process") == 0) {
        if (objc != 3) { Tcl_WrongNumArgs(interp, 2, objv, "audio_data"); return TCL_ERROR; }
        Tcl_Size length;
        unsigned char *data = Tcl_GetByteArrayFromObj(objv[2], &length);
        if (data && length >= 2) genai_append(ctx, (const short*)data, (int)(length / 2));
        Tcl_Obj *dict = Tcl_NewDictObj();
        Tcl_DictObjPut(interp, dict, Tcl_NewStringObj("partial", -1), Tcl_NewStringObj("", -1));
        Tcl_DictObjPut(interp, dict, Tcl_NewStringObj("endpoint", -1), Tcl_NewIntObj(0));
        Tcl_SetObjResult(interp, dict);
        return TCL_OK;

    } else if (strcmp(sub, "final-result") == 0) {
        Tcl_Obj *dict = Tcl_NewDictObj();
        if (ctx->buf_len > 0) {
            void *results = NULL;
            char errbuf[512];
            if (G.generate(ctx->pipeline, ctx->buf, (size_t)ctx->buf_len, NULL, &results) != 0 || !results) {
                snprintf(errbuf, sizeof(errbuf), "genai: generate failed on %d frames", ctx->buf_len);
                Tcl_AppendResult(interp, errbuf, NULL);
                return TCL_ERROR;
            }
            size_t sz = 0;
            char *text = NULL;
            if (G.get_text_at(results, 0, NULL, &sz) == 0 && sz > 1) {
                text = (char*)ckalloc(sz);
                size_t raw = sz;
                if (G.get_text_at(results, 0, text, &raw) != 0) { ckfree(text); text = NULL; }
            }
            G.results_free(results);
            Tcl_DictObjPut(interp, dict, Tcl_NewStringObj("text", -1),
                           text ? Tcl_NewStringObj(text, (int)(sz > 0 ? sz - 1 : 0)) : Tcl_NewStringObj("", -1));
            if (text) ckfree(text);
        } else {
            Tcl_DictObjPut(interp, dict, Tcl_NewStringObj("text", -1), Tcl_NewStringObj("", -1));
        }
        ctx->buf_len = 0;
        Tcl_SetObjResult(interp, dict);
        return TCL_OK;

    } else if (strcmp(sub, "reset") == 0) {
        ctx->buf_len = 0;
        Tcl_SetObjResult(interp, Tcl_NewStringObj("ok", -1));
        return TCL_OK;
    } else if (strcmp(sub, "close") == 0) {
        Tcl_DeleteCommand(interp, Tcl_GetString(objv[0]));
        Tcl_SetObjResult(interp, Tcl_NewStringObj("ok", -1));
        return TCL_OK;
    }
    Tcl_AppendResult(interp, "unknown subcommand \"", sub, "\"", NULL);
    return TCL_ERROR;
}

static int GenaiCreateRecognizerCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) {
    (void)cd;
    const char *path = NULL, *device = "CPU", *lib = NULL, *language = "en", *task = "transcribe";
    int rate = 16000;
    for (int i = 1; i < objc; i++) {
        const char *opt = Tcl_GetString(objv[i]);
        double d;
        if      (strcmp(opt, "-path") == 0 && i+1 < objc)     path = Tcl_GetString(objv[++i]);
        else if (strcmp(opt, "-device") == 0 && i+1 < objc)   device = Tcl_GetString(objv[++i]);
        else if (strcmp(opt, "-lib") == 0 && i+1 < objc)      lib = Tcl_GetString(objv[++i]);
        else if (strcmp(opt, "-language") == 0 && i+1 < objc) language = Tcl_GetString(objv[++i]);
        else if (strcmp(opt, "-task") == 0 && i+1 < objc)     task = Tcl_GetString(objv[++i]);
        else if (strcmp(opt, "-rate") == 0 && i+1 < objc) {
            if (Tcl_GetDoubleFromObj(interp, objv[++i], &d) != TCL_OK) return TCL_ERROR;
            rate = (int)d;
        }
        else { Tcl_AppendResult(interp, "unknown option ", opt, NULL); return TCL_ERROR; }
    }
    if (!path) { Tcl_AppendResult(interp, "missing -path", NULL); return TCL_ERROR; }
    if (!lib) { Tcl_AppendResult(interp, "missing -lib", NULL); return TCL_ERROR; }
    if (rate <= 0) { Tcl_AppendResult(interp, "invalid -rate", NULL); return TCL_ERROR; }

    char err[1024];
    if (genai_ensure(lib, err, sizeof(err)) != 0) { Tcl_AppendResult(interp, err, NULL); return TCL_ERROR; }

    void *pipeline = NULL;
    if (G.pipeline_create(path, device, 0, &pipeline) != 0 || !pipeline) {
        Tcl_AppendResult(interp, "genai: pipeline_create failed for ", path, NULL);
        return TCL_ERROR;
    }

    /* Bake English transcription into the pipeline; generate with NULL config. */
    void *cfg = NULL;
    if (G.cfg_create(&cfg) != 0 || !cfg
            || G.cfg_set_language(cfg, language) != 0
            || G.cfg_set_task(cfg, task) != 0
            || G.pipeline_set_cfg(pipeline, cfg) != 0) {
        G.pipeline_free(pipeline);
        Tcl_AppendResult(interp, "genai: generation config setup failed", NULL);
        return TCL_ERROR;
    }
    G.cfg_free(cfg);

    GenaiCtx *ctx = (GenaiCtx*)ckalloc(sizeof(GenaiCtx));
    memset(ctx, 0, sizeof(*ctx));
    ctx->pipeline = pipeline; ctx->interp = interp; ctx->rate = rate; ctx->closed = 0;

    static int counter = 0;
    char namebuf[64];
    sprintf(namebuf, "genai_whisper%d", ++counter);
    Tcl_Obj *nameObj = Tcl_NewStringObj(namebuf, -1);
    Tcl_IncrRefCount(nameObj);
    ctx->cmdname = nameObj;
    Tcl_CreateObjCommand(interp, namebuf, GenaiRecObjCmd, (ClientData)ctx, genai_delete);
    Tcl_SetObjResult(interp, nameObj);
    return TCL_OK;
}
}

critcl::cinit {
    Tcl_CreateObjCommand(interp, "genai::create_whisper_recognizer", GenaiCreateRecognizerCmd, NULL, NULL);
} ""


# Runtime Tcl procs (bundled; plain procs in this build script would run at build time only).
critcl::tsources genai_procs.tcl

package provide genai 1.0
