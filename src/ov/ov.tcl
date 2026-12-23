# ov.tcl - Critcl OpenVINO bindings: generic inference (C API) and Whisper (GenAI).
package require critcl 3.1

set common [file join [file dirname [file dirname [file normalize [info script]]]] common]
source [file join $common native.tcl]
critcl::cflags -x c++ -std=c++17 -I$common
critcl::clibraries -L[dict getdef [array get ::env] TALKIE_TCL_LIB /home/john/pkg/install/lib] -ltclstub -lstdc++

set ov_venv [lindex [lsort [glob -nocomplain \
    $::env(HOME)/pkg/ov-genai-venv/lib/python*/site-packages]] 0]
if {$ov_venv eq "" && ![info exists ::env(TALKIE_NATIVE_LIBS)]} { error "ov build: ov-genai-venv not found" }
native_library openvino \
    [list /home/john/pkg/openvino.genai-2026.4/src/cpp/include [file join $ov_venv openvino include]] \
    [list [file join $ov_venv openvino_genai] [file join $ov_venv openvino libs]]
critcl::clibraries -l:libopenvino_genai.so.2641 -l:libopenvino.so.2641 -l:libopenvino_c.so.2641
# DT_RPATH, not DT_RUNPATH: the OpenVINO libraries load each other through it.
critcl::ldflags -Wl,--disable-new-dtags

# Namespace
namespace eval ov {}

########################
# C core: OpenVINO model management
critcl::ccode {
#include <tcl.h>
#include <openvino/c/openvino.h>
#include <openvino/genai/whisper_pipeline.hpp>
#include <openvino/genai/automatic_speech_recognition/generation_config.hpp>
#include <openvino/runtime/properties.hpp>
#include <inttypes.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include <atomic>
#include <filesystem>
#include <mutex>
#include "recognizer.h"

/* Global OpenVINO core - shared across all models and threads. The lock guards
 * creating and freeing it; a caller that holds a reference may use it unlocked. */
static std::mutex g_core_mutex;
static ov_core_t* g_core = NULL;
static int g_core_refcount = 0;

/* Model context for loaded OpenVINO models */
typedef struct {
    ov_model_t *model;                    /* Original model */
    ov_compiled_model_t *compiled_model;  /* Compiled for specific device */
    char *model_path;
    char *device_name;
    Tcl_Obj *cmdname;                     /* Name of the Tcl command */
    Tcl_Interp *interp;
} ModelCtx;

/* Infer request context */
typedef struct {
    ov_infer_request_t *request;
    ModelCtx *model_ctx;                  /* Reference to parent model */
    Tcl_Obj *cmdname;
    Tcl_Interp *interp;
    int closed;
} InferCtx;

/* Forward declarations */
static int ModelObjCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]);
static int InferObjCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]);
static void model_delete(ClientData cd);
static void infer_delete(ClientData cd);

/* Utility: convert ov_status_e to string */
static const char* ov_status_to_string(ov_status_e status) {
    switch(status) {
        case OK: return "OK";
        case GENERAL_ERROR: return "GENERAL_ERROR";
        case NOT_IMPLEMENTED: return "NOT_IMPLEMENTED";
        case NETWORK_NOT_LOADED: return "NETWORK_NOT_LOADED";
        case PARAMETER_MISMATCH: return "PARAMETER_MISMATCH";
        case NOT_FOUND: return "NOT_FOUND";
        case OUT_OF_BOUNDS: return "OUT_OF_BOUNDS";
        case UNEXPECTED: return "UNEXPECTED";
        case REQUEST_BUSY: return "REQUEST_BUSY";
        case RESULT_NOT_READY: return "RESULT_NOT_READY";
        case NOT_ALLOCATED: return "NOT_ALLOCATED";
        case INFER_NOT_STARTED: return "INFER_NOT_STARTED";
        case NETWORK_NOT_READ: return "NETWORK_NOT_READ";
        case INFER_CANCELLED: return "INFER_CANCELLED";
        case INVALID_C_PARAM: return "INVALID_C_PARAM";
        case UNKNOWN_C_ERROR: return "UNKNOWN_C_ERROR";
        case NOT_IMPLEMENT_C_METHOD: return "NOT_IMPLEMENT_C_METHOD";
        case UNKNOW_EXCEPTION: return "UNKNOW_EXCEPTION";
        default: return "UNKNOWN";
    }
}

