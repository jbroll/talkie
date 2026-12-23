# sherpa.tcl - Critcl sherpa-onnx bindings: streaming and offline recognizers.
package require critcl 3.1

set common [file join [file dirname [file dirname [file normalize [info script]]]] common]
source [file join $common native.tcl]
critcl::cflags -x c++ -std=c++17 -I$common
native_library sherpa-onnx $::env(HOME)/.local/include $::env(HOME)/.local/lib
critcl::clibraries -lsherpa-onnx-c-api -lonnxruntime -lm -lstdc++
critcl::clibraries -L[dict getdef [array get ::env] TALKIE_TCL_LIB /home/john/pkg/install/lib] -ltclstub

namespace eval sherpa {}

critcl::ccode {
#include <tcl.h>
#include <sherpa-onnx/c-api/c-api.h>
#include <stddef.h>
#include <memory>
#include <stdexcept>
#include "recognizer.h"

/* Owns an object the C API creates, freeing it with the API's Destroy function. */
template <typename T> using Owned = std::unique_ptr<const T, void (*)(const T *)>;

class StreamingRecognizer : public Recognizer {
public:
    StreamingRecognizer(int rate, const SherpaOnnxOnlineRecognizerConfig &config)
        : rate_(rate),
          recognizer_(SherpaOnnxCreateOnlineRecognizer(&config), SherpaOnnxDestroyOnlineRecognizer),
          stream_(recognizer_ ? SherpaOnnxCreateOnlineStream(recognizer_.get()) : NULL,
                  SherpaOnnxDestroyOnlineStream) {
        if (!stream_) throw std::runtime_error("model rejected by sherpa-onnx");
    }

    void process(const short *pcm, int n, std::string &partial, bool &endpoint) override {
        if (n > 0) {
            std::vector<float> samples(n);
            for (int i = 0; i < n; i++) samples[i] = pcm[i] / 32768.0f;
            SherpaOnnxOnlineStreamAcceptWaveform(stream_.get(), rate_, samples.data(), n);
        }
        decode(partial);
        endpoint = SherpaOnnxOnlineStreamIsEndpoint(recognizer_.get(), stream_.get());
    }

    void finish(std::string &text, double &) override {
        decode(text);
        reset();
    }

    void reset() override { SherpaOnnxOnlineStreamReset(recognizer_.get(), stream_.get()); }

private:
    void decode(std::string &text) try {
        while (SherpaOnnxIsOnlineStreamReady(recognizer_.get(), stream_.get()))
            SherpaOnnxDecodeOnlineStream(recognizer_.get(), stream_.get());
        Owned<SherpaOnnxOnlineRecognizerResult> res(
            SherpaOnnxGetOnlineStreamResult(recognizer_.get(), stream_.get()),
            SherpaOnnxDestroyOnlineRecognizerResult);
        if (res && res->text) text = res->text;
    } catch (...) {
        /* Decoding again with this stream crashes, even after a reset. */
        stream_.reset(SherpaOnnxCreateOnlineStream(recognizer_.get()));
        throw;
    }

    int rate_;
    Owned<SherpaOnnxOnlineRecognizer> recognizer_;
    Owned<SherpaOnnxOnlineStream> stream_;
};

/* sherpa-onnx resamples, so audio is buffered at the input rate. */
class OfflineRecognizer : public BatchRecognizer {
public:
    OfflineRecognizer(int rate, const SherpaOnnxOfflineRecognizerConfig &config)
        : BatchRecognizer(rate, rate), rate_(rate),
          recognizer_(SherpaOnnxCreateOfflineRecognizer(&config), SherpaOnnxDestroyOfflineRecognizer) {
        if (!recognizer_) throw std::runtime_error("model rejected by sherpa-onnx");
    }

protected:
    void decode(const std::vector<float> &audio, std::string &text) override {
        Owned<SherpaOnnxOfflineStream> stream(
            SherpaOnnxCreateOfflineStream(recognizer_.get()), SherpaOnnxDestroyOfflineStream);
        SherpaOnnxAcceptWaveformOffline(stream.get(), rate_, audio.data(), (int)audio.size());
        SherpaOnnxDecodeOfflineStream(recognizer_.get(), stream.get());
        Owned<SherpaOnnxOfflineRecognizerResult> res(
            SherpaOnnxGetOfflineStreamResult(stream.get()), SherpaOnnxDestroyOfflineRecognizerResult);
        if (res && res->text) text = res->text;
    }

private:
    int rate_;
    Owned<SherpaOnnxOfflineRecognizer> recognizer_;
};

/* Tcl command: sherpa::create_recognizer -encoder -decoder -joiner -tokens ?options? (streaming) */
static int SherpaCreateRecognizerCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) try {
    (void)cd;
    std::string encoder, decoder, joiner, tokens, provider = "cpu";
    int rate = 16000, model_rate = 16000, feature_dim = 80, num_threads = 2, max_active_paths = 4;
    double rule1 = 2.4, rule2 = 1.2, rule3 = 20.0;
    const Option opts[] = {
        {"-encoder", OPT_STRING, &encoder},     {"-decoder", OPT_STRING, &decoder},
        {"-joiner", OPT_STRING, &joiner},       {"-tokens", OPT_STRING, &tokens},
        {"-provider", OPT_STRING, &provider},   {"-rate", OPT_INT, &rate},
        {"-model-rate", OPT_INT, &model_rate},  {"-feature-dim", OPT_INT, &feature_dim},
        {"-num-threads", OPT_INT, &num_threads}, {"-max-active-paths", OPT_INT, &max_active_paths},
        {"-rule1", OPT_DOUBLE, &rule1},         {"-rule2", OPT_DOUBLE, &rule2},
        {"-rule3", OPT_DOUBLE, &rule3},
    };
    if (parse_options(interp, objc, objv, 1, opts, sizeof(opts) / sizeof(*opts)) != TCL_OK) return TCL_ERROR;
    if (encoder.empty() || decoder.empty() || joiner.empty() || tokens.empty()) {
        Tcl_AppendResult(interp, "missing -encoder/-decoder/-joiner/-tokens", NULL);
        return TCL_ERROR;
    }
    if (rate <= 0) { Tcl_AppendResult(interp, "invalid -rate", NULL); return TCL_ERROR; }

    SherpaOnnxOnlineRecognizerConfig config = {};
    config.feat_config.sample_rate = model_rate;
    config.feat_config.feature_dim = feature_dim;
    config.model_config.transducer.encoder = encoder.c_str();
    config.model_config.transducer.decoder = decoder.c_str();
    config.model_config.transducer.joiner = joiner.c_str();
    config.model_config.tokens = tokens.c_str();
    config.model_config.num_threads = num_threads;
    config.model_config.provider = provider.c_str();
    config.decoding_method = "greedy_search";
    config.max_active_paths = max_active_paths;
    config.enable_endpoint = 1;
    config.rule1_min_trailing_silence = (float)rule1;
    config.rule2_min_trailing_silence = (float)rule2;
    config.rule3_min_utterance_length = (float)rule3;

    try {
        return recognizer_command(interp, "sherpa_recognizer", new StreamingRecognizer(rate, config));
    } catch (...) {
        Tcl_AppendResult(interp, "failed to load sherpa model ", encoder.c_str(), ": ", NULL);
        return exception_error(interp);
    }
} catch (...) {
    return exception_error(interp);
}

