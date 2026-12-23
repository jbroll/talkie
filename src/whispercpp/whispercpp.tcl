# whispercpp.tcl - Critcl whisper.cpp bindings: Whisper and Parakeet on the CPU or a Vulkan GPU.
package require critcl 3.1

set common [file join [file dirname [file dirname [file normalize [info script]]]] common]
source [file join $common native.tcl]
critcl::cflags -x c++ -std=c++17 -I$common
critcl::clibraries -L[dict getdef [array get ::env] TALKIE_TCL_LIB /home/john/pkg/install/lib] -ltclstub -lstdc++ -ldl
set wcpp $::env(HOME)/.local/lib/whisper.cpp
native_library whisper.cpp $wcpp/include $wcpp
critcl::clibraries -lwhisper -lparakeet -lggml -lggml-base
# DT_RPATH, not DT_RUNPATH: libwhisper finds libggml through it.
critcl::ldflags -Wl,--disable-new-dtags

namespace eval whispercpp {}

critcl::ccode {
#include <tcl.h>
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <algorithm>
#include <fstream>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <ggml-backend.h>
#include <parakeet.h>
#include <whisper.h>
#include "recognizer.h"

static const int RATE = 16000;
static std::mutex log_mutex;
static std::string last_error;

static void keep_error(ggml_log_level level, const char *text, void *) {
    if (level != GGML_LOG_LEVEL_ERROR) return;
    std::lock_guard<std::mutex> lock(log_mutex);
    last_error = text;
    while (!last_error.empty() && isspace((unsigned char)last_error.back())) last_error.pop_back();
}

static std::runtime_error failure(const char *what) {
    std::lock_guard<std::mutex> lock(log_mutex);
    return std::runtime_error(last_error.empty() ? what : std::string(what) + ": " + last_error);
}

/* The CPU and Vulkan backends are separate files beside libggml, picked for this machine at run time. */
static void load_backends() {
    static std::once_flag once;
    std::call_once(once, [] {
        whisper_log_set(keep_error, NULL);
        parakeet_log_set(keep_error, NULL);
        ggml_log_set(keep_error, NULL);
        Dl_info info;
        if (!dladdr((void *)ggml_backend_load_all_from_path, &info)) throw std::runtime_error("libggml not found");
        std::string path = info.dli_fname;
        ggml_backend_load_all_from_path(path.substr(0, path.rfind('/')).c_str());
    });
}

struct Gpu { ggml_backend_dev_t dev; std::string name; };

/* In whisper.cpp's own order, which gpu_device counts in. A second card of the same model gets " (2)". */
static std::vector<Gpu> list_gpus() {
    load_backends();
    std::vector<Gpu> gpus;
    for (size_t i = 0; i < ggml_backend_dev_count(); i++) {
        ggml_backend_dev_t dev = ggml_backend_dev_get(i);
        enum ggml_backend_dev_type type = ggml_backend_dev_type(dev);
        if (type != GGML_BACKEND_DEVICE_TYPE_GPU && type != GGML_BACKEND_DEVICE_TYPE_IGPU) continue;
        std::string model = ggml_backend_dev_description(dev), name = model;
        for (int n = 2; std::any_of(gpus.begin(), gpus.end(), [&](const Gpu &g) { return g.name == name; }); n++)
            name = model + " (" + std::to_string(n) + ")";
        gpus.push_back({dev, name});
    }
    return gpus;
}

/* Returns the index of the named GPU, or -1 for the CPU. "GPU" is the first one.
   whisper.cpp uses the CPU without an error when it cannot open a GPU, so open it here first. */
static int find_device(const std::string &device) {
    if (device == "CPU") return -1;
    std::vector<Gpu> gpus = list_gpus();
    if (gpus.empty()) throw std::runtime_error("no GPU with a Vulkan driver found");
    for (size_t i = 0; i < gpus.size(); i++) {
        if (device != "GPU" && device != gpus[i].name) continue;
        ggml_backend_t backend = ggml_backend_dev_init(gpus[i].dev, NULL);
        if (!backend) throw failure("cannot open the GPU");
        ggml_backend_free(backend);
        return (int)i;
    }
    throw std::runtime_error("this device was not found");
}

/* Both formats start with the ggml magic. The seventh word is Parakeet's mel
   count, and in a Whisper file the text context length, always 448. */
static bool is_parakeet(const std::string &path) {
    int32_t head[7] = {0};
    std::ifstream file(path, std::ios::binary);
    if (!file.read((char *)head, sizeof head) || head[0] != 0x67676d6c)
        throw std::runtime_error("not a whisper.cpp model file");
    return head[6] != 448;
}

/* Drops the sound labels Whisper writes for noise, such as [BLANK_AUDIO],
   (wind blowing) and *gunshot*. Returns "" when no word is left. */
static std::string strip_labels(const std::string &text) {
    static const std::string open = "[(*", close = "])*";
    std::string out;
    for (size_t i = 0; i < text.size(); i++) {
        size_t kind = open.find(text[i]);
        size_t end = kind == std::string::npos ? kind : text.find(close[kind], i + 1);
        if (end == std::string::npos) out += text[i];
        else i = end;
    }
    bool word = std::any_of(out.begin(), out.end(), [](unsigned char c) { return isalnum(c) || c >= 0x80; });
    size_t first = out.find_first_not_of(" \n");
    return word ? out.substr(first, out.find_last_not_of(" \n") - first + 1) : "";
}

class GgmlRecognizer : public BatchRecognizer {
public:
    GgmlRecognizer(const std::string &path, int rate, const std::string &device, int threads, const std::string &language)
        : BatchRecognizer(rate, RATE), whisper_(NULL, whisper_free), parakeet_(NULL, parakeet_free),
          threads_(threads), language_(language) {
        bool parakeet = is_parakeet(path);
        load_backends();
        int gpu = find_device(device);
        if (parakeet) {
            parakeet_context_params params = parakeet_context_default_params();
            params.use_gpu = gpu >= 0;
            params.gpu_device = std::max(gpu, 0);
            parakeet_.reset(parakeet_init_from_file_with_params(path.c_str(), params));
        } else {
            if (whisper_lang_id(language.c_str()) < 0) throw std::runtime_error("unknown language " + language);
            whisper_context_params params = whisper_context_default_params();
            params.use_gpu = gpu >= 0;
            params.gpu_device = std::max(gpu, 0);
            whisper_.reset(whisper_init_from_file_with_params(path.c_str(), params));
        }
        if (!whisper_ && !parakeet_) throw failure("whisper.cpp rejected the model");
        /* The GPU driver compiles shaders on first use, some only for longer audio. */
        std::string ignored;
        if (gpu >= 0) for (int seconds : {1, 12}) decode(std::vector<float>(seconds * RATE), ignored);
    }

protected:
    void decode(const std::vector<float> &audio, std::string &text) override {
        std::vector<float> padded(audio);
        if (padded.size() < RATE * 5 / 4) padded.resize(RATE * 5 / 4);  /* whisper.cpp skips clips under 1 s */
        std::string raw;
        if (parakeet_) {
            parakeet_full_params params = parakeet_full_default_params(PARAKEET_SAMPLING_GREEDY);
            params.n_threads = threads_;
            params.no_context = true;
            if (parakeet_full(parakeet_.get(), params, padded.data(), (int)padded.size()))
                throw failure("Parakeet failed to decode");
            for (int i = 0; i < parakeet_full_n_segments(parakeet_.get()); i++)
                raw += parakeet_full_get_segment_text(parakeet_.get(), i);
            text = raw;
            return;
        }
        whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
        params.n_threads = threads_;
        params.no_context = true;
        params.no_timestamps = true;
        params.language = language_.c_str();
        params.print_progress = params.print_realtime = params.print_timestamps = false;
        if (whisper_full(whisper_.get(), params, padded.data(), (int)padded.size()))
            throw failure("Whisper failed to decode");
        for (int i = 0; i < whisper_full_n_segments(whisper_.get()); i++)
            raw += whisper_full_get_segment_text(whisper_.get(), i);
        text = strip_labels(raw);
    }

private:
    std::unique_ptr<whisper_context, void (*)(whisper_context *)> whisper_;
    std::unique_ptr<parakeet_context, void (*)(parakeet_context *)> parakeet_;
    int threads_;
    std::string language_;
};

/* Tcl command: whispercpp::create -path <file> ?-rate hz? ?-device CPU|GPU|name? ?-threads n? ?-language code? */
static int WhisperCppCreateCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) try {
    (void)cd;
    std::string path, device = "CPU", language = "en";
    int rate = RATE, threads = 4;
    const Option opts[] = {{"-path", OPT_STRING, &path}, {"-rate", OPT_INT, &rate}, {"-device", OPT_STRING, &device},
                           {"-threads", OPT_INT, &threads}, {"-language", OPT_STRING, &language}};
    if (parse_options(interp, objc, objv, 1, opts, 5) != TCL_OK) return TCL_ERROR;
    if (path.empty()) { Tcl_AppendResult(interp, "missing -path", NULL); return TCL_ERROR; }
    if (rate <= 0) { Tcl_AppendResult(interp, "invalid -rate", NULL); return TCL_ERROR; }
    if (threads <= 0) { Tcl_AppendResult(interp, "invalid -threads", NULL); return TCL_ERROR; }
    try {
        return recognizer_command(interp, "whispercpp_recognizer",
                                  new GgmlRecognizer(path, rate, device, threads, language));
    } catch (...) {
        Tcl_AppendResult(interp, "cannot load ", path.c_str(), " on ", device.c_str(), ": ", NULL);
        return exception_error(interp);
    }
} catch (...) {
    return exception_error(interp);
}