/* Utility: set Tcl error with OpenVINO status */
static int SetOVError(Tcl_Interp *interp, const char *msg, ov_status_e status) {
    const char *err_msg = ov_get_last_err_msg();
    char buf[4096];
    snprintf(buf, sizeof(buf), "%s: %s (%d)%s%s",
             msg, ov_status_to_string(status), status,
             err_msg ? " - " : "", err_msg ? err_msg : "");
    Tcl_SetObjResult(interp, Tcl_NewStringObj(buf, -1));
    return TCL_ERROR;
}

/* Utility: set Tcl error with model and device context */
static int SetOVErrorCtx(Tcl_Interp *interp, const char *msg,
                         const char *model_path, const char *device_name,
                         ov_status_e status) {
    const char *err_msg = ov_get_last_err_msg();
    Tcl_Obj *obj = Tcl_NewObj();
    Tcl_AppendStringsToObj(obj, msg, " ", model_path, " for ", device_name,
                           ": ", ov_status_to_string(status), NULL);
    Tcl_AppendPrintfToObj(obj, " (%d)", (int)status);
    if (err_msg) {
        Tcl_AppendStringsToObj(obj, " - ", err_msg, NULL);
    }
    Tcl_SetObjResult(interp, obj);
    return TCL_ERROR;
}

/* Initialize OpenVINO core (reference counted) */
static int init_core(Tcl_Interp *interp) {
    std::lock_guard<std::mutex> lock(g_core_mutex);
    if (g_core != NULL) {
        g_core_refcount++;
        return TCL_OK;
    }

    ov_status_e status = ov_core_create(&g_core);
    if (status != OK) {
        return SetOVError(interp, "Failed to create OpenVINO core", status);
    }
    g_core_refcount = 1;
    return TCL_OK;
}

/* Release OpenVINO core reference */
static void release_core(void) {
    std::lock_guard<std::mutex> lock(g_core_mutex);
    if (g_core_refcount > 0) {
        g_core_refcount--;
        if (g_core_refcount == 0 && g_core != NULL) {
            ov_core_free(g_core);
            g_core = NULL;
        }
    }
}

/* Model cleanup when command is deleted */
static void model_delete(ClientData cd) {
    ModelCtx *ctx = (ModelCtx*)cd;
    if (!ctx) return;

    if (ctx->compiled_model) {
        ov_compiled_model_free(ctx->compiled_model);
        ctx->compiled_model = NULL;
    }
    if (ctx->model) {
        ov_model_free(ctx->model);
        ctx->model = NULL;
    }
    if (ctx->model_path) {
        ckfree(ctx->model_path);
        ctx->model_path = NULL;
    }
    if (ctx->device_name) {
        ckfree(ctx->device_name);
        ctx->device_name = NULL;
    }
    if (ctx->cmdname) {
        Tcl_DecrRefCount(ctx->cmdname);
        ctx->cmdname = NULL;
    }
    release_core();
    ckfree((char*)ctx);
}

/* Infer request cleanup */
static void infer_delete(ClientData cd) {
    InferCtx *ctx = (InferCtx*)cd;
    if (!ctx) return;

    ctx->closed = 1;
    if (ctx->request) {
        ov_infer_request_free(ctx->request);
        ctx->request = NULL;
    }
    if (ctx->cmdname) {
        Tcl_DecrRefCount(ctx->cmdname);
        ctx->cmdname = NULL;
    }
    /* Don't free model_ctx - owned by model command */
    ckfree((char*)ctx);
}

