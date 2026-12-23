# vosk.tcl - Critcl Vosk speech recognition bindings.
package require critcl 3.1

set common [file join [file dirname [file dirname [file normalize [info script]]]] common]
source [file join $common native.tcl]
critcl::cflags -x c++ -std=c++17 -I$common
native_library vosk $::env(HOME)/.local/include $::env(HOME)/.local/lib
critcl::clibraries -lvosk -lm -lstdc++
critcl::clibraries -L[dict getdef [array get ::env] TALKIE_TCL_LIB /home/john/pkg/install/lib] -ltclstub

namespace eval vosk {}

critcl::ccode {
#include <tcl.h>
#include <vosk_api.h>
#include <stdio.h>
#include <stdlib.h>
#include <algorithm>
#include <memory>
#include <stdexcept>
#include "recognizer.h"

/* Returns the start of the value of the first "key" in json, or NULL. */
static const char *json_value(const char *json, const char *key) {
    std::string quoted = std::string("\"") + key + "\"";
    while ((json = strstr(json, quoted.c_str()))) {
        json += quoted.size();
        const char *p = json + strspn(json, " \t\r\n");
        if (*p == ':') return p + 1 + strspn(p + 1, " \t\r\n");  /* else a string value equal to key */
    }
    return NULL;
}

static std::string json_string(const char *json, const char *key) {
    std::string out;
    const char *p = json_value(json, key);
    if (!p || *p++ != '"') return out;
    while (*p && *p != '"') {
        if (*p != '\\') { out += *p++; continue; }
        char utf[8];
        int used = 12;
        unsigned high, low;
        bool pair = sscanf(p, "\\u%4x\\u%4x", &high, &low) == 2 && high >> 10 == 0x36 && low >> 10 == 0x37;
        out.append(utf, pair ? Tcl_UniCharToUtf(0x10000 + ((high & 0x3FF) << 10) + (low & 0x3FF), utf)
                             : Tcl_UtfBackslash(p, &used, utf));  /* handles JSON's other escapes */
        p += used;
    }
    return out;
}

struct VoskResult {
    std::string partial, text;
    double confidence = 100;

    explicit VoskResult(const char *json)
        : partial(json_string(json, "partial")), text(json_string(json, "text")) {
        if (const char *value = json_value(json, "confidence")) {
            confidence = strtod(value, NULL);
            if (confidence <= 1.0) confidence *= 100;
        }
    }
};

class VoskStream : public Recognizer {
public:
    VoskStream(const char *path, int rate)
        : model_(vosk_model_new(path), vosk_model_free),
          recognizer_(model_ ? vosk_recognizer_new(model_.get(), (float)rate) : NULL, vosk_recognizer_free) {
        if (!recognizer_) throw std::runtime_error("model rejected by Vosk");
        vosk_recognizer_set_max_alternatives(recognizer_.get(), 1);
    }

    void process(const short *pcm, int n, std::string &partial, bool &) override {
        int ended = n > 0 ? vosk_recognizer_accept_waveform_s(recognizer_.get(), pcm, n) : 0;
        if (ended < 0) throw std::runtime_error("Vosk failed to process audio");
        if (ended) keep_final();
        partial = joined(VoskResult(vosk_recognizer_partial_result(recognizer_.get())).partial);
    }

    void finish(std::string &text, double &confidence) override {
        keep_final();
        if (!kept_.empty()) confidence = confidence_;
        text.swap(kept_);
    }

    void reset() override {
        vosk_recognizer_reset(recognizer_.get());
        kept_.clear();
    }

private:
    std::string joined(const std::string &text) const {
        return kept_.empty() || text.empty() ? kept_ + text : kept_ + " " + text;
    }

    void keep_final() {
        VoskResult result(vosk_recognizer_final_result(recognizer_.get()));
        if (result.text.empty()) return;  /* its confidence is a meaningless 1.0 */
        confidence_ = kept_.empty() ? result.confidence : std::max(confidence_, result.confidence);
        kept_ = joined(result.text);
    }

    std::unique_ptr<VoskModel, void (*)(VoskModel *)> model_;
    std::unique_ptr<VoskRecognizer, void (*)(VoskRecognizer *)> recognizer_;
    std::string kept_;  /* text of utterances Vosk ended by itself inside process() */
    double confidence_ = 0;
};

/* Tcl command: vosk::create -path <dir> ?-rate hz? */
static int VoskCreateCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) try {
    (void)cd;
    std::string path;
    int rate = 16000;
    const Option opts[] = {{"-path", OPT_STRING, &path}, {"-rate", OPT_INT, &rate}};
    if (parse_options(interp, objc, objv, 1, opts, 2) != TCL_OK) return TCL_ERROR;
    if (path.empty()) { Tcl_AppendResult(interp, "missing -path", NULL); return TCL_ERROR; }
    if (rate <= 0) { Tcl_AppendResult(interp, "invalid -rate", NULL); return TCL_ERROR; }

    try {
        return recognizer_command(interp, "vosk_recognizer", new VoskStream(path.c_str(), rate));
    } catch (...) {
        Tcl_AppendResult(interp, "failed to load Vosk model ", path.c_str(), ": ", NULL);
        return exception_error(interp);
    }
} catch (...) {
    return exception_error(interp);
}

/* Tcl command: vosk::parse_result json, exposed for tests */
static int VoskParseResultCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) try {
    (void)cd;
    if (objc != 2) { Tcl_WrongNumArgs(interp, 1, objv, "json"); return TCL_ERROR; }
    VoskResult result(Tcl_GetString(objv[1]));
    Tcl_Obj *dict = Tcl_NewDictObj();
    dict_put(dict, "partial", Tcl_NewStringObj(result.partial.c_str(), -1));
    dict_put(dict, "text", Tcl_NewStringObj(result.text.c_str(), -1));
    dict_put(dict, "confidence", Tcl_NewDoubleObj(result.confidence));
    Tcl_SetObjResult(interp, dict);
    return TCL_OK;
} catch (...) {
    return exception_error(interp);
}

}

critcl::cinit {
    vosk_set_log_level(-1);
    Tcl_CreateObjCommand(interp, "vosk::create", VoskCreateCmd, NULL, NULL);
    Tcl_CreateObjCommand(interp, "vosk::parse_result", VoskParseResultCmd, NULL, NULL);
} ""

package provide vosk 1.0
