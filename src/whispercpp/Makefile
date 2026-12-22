# Simple Makefile for whispercpp package

.PHONY: all clean test

CRITCL = /home/john/bin/critcl

all:
	$(CRITCL) -pkg whispercpp.tcl

clean:
	rm -rf lib

test: all
	tclsh tests/whispercpp.test