/* Model object command dispatcher */
static int ModelObjCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) {
    ModelCtx *ctx = (ModelCtx*)cd;
    if (objc < 2) {
        Tcl_WrongNumArgs(interp, 1, objv, "subcommand ?args?");
        return TCL_ERROR;
    }

    const char *sub = Tcl_GetString(objv[1]);

    if (strcmp(sub, "info") == 0) {
        /* Return model information */
        Tcl_Obj *dict = Tcl_NewDictObj();
        Tcl_DictObjPut(interp, dict, Tcl_NewStringObj("path", -1),
                       Tcl_NewStringObj(ctx->model_path, -1));
        Tcl_DictObjPut(interp, dict, Tcl_NewStringObj("device", -1),
                       Tcl_NewStringObj(ctx->device_name, -1));
        Tcl_DictObjPut(interp, dict, Tcl_NewStringObj("compiled", -1),
                       Tcl_NewBooleanObj(ctx->compiled_model != NULL));

        /* Get input/output counts */
        if (ctx->model) {
            size_t input_size = 0, output_size = 0;
            ov_model_inputs_size(ctx->model, &input_size);
            ov_model_outputs_size(ctx->model, &output_size);
            Tcl_DictObjPut(interp, dict, Tcl_NewStringObj("inputs", -1),
                           Tcl_NewWideIntObj(input_size));
            Tcl_DictObjPut(interp, dict, Tcl_NewStringObj("outputs", -1),
                           Tcl_NewWideIntObj(output_size));
        }

        Tcl_SetObjResult(interp, dict);
        return TCL_OK;

    } else if (strcmp(sub, "create_request") == 0) {
        /* Create an inference request */
        if (!ctx->compiled_model) {
            Tcl_AppendResult(interp, "model not compiled", NULL);
            return TCL_ERROR;
        }

        InferCtx *inf_ctx = (InferCtx*)ckalloc(sizeof(InferCtx));
        memset(inf_ctx, 0, sizeof(*inf_ctx));
        inf_ctx->model_ctx = ctx;
        inf_ctx->interp = interp;
        inf_ctx->closed = 0;

        ov_status_e status = ov_compiled_model_create_infer_request(
            ctx->compiled_model, &inf_ctx->request);
        if (status != OK) {
            ckfree((char*)inf_ctx);
            return SetOVError(interp, "Failed to create infer request", status);
        }

        /* Create unique command name */
        static std::atomic<int> infer_counter{0};
        char namebuf[64];
        sprintf(namebuf, "ov_infer%d", (int)++infer_counter);
        Tcl_Obj *nameObj = Tcl_NewStringObj(namebuf, -1);
        Tcl_IncrRefCount(nameObj);
        inf_ctx->cmdname = nameObj;

        Tcl_CreateObjCommand(interp, namebuf, InferObjCmd,
                             (ClientData)inf_ctx, infer_delete);

        Tcl_SetObjResult(interp, nameObj);
        return TCL_OK;

    } else if (strcmp(sub, "close") == 0) {
        Tcl_DeleteCommand(interp, Tcl_GetString(objv[0]));
        Tcl_SetObjResult(interp, Tcl_NewStringObj("ok", -1));
        return TCL_OK;
    }

    Tcl_AppendResult(interp, "unknown subcommand \"", sub,
                     "\": must be info, create_request, or close", NULL);
    return TCL_ERROR;
}

