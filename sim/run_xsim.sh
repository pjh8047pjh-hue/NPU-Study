#!/usr/bin/env bash
set -euo pipefail

SIM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SIM_DIR"

if [[ -n "${XILINX_VIVADO:-}" && -f "${XILINX_VIVADO}/settings64.sh" ]]; then
  # xsimk needs Vivado's runtime libraries, not just Vivado's bin directory in PATH.
  source "${XILINX_VIVADO}/settings64.sh"
elif [[ -f /tools/Xilinx/Vivado/2023.2/settings64.sh ]]; then
  source /tools/Xilinx/Vivado/2023.2/settings64.sh
fi

if [[ -n "${XILINX_VIVADO:-}" && -d "${XILINX_VIVADO}/lib/lnx64.o" ]]; then
  export LD_LIBRARY_PATH="${XILINX_VIVADO}/lib/lnx64.o/Ubuntu:${XILINX_VIVADO}/lib/lnx64.o:${LD_LIBRARY_PATH:-}"
fi

if ! command -v xvlog >/dev/null 2>&1 || ! command -v xelab >/dev/null 2>&1 || ! command -v xsim >/dev/null 2>&1; then
  echo "Vivado simulator commands are not in PATH."
  echo "Source Vivado first, for example: source /path/to/Vivado/<version>/settings64.sh"
  exit 1
fi

for digit in {0..9}; do
  dataset_file="../data/mnist_digits_0_to_9/digit_${digit}_binary.txt"
  if [[ ! -f "$dataset_file" ]]; then
    echo "Missing dataset file: $dataset_file"
    exit 1
  fi
done

if [[ ! -f ../data/model/lut/sigContent.mif ]]; then
  echo "[warn] Missing ../data/model/lut/sigContent.mif"
  echo "[warn] Populate ../data/model/{lut,weights,bias} with pretrained .mif files before trusting inference results."
fi

run_xsimk_fallback() {
  local kernel="xsim.dir/tb_npu_top_sim/xsimk"
  local fallback_log="xsimk_fallback.log"
  local saw_elaboration=0
  local saw_complete=0
  local xsimk_pid

  if [[ ! -x "$kernel" ]]; then
    echo "Missing xsim kernel: $kernel"
    return 1
  fi

  echo "[info] xsim frontend failed; running snapshot directly through xsimk."
  : > "$fallback_log"

  coproc XSIMK_PROC { "$kernel"; }
  xsimk_pid="${XSIMK_PROC_PID:-}"

  while IFS= read -r line <&"${XSIMK_PROC[0]}"; do
    printf '%s\n' "$line" >> "$fallback_log"

    if [[ "$saw_elaboration" != 1 && "$line" == *"=elaboration-done"* ]]; then
      saw_elaboration=1
      echo "[info] xsimk elaboration complete; continuing simulation."
      printf '%s\n' "-exec-continue" >&"${XSIMK_PROC[1]}" || true
    fi

    if [[ "$saw_complete" != 1 && ( "$line" == *"run-complete"* || "$line" == *"reason=\"finish\""* ) ]]; then
      saw_complete=1
      echo "[info] xsimk reported simulation finish."
      printf '%s\n' "-gdb-exit" >&"${XSIMK_PROC[1]}" || true
    fi

    if [[ "$line" == *"^exit"* ]]; then
      break
    fi
  done

  if [[ -n "$xsimk_pid" ]]; then
    wait "$xsimk_pid" || true
  fi

  if [[ "$saw_elaboration" != 1 ]]; then
    echo "xsimk did not report elaboration-done."
    echo "See $fallback_log for raw xsimk output."
    return 1
  fi

  if [[ "$saw_complete" != 1 ]]; then
    echo "xsimk did not report simulation finish."
    echo "See $fallback_log for raw xsimk output."
    return 1
  fi

  if [[ -f tb_results.log ]]; then
    echo
    echo "[info] Testbench result log:"
    cat tb_results.log
  fi
}

xvlog -sv -i ../rtl -f filelist.f
xelab TB_NPU_Top -s tb_npu_top_sim

if [[ "${1:-}" == "--gui" ]]; then
  xsim tb_npu_top_sim -gui
else
  xsim_status=0
  xsim tb_npu_top_sim -tclbatch run_all.tcl || xsim_status=$?

  if [[ "$xsim_status" != 0 ]] || grep -q "unexpected exception" xsim.log; then
    run_xsimk_fallback
  elif [[ -f xsim.log ]] && grep -q "ERROR:" xsim.log; then
    echo "xsim reported errors. See sim/xsim.log for details."
    exit 1
  fi
fi
