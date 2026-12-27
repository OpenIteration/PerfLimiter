# bench-rate.sh: what benchmark.sh and verify.sh take from the lines of plbench and `plctl watch`. Sourced, not run.
#
#   rate_of <cpu|gpu|compile|video> <plbench output> <settle> <until>
#
# Averages the lines after the first <settle> up to line <until>, as JSON fields.
rate_of() {
  case $1 in
    compile|video)
      local unit=files/s; [ "$1" = video ] && unit=frames/s
      sed -nE 's/^t= *[0-9]+s +(compile|render)= *([0-9.]+) .*/\2/p' "$2" |
        awk -v s="$3" -v e="$4" -v u="$unit" 'NR>s && NR<=e { r+=$1; n++ } END { if (!n) n = 1; printf "\"rate\":%.1f,\"unit\":\"%s\"", r/n, u }';;
    *)
      sed -E 's/.*cpu= *([0-9.]+).*gpu= *([0-9.]+).*/\1 \2/' "$2" |
        awk -v s="$3" -v e="$4" 'NR>s && NR<=e { c+=$1; g+=$2; n++ } END { printf "\"cpu_mops\":%.0f,\"gpu_gflops\":%.0f", c/n, g/n }';;
  esac
}

# For awk over `plctl watch`: add(column) for each line, mean(column) at the end. "~" before an estimate is
# taken off (awk would read "~12.0" as 0) and "-", a figure that was not read, is left out of the average.
# A column without any reading gives 0.
WATCH_AWK='
  function add(i,  v) { v = $i; sub(/^~/, "", v); if (v != "-") { sum[i] += v; seen[i]++ } }
  function mean(i) { return seen[i] ? sum[i] / seen[i] : 0 }'

#   watch_json <plctl watch output>      averages as JSON fields, nothing without a line
# A cap of "?" (plctl could not tell) is no number, so like "none" it gives null.
watch_json() {
  awk "$WATCH_AWK"'
    NR>1 && $1 ~ /s$/ { n++; add(2); add(4); add(5); add(6); add(11); add(12); add(13); if ($7 != "none" && $7 != "?") cap = $7 }
    END { if (!n) exit; printf "\"cpu_pct\":%.1f,\"cpu_w\":%.2f,\"gpu_pct\":%.1f,\"gpu_w\":%.2f,\"cap_w\":%s,\"soc_c\":%.1f,\"chip_w\":%.2f,\"mac_w\":%.2f",
                    mean(2), mean(4), mean(5), mean(6), (cap==""?"null":cap), mean(11), mean(12), mean(13) }' "$1"
}

#   watch_line <plctl watch output>      the same for people: CPU%, cores, CPU W, GPU%, GPU W, cap, chip W, Mac W
watch_line() {
  awk "$WATCH_AWK"'
    NR>1 && $1 ~ /s$/ { n++; add(2); add(3); add(4); add(5); add(6); add(12); add(13); cap = $7 }
    END { if (n) printf "cpu=%5.1f%% (%4.1f cores) cpuW=%5.1f  gpu=%5.1f%% gpuW=%5.1f cap=%-5s chipW=%5.1f macW=%5.1f",
                        mean(2), mean(3), mean(4), mean(5), mean(6), cap, mean(12), mean(13) }' "$1"
}