/* Infer request object command dispatcher */
static int InferObjCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) {
    InferCtx *ctx = (InferCtx*)cd;

    if (!ctx || ctx->closed || !ctx->request) {
        Tcl_AppendResult(interp, "infer request closed or invalid", NULL);
        return TCL_ERROR;
    }

    if (objc < 2) {
        Tcl_WrongNumArgs(interp, 1, objv, "subcommand ?args?");
        return TCL_ERROR;
    }

    const char *sub = Tcl_GetString(objv[1]);

    if (strcmp(sub, "set_input") == 0) {
        /* set_input index data_list ?-type f32|i64|i32? ?-shape {dims...}? */
        if (objc < 4) {
            Tcl_WrongNumArgs(interp, 2, objv,
                "index data_list ?-type f32|i64|i32? ?-shape {dims...}?");
            return TCL_ERROR;
        }

        int idx;
        if (Tcl_GetIntFromObj(interp, objv[2], &idx) != TCL_OK) {
            return TCL_ERROR;
        }

        /* Get the list of values */
        Tcl_Size list_len;
        if (Tcl_ListObjLength(interp, objv[3], &list_len) != TCL_OK) {
            return TCL_ERROR;
        }

        /* Default type and shape */
        ov_element_type_e elem_type = I64;
        int64_t default_dims[2] = {1, (int64_t)list_len};
        int64_t custom_dims[16];
        int64_t *shape_dims = default_dims;
        int shape_rank = 2;
        int has_custom_shape = 0;

        /* Parse optional flags */
        int i = 4;
        while (i < objc) {
            const char *opt = Tcl_GetString(objv[i]);
            if (strcmp(opt, "-type") == 0 && i+1 < objc) {
                const char *type_str = Tcl_GetString(objv[++i]);
                if (strcmp(type_str, "f32") == 0) {
                    elem_type = F32;
                } else if (strcmp(type_str, "i64") == 0) {
                    elem_type = I64;
                } else if (strcmp(type_str, "i32") == 0) {
                    elem_type = I32;
                } else {
                    Tcl_AppendResult(interp, "unknown type \"", type_str,
                                     "\": must be f32, i64, or i32", NULL);
                    return TCL_ERROR;
                }
            } else if (strcmp(opt, "-shape") == 0 && i+1 < objc) {
                Tcl_Obj *shape_obj = objv[++i];
                Tcl_Size rank;
                if (Tcl_ListObjLength(interp, shape_obj, &rank) != TCL_OK) {
                    return TCL_ERROR;
                }
                if (rank == 0 || rank > 16) {
                    Tcl_AppendResult(interp, "shape must have 1-16 dimensions", NULL);
                    return TCL_ERROR;
                }
                for (Tcl_Size j = 0; j < rank; j++) {
                    Tcl_Obj *dim_obj;
                    Tcl_ListObjIndex(interp, shape_obj, j, &dim_obj);
                    Tcl_WideInt dim_val;
                    if (Tcl_GetWideIntFromObj(interp, dim_obj, &dim_val) != TCL_OK) {
                        return TCL_ERROR;
                    }
                    custom_dims[j] = (int64_t)dim_val;
                }
                shape_rank = (int)rank;
                shape_dims = custom_dims;
                has_custom_shape = 1;
            } else {
                Tcl_AppendResult(interp, "unknown option \"", opt,
                                 "\": must be -type or -shape", NULL);
                return TCL_ERROR;
            }
            i++;
        }

        /* Update default shape dims in case list_len changed */
        if (!has_custom_shape) {
            default_dims[0] = 1;
            default_dims[1] = (int64_t)list_len;
            shape_dims = default_dims;
            shape_rank = 2;
        }

        /* Validate: product(shape) == list_len */
        int64_t product = 1;
        for (int j = 0; j < shape_rank; j++) {
            product *= shape_dims[j];
        }
        if (product != (int64_t)list_len) {
            char buf[256];
            snprintf(buf, sizeof(buf),
                     "shape product %" PRId64 " != data length %" PRId64,
                     product, (int64_t)list_len);
            Tcl_SetObjResult(interp, Tcl_NewStringObj(buf, -1));
            return TCL_ERROR;
        }

        /* Create tensor with specified type and shape */
        ov_shape_t shape;
        ov_status_e status = ov_shape_create(shape_rank, shape_dims, &shape);
        if (status != OK) {
            return SetOVError(interp, "Failed to create shape", status);
        }

        ov_tensor_t *tensor = NULL;
        status = ov_tensor_create(elem_type, shape, &tensor);
        ov_shape_free(&shape);
        if (status != OK) {
            return SetOVError(interp, "Failed to create tensor", status);
        }

        /* Get tensor data pointer */
        void *data_ptr = NULL;
        status = ov_tensor_data(tensor, &data_ptr);
        if (status != OK) {
            ov_tensor_free(tensor);
            return SetOVError(interp, "Failed to get tensor data", status);
        }

        /* Fill tensor data based on type */
        if (elem_type == F32) {
            float *fdata = (float*)data_ptr;
            for (Tcl_Size k = 0; k < list_len; k++) {
                Tcl_Obj *elem;
                Tcl_ListObjIndex(interp, objv[3], k, &elem);
                double dval;
                if (Tcl_GetDoubleFromObj(interp, elem, &dval) != TCL_OK) {
                    ov_tensor_free(tensor);
                    return TCL_ERROR;
                }
                fdata[k] = (float)dval;
            }
        } else if (elem_type == I32) {
            int32_t *idata = (int32_t*)data_ptr;
            for (Tcl_Size k = 0; k < list_len; k++) {
                Tcl_Obj *elem;
                Tcl_ListObjIndex(interp, objv[3], k, &elem);
                int ival;
                if (Tcl_GetIntFromObj(interp, elem, &ival) != TCL_OK) {
                    ov_tensor_free(tensor);
                    return TCL_ERROR;
                }
                idata[k] = (int32_t)ival;
            }
        } else {
            /* I64 (default) */
            int64_t *idata = (int64_t*)data_ptr;
            for (Tcl_Size k = 0; k < list_len; k++) {
                Tcl_Obj *elem;
                Tcl_ListObjIndex(interp, objv[3], k, &elem);
                Tcl_WideInt val;
                if (Tcl_GetWideIntFromObj(interp, elem, &val) != TCL_OK) {
                    ov_tensor_free(tensor);
                    return TCL_ERROR;
                }
                idata[k] = (int64_t)val;
            }
        }

        /* Set the tensor as input */
        status = ov_infer_request_set_input_tensor_by_index(ctx->request, idx, tensor);
        ov_tensor_free(tensor);  /* Request keeps a copy */
        if (status != OK) {
            return SetOVError(interp, "Failed to set input tensor", status);
        }

        Tcl_SetObjResult(interp, Tcl_NewStringObj("ok", -1));
        return TCL_OK;

    } else if (strcmp(sub, "infer") == 0) {
        /* Run synchronous inference */
        ov_status_e status = ov_infer_request_infer(ctx->request);
        if (status != OK) {
            return SetOVError(interp, "Inference failed", status);
        }
        Tcl_SetObjResult(interp, Tcl_NewStringObj("ok", -1));
        return TCL_OK;

    } else if (strcmp(sub, "get_output") == 0) {
        /* get_output index -> returns list of floats */
        if (objc != 3) {
            Tcl_WrongNumArgs(interp, 2, objv, "index");
            return TCL_ERROR;
        }

        int idx;
        if (Tcl_GetIntFromObj(interp, objv[2], &idx) != TCL_OK) {
            return TCL_ERROR;
        }

        ov_tensor_t *output = NULL;
        ov_status_e status = ov_infer_request_get_output_tensor_by_index(
            ctx->request, idx, &output);
        if (status != OK) {
            return SetOVError(interp, "Failed to get output tensor", status);
        }

        /* Get tensor shape and data */
        ov_shape_t shape;
        status = ov_tensor_get_shape(output, &shape);
        if (status != OK) {
            ov_tensor_free(output);
            return SetOVError(interp, "Failed to get output shape", status);
        }

        size_t total_size = 0;
        status = ov_tensor_get_size(output, &total_size);
        if (status != OK) {
            ov_shape_free(&shape);
            ov_tensor_free(output);
            return SetOVError(interp, "Failed to get output size", status);
        }

        ov_element_type_e elem_type;
        status = ov_tensor_get_element_type(output, &elem_type);
        if (status != OK) {
            ov_shape_free(&shape);
            ov_tensor_free(output);
            return SetOVError(interp, "Failed to get element type", status);
        }

        void *data = NULL;
        status = ov_tensor_data(output, &data);
        if (status != OK) {
            ov_shape_free(&shape);
            ov_tensor_free(output);
            return SetOVError(interp, "Failed to get output data", status);
        }

        /* Build result dict with shape and data */
        Tcl_Obj *result = Tcl_NewDictObj();

        /* Add shape */
        Tcl_Obj *shape_list = Tcl_NewListObj(0, NULL);
        for (int64_t i = 0; i < shape.rank; i++) {
            Tcl_ListObjAppendElement(interp, shape_list,
                                     Tcl_NewWideIntObj(shape.dims[i]));
        }
        Tcl_DictObjPut(interp, result, Tcl_NewStringObj("shape", -1), shape_list);

        /* Add data based on element type */
        Tcl_Obj *data_list = Tcl_NewListObj(0, NULL);
        if (elem_type == F32) {
            float *fdata = (float*)data;
            for (size_t i = 0; i < total_size; i++) {
                Tcl_ListObjAppendElement(interp, data_list,
                                         Tcl_NewDoubleObj(fdata[i]));
            }
        } else if (elem_type == I64) {
            int64_t *idata = (int64_t*)data;
            for (size_t i = 0; i < total_size; i++) {
                Tcl_ListObjAppendElement(interp, data_list,
                                         Tcl_NewWideIntObj(idata[i]));
            }
        } else if (elem_type == I32) {
            int32_t *idata = (int32_t*)data;
            for (size_t i = 0; i < total_size; i++) {
                Tcl_ListObjAppendElement(interp, data_list,
                                         Tcl_NewIntObj(idata[i]));
            }
        } else {
            /* Return raw bytes for unknown types */
            size_t byte_size = 0;
            ov_tensor_get_byte_size(output, &byte_size);
            Tcl_Obj *bytes = Tcl_NewByteArrayObj((unsigned char*)data, byte_size);
            Tcl_DictObjPut(interp, result, Tcl_NewStringObj("raw_data", -1), bytes);
        }
        Tcl_DictObjPut(interp, result, Tcl_NewStringObj("data", -1), data_list);

        ov_shape_free(&shape);
        ov_tensor_free(output);

        Tcl_SetObjResult(interp, result);
        return TCL_OK;

    } else if (strcmp(sub, "close") == 0) {
        Tcl_DeleteCommand(interp, Tcl_GetString(objv[0]));
        Tcl_SetObjResult(interp, Tcl_NewStringObj("ok", -1));
        return TCL_OK;
    }

    Tcl_AppendResult(interp, "unknown subcommand \"", sub,
                     "\": must be set_input, infer, get_output, or close", NULL);
    return TCL_ERROR;
}

