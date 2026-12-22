# Simple Makefile for sherpa-onnx package

.PHONY: all clean test

CRITCL = /home/john/bin/critcl

all:
	$(CRITCL) -pkg sherpa.tcl

clean:
	rm -rf lib

test: all
	tclsh tests/sherpa.test
