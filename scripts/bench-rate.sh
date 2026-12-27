# bench-rate.sh: the throughput benchmark.sh takes from plbench's lines. Sourced, not run.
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
