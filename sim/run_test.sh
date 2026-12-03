#!/usr/bin/env bash
set -euo pipefail

TEST_NAME="${1:-usb_phy_reset_clock_mode_test}"
SEED="${2:-1}"
RANDOM_PKTS="${USB_RANDOM_PKTS:-500}"

if ! command -v xrun >/dev/null 2>&1; then
  echo "ERROR: Cadence Xcelium xrun is not in PATH." >&2
  exit 127
fi

xrun -64bit -uvm -sv -access +rwc -coverage all -timescale 1ns/1ps \
  -f filelist.f -top tb_top \
  +UVM_TESTNAME="${TEST_NAME}" \
  -svseed "${SEED}" \
  +USB_RANDOM_PKTS="${RANDOM_PKTS}" \
  -l "${TEST_NAME}.log"
