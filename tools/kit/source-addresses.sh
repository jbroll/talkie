#!/bin/bash
# source-addresses.sh SOURCES - where the source of each component in sources.txt can be fetched
cat <<END
Where the source code of what Talkie includes, or was built with, can be fetched.
An address that ends in .whl or .tar.bz2 is the release package that the libraries were taken from.
The source of the openvino packages is at https://github.com/openvinotoolkit

END
sed -nE \
    -e 's#^licenses/##' \
    -e 's#https://raw\.githubusercontent\.com/([^/]+/[^/]+)/([^/]+)/\S+#https://github.com/\1/tree/\2#' \
    -e 's#/-/raw/([^/]+)/\S+#/-/tree/\1#' \
    -e 's#^(\S+)\s+(\S+)\s+(https:\S+)\s.*#\1 \2\n    \3#p' "$1"
