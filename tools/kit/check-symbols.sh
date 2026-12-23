#!/bin/bash
# check-symbols.sh DIR - print each file in DIR that needs a newer glibc or libstdc++ than AlmaLinux 8 has, and exit 1.
# A file that cannot be checked fails too.
set -euo pipefail
dir=${1:?usage: check-symbols.sh DIR}
command -v objdump >/dev/null || { echo "check-symbols.sh needs objdump" >&2; exit 1; }

binaries=0
bad=0
fail() { echo "$1"; bad=1; }

while IFS= read -r -d '' file; do
    magic=$(head -c 4 "$file" 2>/dev/null | tr -d '\0') || { fail "$file: cannot be read"; continue; }
    [ "$magic" = $'\x7fELF' ] || continue
    binaries=1
    # objdump may only warn about a damaged file
    problem=$(objdump -p "$file" 2>&1 >/dev/null) && [ -z "$problem" ] || { fail "$file: objdump: ${problem##*: }"; continue; }
    # The versions a binary needs are listed after "required from"
    objdump -p "$file" | awk -v file="$file" '
        # A version without a number, such as GLIBC_ABI_DT_RELR, is a newer feature
        function number(version,  part) {
            if (version !~ /^[0-9]/) return 1e9
            split(version, part, "."); return part[1] * 1e6 + part[2] * 1e3 + part[3]
        }
        BEGIN { floor["GLIBC"] = "2.28"; floor["GLIBCXX"] = "3.4.25"; floor["CXXABI"] = "1.3.11" }
        /^ *required from / { required = 1 }
        required && match($NF, /^(GLIBC|GLIBCXX|CXXABI)_/) {
            library = substr($NF, 1, RLENGTH - 1); needed = number(substr($NF, RLENGTH + 1))
            if (needed > number(floor[library]) && needed > highest[library]) {
                highest[library] = needed; above[library] = $NF
            }
        }
        END { for (library in above) { print file ": " above[library]; bad = 1 }; exit bad }' || bad=1
done < <(find "$dir" -type f -print0)
wait $! || fail "$dir: find could not list every file"
[ $binaries = 1 ] || fail "$dir: no binaries found"
exit $bad