/* Tcl command: ov::load_model -path <path> ?-device <device>? */
static int OvLoadModelCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) try {
    (void)cd;

    std::string path, device = "CPU";
    const Option opts[] = {{"-path", OPT_STRING, &path}, {"-device", OPT_STRING, &device}};
    if (parse_options(interp, objc, objv, 1, opts, 2) != TCL_OK) return TCL_ERROR;
    if (path.empty()) {
        Tcl_AppendResult(interp, "missing required option -path", NULL);
        return TCL_ERROR;
    }
    const char *model_path = path.c_str(), *device_name = device.c_str();

    /* Initialize core if needed */
    if (init_core(interp) != TCL_OK) {
        return TCL_ERROR;
    }

    /* Create model context */
    ModelCtx *ctx = (ModelCtx*)ckalloc(sizeof(ModelCtx));
    memset(ctx, 0, sizeof(*ctx));
    ctx->interp = interp;

    /* Store paths */
    ctx->model_path = (char*)ckalloc(strlen(model_path) + 1);
    strcpy(ctx->model_path, model_path);
    ctx->device_name = (char*)ckalloc(strlen(device_name) + 1);
    strcpy(ctx->device_name, device_name);

    /* Read model from file (ONNX, IR, etc.) */
    ov_status_e status = ov_core_read_model(g_core, model_path, NULL, &ctx->model);
    if (status != OK) {
        ckfree(ctx->model_path);
        ckfree(ctx->device_name);
        ckfree((char*)ctx);
        release_core();
        return SetOVErrorCtx(interp, "Failed to read model", model_path, device_name, status);
    }

    /* Compile model for target device - NPU needs special config */
    if (strcmp(device_name, "NPU") == 0) {
        /* Set NPU compiler type to PLUGIN before compiling */
        status = ov_core_set_property(g_core, device_name,
                                      "NPU_COMPILER_TYPE", "PLUGIN");
        if (status != OK) {
            ov_model_free(ctx->model);
            ckfree(ctx->model_path);
            ckfree(ctx->device_name);
            ckfree((char*)ctx);
            release_core();
            return SetOVErrorCtx(interp, "Failed to set NPU compiler type", model_path, device_name, status);
        }
    }
    status = ov_core_compile_model(g_core, ctx->model, device_name, 0,
                                   &ctx->compiled_model);
    if (status != OK) {
        ov_model_free(ctx->model);
        ckfree(ctx->model_path);
        ckfree(ctx->device_name);
        ckfree((char*)ctx);
        release_core();
        return SetOVErrorCtx(interp, "Failed to compile model", model_path, device_name, status);
    }

    /* Create unique Tcl command name */
    static std::atomic<int> model_counter{0};
    char namebuf[64];
    sprintf(namebuf, "ov_model%d", (int)++model_counter);
    Tcl_Obj *nameObj = Tcl_NewStringObj(namebuf, -1);
    Tcl_IncrRefCount(nameObj);
    ctx->cmdname = nameObj;

    /* Create Tcl command object */
    Tcl_CreateObjCommand(interp, namebuf, ModelObjCmd, (ClientData)ctx, model_delete);

    /* Return command name */
    Tcl_SetObjResult(interp, nameObj);
    return TCL_OK;
} catch (...) {
    return exception_error(interp);
}