struct Field { const char *name; size_t offset; OptType type; };
#define FIELD(path, type) {#path, offsetof(SherpaOnnxOfflineRecognizerConfig, path), type}
static const Field offline_fields[] = {
    FIELD(decoding_method, OPT_STRING),
    FIELD(max_active_paths, OPT_INT),
    FIELD(model_config.tokens, OPT_STRING),
    FIELD(model_config.num_threads, OPT_INT),
    FIELD(model_config.provider, OPT_STRING),
    FIELD(model_config.model_type, OPT_STRING),
    FIELD(model_config.transducer.encoder, OPT_STRING),
    FIELD(model_config.transducer.decoder, OPT_STRING),
    FIELD(model_config.transducer.joiner, OPT_STRING),
    FIELD(model_config.nemo_ctc.model, OPT_STRING),
    FIELD(model_config.zipformer_ctc.model, OPT_STRING),
    FIELD(model_config.wenet_ctc.model, OPT_STRING),
    FIELD(model_config.sense_voice.model, OPT_STRING),
    FIELD(model_config.sense_voice.language, OPT_STRING),
    FIELD(model_config.sense_voice.use_itn, OPT_INT),
    FIELD(model_config.moonshine.preprocessor, OPT_STRING),
    FIELD(model_config.moonshine.encoder, OPT_STRING),
    FIELD(model_config.moonshine.uncached_decoder, OPT_STRING),
    FIELD(model_config.moonshine.cached_decoder, OPT_STRING),
    FIELD(model_config.whisper.encoder, OPT_STRING),
    FIELD(model_config.whisper.decoder, OPT_STRING),
    FIELD(model_config.whisper.language, OPT_STRING),
    FIELD(model_config.whisper.task, OPT_STRING),
    FIELD(model_config.canary.encoder, OPT_STRING),
    FIELD(model_config.canary.decoder, OPT_STRING),
    FIELD(model_config.canary.src_lang, OPT_STRING),
    FIELD(model_config.canary.tgt_lang, OPT_STRING),
    FIELD(model_config.canary.use_pnc, OPT_INT),
};
#undef FIELD
static const int offline_field_count = sizeof(offline_fields) / sizeof(*offline_fields);

