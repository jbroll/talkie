CRITCL = /home/john/bin/critcl
NPU_LIB = /home/john/pkg/linux-npu-driver/build/lib

.PHONY: all clean test

all:
	$(CRITCL) -pkg ov.tcl

clean:
	rm -rf lib

test: all
	LD_LIBRARY_PATH=$(NPU_LIB) tclsh test_ov.tcl