/* Tcl command: ov::version */
static int OvVersionCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) {
    (void)cd;
    (void)objc;
    (void)objv;

    ov_version_t version;
    ov_status_e status = ov_get_openvino_version(&version);
    if (status != OK) {
        return SetOVError(interp, "Failed to get OpenVINO version", status);
    }

    Tcl_Obj *dict = Tcl_NewDictObj();
    Tcl_DictObjPut(interp, dict, Tcl_NewStringObj("build", -1),
                   Tcl_NewStringObj(version.buildNumber ? version.buildNumber : "", -1));
    Tcl_DictObjPut(interp, dict, Tcl_NewStringObj("description", -1),
                   Tcl_NewStringObj(version.description ? version.description : "", -1));

    ov_version_free(&version);

    Tcl_SetObjResult(interp, dict);
    return TCL_OK;
}

/* Tcl command: ov::devices */
static int OvDevicesCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) {
    (void)cd;
    (void)objc;
    (void)objv;

    /* Ensure core is initialized */
    if (init_core(interp) != TCL_OK) {
        return TCL_ERROR;
    }

    ov_available_devices_t devices;
    ov_status_e status = ov_core_get_available_devices(g_core, &devices);
    if (status != OK) {
        release_core();
        return SetOVError(interp, "Failed to get available devices", status);
    }

    Tcl_Obj *list = Tcl_NewListObj(0, NULL);
    for (size_t i = 0; i < devices.size; i++) {
        Tcl_ListObjAppendElement(interp, list,
                                 Tcl_NewStringObj(devices.devices[i], -1));
    }

    ov_available_devices_free(&devices);
    release_core();

    Tcl_SetObjResult(interp, list);
    return TCL_OK;
}

