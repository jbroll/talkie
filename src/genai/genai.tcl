# genai.tcl - Critcl OpenVINO GenAI Whisper Tcl package.
#
# In-process WhisperPipeline binding compiled as C++ against the
# openvino.genai headers (~/pkg/openvino.genai-2026.4) and linked to the
# pip-wheel shared libraries. RPATH is baked in (DT_RPATH for transitivity),
# so no LD_LIBRARY_PATH is needed at runtime.
# Batch semantics mirror the sherpa offline recognizers: `process` buffers
# (and resamples) audio, `final-result` decodes the whole utterance.
package require critcl 3.1

set ::genai_venv [lindex [lsort [glob -nocomplain \
    $::env(HOME)/pkg/ov-genai-venv/lib/python*/site-packages]] 0]
if {$::genai_venv eq ""} { error "genai build: ov-genai-venv not found" }
set ::genai_inc /home/john/pkg/openvino.genai-2026.4/src/cpp/include
set ::genai_libdir [file join $::genai_venv openvino_genai]
set ::genai_ovlibs [file join $::genai_venv openvino libs]

critcl::cflags -x c++ -std=c++17 -I$::genai_inc -I[file join $::genai_venv openvino include]
critcl::clibraries -L/home/john/pkg/install/lib -ltclstub
critcl::clibraries -lstdc++
critcl::clibraries -L$::genai_libdir -l:libopenvino_genai.so.2641
critcl::clibraries -L$::genai_ovlibs -l:libopenvino.so.2641
critcl::ldflags -Wl,--disable-new-dtags -Wl,-rpath,$::genai_libdir -Wl,-rpath,$::genai_ovlibs

namespace eval genai {}

critcl::ccode {
#include <tcl.h>
#include <openvino/genai/whisper_pipeline.hpp>
#include <openvino/runtime/properties.hpp>
#include <openvino/genai/automatic_speech_recognition/generation_config.hpp>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <string>
#include <vector>

typedef struct {
    ov::genai::WhisperPipeline *pipe;
    Tcl_Interp *interp;
    Tcl_Obj *cmdname;
    int rate;               /* input sample rate */
    char language[16];
    char task[16];
    float *buf; int buf_len; int buf_cap;
    int closed;
} GenaiCtx;

static void genai_delete(ClientData cd) {
    GenaiCtx *ctx = (GenaiCtx*)cd;
    if (!ctx) return;
    ctx->closed = 1;
    if (ctx->pipe) { delete ctx->pipe; ctx->pipe = NULL; }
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
            try {
                std::vector<float> audio(ctx->buf, ctx->buf + ctx->buf_len);
                /* English-only (.en) models have no language/task tokens:
                 * omitting them is required, passing them aborts generate. */
                bool no_lang = (ctx->language[0] == '\0');
                bool no_task = (ctx->task[0] == '\0');
                ov::genai::WhisperDecodedResults res =
                    (no_lang && no_task) ? ctx->pipe->generate(audio)
                    : no_lang ? ctx->pipe->generate(audio,
                        ov::genai::task(std::string(ctx->task)))
                    : no_task ? ctx->pipe->generate(audio,
                        ov::genai::language(std::string(ctx->language)))
                    : ctx->pipe->generate(audio,
                        ov::genai::language(std::string(ctx->language)),
                        ov::genai::task(std::string(ctx->task)));
                const char *text = (!res.texts.empty()) ? res.texts[0].c_str() : "";
                Tcl_DictObjPut(interp, dict, Tcl_NewStringObj("text", -1),
                               Tcl_NewStringObj(text, -1));
            } catch (const std::exception& e) {
                Tcl_AppendResult(interp, "genai: generate failed: ", e.what(), NULL);
                return TCL_ERROR;
            }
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
    /* NPU needs linux-npu-driver >= 1.39.1 with the compiler .so files next
     * to libze_intel_npu.so (see docs/npu-matrix-2026-11-28.md). */
    const char *path = NULL, *device = "CPU", *language = "en", *task = "transcribe";
    const char *cache_dir = NULL;
    int rate = 16000;
    for (int i = 1; i < objc; i++) {
        const char *opt = Tcl_GetString(objv[i]);
        double d;
        if      (strcmp(opt, "-path") == 0 && i+1 < objc)     path = Tcl_GetString(objv[++i]);
        else if (strcmp(opt, "-device") == 0 && i+1 < objc)   device = Tcl_GetString(objv[++i]);
        else if (strcmp(opt, "-language") == 0 && i+1 < objc) language = Tcl_GetString(objv[++i]);
        else if (strcmp(opt, "-task") == 0 && i+1 < objc)     task = Tcl_GetString(objv[++i]);
        else if (strcmp(opt, "-cache_dir") == 0 && i+1 < objc) cache_dir = Tcl_GetString(objv[++i]);
        else if (strcmp(opt, "-rate") == 0 && i+1 < objc) {
            if (Tcl_GetDoubleFromObj(interp, objv[++i], &d) != TCL_OK) return TCL_ERROR;
            rate = (int)d;
        }
        else { Tcl_AppendResult(interp, "unknown option ", opt, NULL); return TCL_ERROR; }
    }
    if (!path) { Tcl_AppendResult(interp, "missing -path", NULL); return TCL_ERROR; }
    if (rate <= 0) { Tcl_AppendResult(interp, "invalid -rate", NULL); return TCL_ERROR; }
    if (!device || device[0] == '\0') device = "CPU";

    GenaiCtx *ctx = NULL;
    try {
        ctx = (GenaiCtx*)ckalloc(sizeof(GenaiCtx));
        memset(ctx, 0, sizeof(*ctx));
        ctx->interp = interp; ctx->rate = rate; ctx->closed = 0;
        strncpy(ctx->language, language ? language : "en", sizeof(ctx->language) - 1);
        strncpy(ctx->task, task ? task : "transcribe", sizeof(ctx->task) - 1);
        if (cache_dir && cache_dir[0] != '\0') {
            ctx->pipe = new ov::genai::WhisperPipeline(std::string(path), std::string(device),
                                                       ov::cache_dir(std::string(cache_dir)));
        } else {
            ctx->pipe = new ov::genai::WhisperPipeline(std::string(path), std::string(device));
        }
    
    } catch (const std::exception& e) {
        if (ctx) {
            if (ctx->pipe) { delete ctx->pipe; }
            ckfree((char*)ctx);
        }
        Tcl_AppendResult(interp, "genai: pipeline_create failed for ", path ? path : "", ": ", e.what(), NULL);
        return TCL_ERROR;
    }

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
