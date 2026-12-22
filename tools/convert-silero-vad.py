#!/usr/bin/env python3
"""Extract Silero VAD's 16 kHz network, with fixed input sizes, for OpenVINO.

usage: convert-silero-vad.py silero_vad_op18_ifless.onnx silero_vad_16k.xml

The published model picks its 16 kHz or 8 kHz network with an If node on the
"sr" input, and the NPU compiler accepts neither If nor open-ended shapes.
"""
import sys

import openvino as ov

CONTEXT = 64  # samples kept from the previous window
WINDOW = 512


def extract_16k(source):
    model = ov.Core().read_model(source)
    model.reshape({"input": [1, CONTEXT + WINDOW], "state": [2, 1, 128]})
    switch = next(op for op in model.get_ops() if op.get_type_name() == "If")
    then = switch.get_function(0)  # sr == 16000

    body_params, params = then.get_parameters(), {}
    for desc in switch.get_input_descriptions(0):
        name = switch.input_value(desc.input_index).get_node().get_friendly_name()
        param = body_params[desc.body_parameter_index]
        if name in params:
            param.output(0).replace(params[name].output(0))
        else:
            param.set_friendly_name(name)
            params[name] = param

    results = {d.output_index: then.get_results()[d.body_value_index]
               for d in switch.get_output_descriptions(0)}
    network = ov.Model([results[0], results[1]], [params["input"], params["state"]], "silero_vad_16k")
    for port, name in zip(network.inputs + network.outputs, ("input", "state", "output", "stateN")):
        port.get_tensor().set_names({name})
    network.validate_nodes_and_infer_types()
    return network


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    ov.save_model(extract_16k(sys.argv[1]), sys.argv[2], compress_to_fp16=False)
