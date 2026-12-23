#!/bin/bash
# check-symbols.sh DIR - print each file in DIR that needs a newer glibc or libstdc++ than AlmaLinux 8 has, and exit 1
set -eu
command -v objdump >/dev/null || { echo "check-symbols.sh needs objdump" >&2; exit 1; }

# objdump complains about every file that is not a binary, and lists the versions a binary needs after "required from"
find "${1:?usage: check-symbols.sh DIR}" -type f -exec objdump -p {} + 2>/dev/null | awk '
    # A version without a number, such as GLIBC_ABI_DT_RELR, is a newer feature
    function number(version,  part) {
        if (version !~ /^[0-9]/) return 1e9
        split(version, part, "."); return part[1] * 1e6 + part[2] * 1e3 + part[3]
    }
    BEGIN { floor["GLIBC"] = "2.28"; floor["GLIBCXX"] = "3.4.25"; floor["CXXABI"] = "1.3.11" }
    / file format / { file = $0; sub(/: +file format .*/, "", file); files++; required = 0 }
    /^ *required from / { required = 1 }
    required && match($NF, /^(GLIBC|GLIBCXX|CXXABI)_/) {
        library = substr($NF, 1, RLENGTH - 1); needed = number(substr($NF, RLENGTH + 1))
        if (needed > number(floor[library]) && needed > highest[file, library]) {
            highest[file, library] = needed; above[file, library] = file ": " $NF
        }
    }
    END {
        for (i in above) { print above[i]; bad = 1 }
        if (!files) print "no binaries found"
        exit bad || !files
    }'