class WhisperRecognizer : public BatchRecognizer {
public:
    WhisperRecognizer(int rate, const std::string &path, const std::string &device,
                      const ov::AnyMap &properties, const ov::AnyMap &generation)
        : BatchRecognizer(rate, 16000), pipe_(path, device, properties), generation_(generation) {}

protected:
    void decode(const std::vector<float> &audio, std::string &text) override {
        ov::genai::WhisperDecodedResults res = pipe_.generate(audio, generation_);
        if (!res.texts.empty()) text = res.texts[0];
    }

private:
    ov::genai::WhisperPipeline pipe_;
    ov::AnyMap generation_;
};

/* Tcl command: ov::create_whisper_recognizer -path <dir> ?-rate -device -language -task -cache_dir?
 * NPU needs linux-npu-driver >= 1.39.1 with the compiler .so files next to
 * libze_intel_npu.so (see docs/npu-matrix-2026-11-28.md). */
static int OvCreateWhisperCmd(ClientData cd, Tcl_Interp *interp, int objc, Tcl_Obj *const objv[]) try {
    (void)cd;
    std::string path, device = "CPU", language = "en", task = "transcribe", cache_dir;
    int rate = 16000;
    const Option opts[] = {
        {"-path", OPT_STRING, &path},         {"-rate", OPT_INT, &rate},
        {"-device", OPT_STRING, &device},     {"-language", OPT_STRING, &language},
        {"-task", OPT_STRING, &task},         {"-cache_dir", OPT_STRING, &cache_dir},
    };
    if (parse_options(interp, objc, objv, 1, opts, 6) != TCL_OK) return TCL_ERROR;
    if (path.empty()) { Tcl_AppendResult(interp, "missing -path", NULL); return TCL_ERROR; }
    if (rate <= 0) { Tcl_AppendResult(interp, "invalid -rate", NULL); return TCL_ERROR; }
    if (device.empty()) device = "CPU";
    for (const char *file : {"openvino_encoder_model.xml", "openvino_decoder_model.xml"}) {
        if (!std::filesystem::exists(std::filesystem::path(path) / file)) {
            Tcl_AppendResult(interp, "missing ", file, " in ", path.c_str(), NULL);
            return TCL_ERROR;
        }
    }

    try {
        ov::AnyMap properties, generation;
        if (!cache_dir.empty()) properties.insert(ov::cache_dir(cache_dir));
        /* English-only (.en) models have no language/task tokens; passing them aborts generate. */
        if (!language.empty()) generation.insert(ov::genai::language(language));
        if (!task.empty()) generation.insert(ov::genai::task(task));
        return recognizer_command(interp, "ov_whisper",
            new WhisperRecognizer(rate, path, device, properties, generation));
    } catch (...) {
        Tcl_AppendResult(interp, "failed to load whisper model ", path.c_str(), ": ", NULL);
        return exception_error(interp);
    }
} catch (...) {
    return exception_error(interp);
}

} ;# end of ccode

critcl::cinit {
    /* Create package commands */
    Tcl_CreateObjCommand(interp, "ov::load_model", OvLoadModelCmd, NULL, NULL);
    Tcl_CreateObjCommand(interp, "ov::version", OvVersionCmd, NULL, NULL);
    Tcl_CreateObjCommand(interp, "ov::devices", OvDevicesCmd, NULL, NULL);
    Tcl_CreateObjCommand(interp, "ov::create_whisper_recognizer", OvCreateWhisperCmd, NULL, NULL);
} ""

# Procs defined in this file would exist only at build time.
critcl::tsources ov_procs.tcl

package provide ov 1.0
