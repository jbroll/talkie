// recognizer.h - the Tcl recognizer handle shared by the speech engine bindings.
#ifndef TALKIE_RECOGNIZER_H
#define TALKIE_RECOGNIZER_H

#include <tcl.h>
#include <limits.h>
#include <math.h>
#include <string.h>
#include <atomic>
#include <exception>
#include <string>
#include <vector>

class Recognizer {
public:
    virtual ~Recognizer() {}
    virtual void process(const short *pcm, int n, std::string &partial, bool &endpoint) = 0;  // n may be 0
    virtual void finish(std::string &text, double &confidence) = 0;  // confidence arrives as 100
    virtual void reset() = 0;
};

// Buffers an utterance as float [-1,1], resampled linearly from in_rate to
// out_rate when they differ; finish() decodes once and clears the buffer,
// including when decode() throws.
class BatchRecognizer : public Recognizer {
public:
    BatchRecognizer(int in_rate, int out_rate) : in_rate_(in_rate), out_rate_(out_rate) {}

    void process(const short *pcm, int n, std::string &, bool &) override {
        int out_n = (int)((double)n * out_rate_ / in_rate_);
        for (int i = 0; i < out_n; i++) {
            double pos = (double)i * in_rate_ / out_rate_;
            int j = (int)pos;
            double frac = pos - j;
            double sample = j >= n - 1 ? pcm[n - 1] : pcm[j] * (1.0 - frac) + pcm[j + 1] * frac;
            audio_.push_back((float)(sample / 32768.0));
        }
    }

    void finish(std::string &text, double &) override {
        std::vector<float> audio;
        audio.swap(audio_);
        if (!audio.empty()) decode(audio, text);
    }

    void reset() override { audio_.clear(); }

protected:
    virtual void decode(const std::vector<float> &audio, std::string &text) = 0;

private:
    int in_rate_, out_rate_;
    std::vector<float> audio_;
};

enum OptType { OPT_STRING, OPT_INT, OPT_DOUBLE, OPT_OBJ };
struct Option { const char *name; OptType type; void *dest; };  // dest: std::string*, int*, double*, Tcl_Obj**

// Parses "-name value" pairs from objv[first]. OPT_INT accepts "44100.0" and truncates.
static int parse_options(Tcl_Interp *interp, int objc, Tcl_Obj *const objv[], int first,
                         const Option *opts, int count) {
    for (int i = first; i < objc; i += 2) {
        const char *name = Tcl_GetString(objv[i]);
        const Option *opt = opts;
        while (opt < opts + count && strcmp(opt->name, name) != 0) opt++;
        if (opt == opts + count) {
            Tcl_AppendResult(interp, "unknown option ", name, NULL);
            return TCL_ERROR;
        }
        if (i + 1 >= objc) {
            Tcl_AppendResult(interp, "missing value for ", name, NULL);
            return TCL_ERROR;
        }
        if (opt->type == OPT_STRING) {
            *(std::string *)opt->dest = Tcl_GetString(objv[i + 1]);
            continue;
        }
        if (opt->type == OPT_OBJ) {
            *(Tcl_Obj **)opt->dest = objv[i + 1];
            continue;
        }
        double value;
        if (Tcl_GetDoubleFromObj(NULL, objv[i + 1], &value) != TCL_OK
            || (opt->type == OPT_INT && !(value > INT_MIN - 1.0 && value < INT_MAX + 1.0))) {
            Tcl_AppendResult(interp, "invalid value \"", Tcl_GetString(objv[i + 1]),
                             "\" for ", name, NULL);
            return TCL_ERROR;
        }
        if (opt->type == OPT_INT) *(int *)opt->dest = (int)value;
        else *(double *)opt->dest = value;
    }
    return TCL_OK;
}

// Call only from a catch block: appends the caught exception's message to the result.
static int exception_error(Tcl_Interp *interp) {
    try {
        throw;
    } catch (const std::exception &e) {
        Tcl_AppendResult(interp, e.what(), NULL);
    } catch (...) {
        Tcl_AppendResult(interp, "unknown C++ exception", NULL);
    }
    return TCL_ERROR;
}

static void dict_put(Tcl_Obj *dict, const char *key, Tcl_Obj *value) {
    Tcl_DictObjPut(NULL, dict, Tcl_NewStringObj(key, -1), value);
}

static int recognizer_invoke(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) {
    Recognizer *rec = (Recognizer *)cd;
    if (objc < 2) {
        Tcl_WrongNumArgs(interp, 1, objv, "subcommand ?args?");
        return TCL_ERROR;
    }
    std::string sub = Tcl_GetString(objv[1]);
    bool is_process = sub == "process";
    if (!is_process && sub != "final-result" && sub != "reset" && sub != "close") {
        Tcl_AppendResult(interp, "unknown subcommand \"", sub.c_str(),
                         "\": must be process, final-result, reset, or close", NULL);
        return TCL_ERROR;
    }
    if (objc != (is_process ? 3 : 2)) {
        Tcl_WrongNumArgs(interp, 2, objv, is_process ? "audio_data" : NULL);
        return TCL_ERROR;
    }

    std::string text;
    if (is_process) {
        Tcl_Size length;
        const unsigned char *data = Tcl_GetBytesFromObj(interp, objv[2], &length);
        if (!data) return TCL_ERROR;
        bool endpoint = false;
        rec->process((const short *)data, (int)(length / 2), text, endpoint);
        Tcl_Obj *dict = Tcl_NewDictObj();
        dict_put(dict, "partial", Tcl_NewStringObj(text.c_str(), -1));
        dict_put(dict, "endpoint", Tcl_NewIntObj(endpoint));
        Tcl_SetObjResult(interp, dict);
        return TCL_OK;
    }
    if (sub == "final-result") {
        double confidence = 100;
        rec->finish(text, confidence);
        Tcl_Obj *dict = Tcl_NewDictObj();
        dict_put(dict, "text", Tcl_NewStringObj(text.c_str(), -1));
        dict_put(dict, "confidence", confidence == floor(confidence)
                 ? Tcl_NewWideIntObj((Tcl_WideInt)confidence) : Tcl_NewDoubleObj(confidence));
        Tcl_SetObjResult(interp, dict);
        return TCL_OK;
    }
    if (sub == "reset") rec->reset();
    else Tcl_DeleteCommand(interp, Tcl_GetString(objv[0]));
    Tcl_SetObjResult(interp, Tcl_NewStringObj("ok", -1));
    return TCL_OK;
}

static int recognizer_cmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) {
    try {
        return recognizer_invoke(cd, interp, objc, objv);
    } catch (...) {
        return exception_error(interp);
    }
}

static void recognizer_delete(ClientData cd) { delete (Recognizer *)cd; }

// Creates command "<prefix><n>" owning rec and leaves its name in the result.
static int recognizer_command(Tcl_Interp *interp, const char *prefix, Recognizer *rec) {
    static std::atomic<int> counter{0};  // worker threads create handles too
    Tcl_Obj *name = Tcl_ObjPrintf("%s%d", prefix, (int)++counter);
    Tcl_CreateObjCommand(interp, Tcl_GetString(name), recognizer_cmd, rec, recognizer_delete);
    Tcl_SetObjResult(interp, name);
    return TCL_OK;
}

#endif