/* Tcl command: sherpa::create_offline -config {field value ...} ?-rate hz?
 * Fields are paths into SherpaOnnxOfflineRecognizerConfig. */
static int SherpaCreateOfflineCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) try {
    (void)cd;
    int rate = 16000;
    Tcl_Obj *settings = NULL;
    const Option opts[] = {{"-rate", OPT_INT, &rate}, {"-config", OPT_OBJ, &settings}};
    if (parse_options(interp, objc, objv, 1, opts, 2) != TCL_OK) return TCL_ERROR;
    if (!settings) { Tcl_AppendResult(interp, "missing -config", NULL); return TCL_ERROR; }
    if (rate <= 0) { Tcl_AppendResult(interp, "invalid -rate", NULL); return TCL_ERROR; }

    SherpaOnnxOfflineRecognizerConfig config = {};
    config.decoding_method = "greedy_search";
    config.max_active_paths = 4;
    config.model_config.num_threads = 2;
    config.model_config.provider = "cpu";
    config.model_config.sense_voice.language = "auto";
    config.model_config.sense_voice.use_itn = 1;
    config.model_config.whisper.task = "transcribe";
    config.model_config.canary.src_lang = "en";
    config.model_config.canary.tgt_lang = "en";
    config.model_config.canary.use_pnc = 1;

    std::string strings[offline_field_count];
    Option fields[offline_field_count];
    for (int i = 0; i < offline_field_count; i++) {
        const Field &field = offline_fields[i];
        void *member = (char *)&config + field.offset;
        if (field.type == OPT_STRING) {
            const char *value = *(const char **)member;
            strings[i] = value ? value : "";
            fields[i] = {field.name, OPT_STRING, &strings[i]};
        } else {
            fields[i] = {field.name, field.type, member};
        }
    }
    Tcl_Size count;
    Tcl_Obj **values;
    if (Tcl_ListObjGetElements(interp, settings, &count, &values) != TCL_OK
        || parse_options(interp, (int)count, values, 0, fields, offline_field_count) != TCL_OK) return TCL_ERROR;
    for (int i = 0; i < offline_field_count; i++) {
        if (offline_fields[i].type == OPT_STRING)
            *(const char **)((char *)&config + offline_fields[i].offset) = strings[i].c_str();
    }

    try {
        return recognizer_command(interp, "sherpa_offline", new OfflineRecognizer(rate, config));
    } catch (...) {
        Tcl_AppendResult(interp, "failed to load sherpa model {", Tcl_GetString(settings), "}: ", NULL);
        return exception_error(interp);
    }
} catch (...) {
    return exception_error(interp);
}

}

critcl::cproc sherpa::version {} char* {
    return (char*)SherpaOnnxGetVersionStr();
}

critcl::cinit {
    Tcl_CreateObjCommand(interp, "sherpa::create_recognizer", SherpaCreateRecognizerCmd, NULL, NULL);
    Tcl_CreateObjCommand(interp, "sherpa::create_offline", SherpaCreateOfflineCmd, NULL, NULL);
} ""

# Procs defined in this file would exist only at build time.
critcl::tsources sherpa_procs.tcl

package provide sherpa 1.0