/* Tcl command: whispercpp::devices - CPU and the name of each GPU */
static int DevicesCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) try {
    (void)cd;
    if (objc != 1) { Tcl_WrongNumArgs(interp, 1, objv, NULL); return TCL_ERROR; }
    std::vector<Gpu> gpus = list_gpus();
    Tcl_Obj *names = Tcl_NewListObj(0, NULL);
    Tcl_ListObjAppendElement(NULL, names, Tcl_NewStringObj("CPU", -1));
    for (const Gpu &gpu : gpus) Tcl_ListObjAppendElement(NULL, names, Tcl_NewStringObj(gpu.name.c_str(), -1));
    Tcl_SetObjResult(interp, names);
    return TCL_OK;
} catch (...) {
    return exception_error(interp);
}

/* Tcl command: whispercpp::strip_labels text, exposed for tests */
static int StripLabelsCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) try {
    (void)cd;
    if (objc != 2) { Tcl_WrongNumArgs(interp, 1, objv, "text"); return TCL_ERROR; }
    Tcl_SetObjResult(interp, Tcl_NewStringObj(strip_labels(Tcl_GetString(objv[1])).c_str(), -1));
    return TCL_OK;
} catch (...) {
    return exception_error(interp);
}

}

critcl::cinit {
    Tcl_CreateObjCommand(interp, "whispercpp::create", WhisperCppCreateCmd, NULL, NULL);
    Tcl_CreateObjCommand(interp, "whispercpp::devices", DevicesCmd, NULL, NULL);
    Tcl_CreateObjCommand(interp, "whispercpp::strip_labels", StripLabelsCmd, NULL, NULL);
} ""

package provide whispercpp 1.0
