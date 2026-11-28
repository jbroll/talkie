# Simple Makefile for genai package (OpenVINO GenAI Whisper binding).
# Runtime-loaded with dlopen: links only -ldl, no OpenVINO headers needed.

.PHONY: all clean

CRITCL = /home/john/bin/critcl

all:
	$(CRITCL) -pkg genai.tcl

clean:
	rm -rf lib
