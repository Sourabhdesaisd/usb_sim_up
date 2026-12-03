# USB 2.0 PHY UVM Verification Environment

This project verifies the USB 2.0 digital PHY at Low Speed (1.5 Mb/s), Full Speed (12 Mb/s) and High Speed (480 Mb/s). The UVM structure follows the uploaded UART testbench organization and uses an independent USB peer BFM, a wire-level reference decoder, a scoreboard, functional coverage and assertions.

## 1. Important update in this project

The project now uses the updated hierarchical RTL from `rtl_updated.zip` and the Rev 3.0 / CDR v8 interface.

**Compile the RTL using `sim/filelist.f` only.** The full RTL archive retains older flat files under `rtl/*.sv` as well as the updated source tree under `rtl/phy_top/`, `rtl/phy_tx/` and `rtl/phy_rx/`. These source trees contain duplicate module names. Do not compile all `rtl/**/*.sv` files using a wildcard.

The corrected filelist selects the new implementation with:

- `usb_cdr_top` in `rtl/phy_top/top_ls_fs_hs.sv`
- `usb_fs_ls_cdr_core` in `rtl/phy_rx/ls_fs_top.sv`
- `usb_hs_cdr` in `rtl/phy_rx/hs.sv`
- Updated `phy_top` in `rtl/phy_top/phy_top.sv`

The new top-level CDR interface has only `analog_d_plus` and `analog_d_minus`; the obsolete `analog_enable` and `analog_serial` connections have been removed from the testbench top.

## 2. Project structure

```text
usb_sim_up-main/
├── rtl/
│   ├── phy_top/       # package, CDR mux, TX/RX integration, PHY top
│   ├── phy_tx/        # TX bit enable, PISO, stuffer, NRZI, EOP, line mux
│   ├── phy_rx/        # RX datapath and LS/FS + HS CDR submodules
│   └── ...            # original RTL archive files; not all are in filelist.f
├── interface/        # UVM PHY interface and resolved USB bus interface
├── agents/
│   ├── sie_agent/     # SIE driver, monitor, sequencer and agent
│   └── usb_bus_agent/ # USB bus monitor and peer BFM agent
├── reference_model/  # Independent USB slave model
├── sequences/        # Reusable SIE packet sequences
├── env/              # Environment, scoreboard and coverage
├── assertions/       # SVA checks
├── tests/            # One separately registered test file per testplan ID
├── tb/               # UVM package and transaction types
├── top/              # tb_top and testbench-only bus routing
├── docs/             # USB spec, testplan and micro-architecture documents
└── sim/              # Xcelium filelist, Makefile and regression scripts
```

## 3. Testbench architecture

### SIE agent

Drives byte-wide `sie_data`, `sie_valid`, `sie_sop` and `sie_eop` according to the Rev 3.0 handshake. The monitor independently records accepted SIE bytes and creates expected TX packets. In loopback mode it also creates expected RX packets from the accepted TX transaction.

### USB bus agent / slave BFM

The peer BFM drives the resolved D+/D- bus for RX tests. It independently generates USB SYNC, NRZI data, bit stuffing, EOP and protocol faults. It does not call or instantiate DUT encoder/decoder logic.

### CDR and PHY loopback routing

The testbench resolves the DUT and peer drivers on `usb_bus_if`. The `analog_d_plus` and `analog_d_minus` inputs are connected to that bus when the peer drives or when PHY-14 enables loopback. During TX-only tests, they are held at the speed-specific idle state so TX traffic is not unintentionally echoed into RX.

### Scoreboard

The scoreboard compares:

- SIE-accepted TX bytes against an independent decode of the captured D+/D- waveform.
- Peer expected RX bytes against the DUT SIE RX observations.
- Payload length, each byte, packet markers and RX status flags.
- Actual D+/D- transition timing using asynchronous line-change timestamps.

The nominal symbol sampler is used only to reconstruct the bit stream; it is not used as the independent timing measurement. The scoreboard checks independent D+/D- transition timestamps, LS/FS consecutive and paired transition jitter, average source rate, and actual LS/FS EOP SE0 width. For HS, the digital checker does not claim analog eye, voltage, impedance or rise/fall compliance.

The RX monitor records `rx_sync_err` separately from `rx_align_err`; a sync-error pulse is an idle-time event and is not attached to an individual packet. Broken-SYNC tests use the separate sticky `sync_error_seen` monitor flag. Assertions check that SIE-facing RX outputs only change in `sie_clk_en` cycles.

## 4. CDR behavior checked

The testbench checks the CDR v8 behavioral contract:

| Speed | CDR behavior | Expected `cdr_strobe` |
|---|---|---|
| LS | Edge-resynchronized LS/FS core, OSR 320 | One clock pulse per 320 PHY clocks |
| FS | Edge-resynchronized LS/FS core, OSR 40 | One clock pulse per 40 PHY clocks |
| HS | 2-FF rising-edge synchronizer and falling-edge retimer | High every PHY clock while HS is selected |

CDR v8 has no lock output or lock FSM. PHY-05 therefore checks observable strobe cadence, reset behavior and restart/reacquisition; it does not depend on a nonexistent `cdr_locked` signal.

**HS architecture assumption:** CDR v8 describes the 480 MHz `clk` as locked to incoming HS data. The HS path is a 2-FF synchronizer plus a falling-edge retimer, not a phase-tracking CDR. PHY-14's TX-to-RX loopback uses the DUT's own clock and verifies synchronous integration; it does not, by itself, prove reception from an independently clocked peer at all ±500 ppm phase/frequency corners. HS analog eye, voltage, impedance and rise/fall compliance are outside digital RTL simulation. See `docs/MICROARCHITECTURE_ALIGNMENT.md`.

## 5. Compile and run with Xcelium 20.09

Run commands from `sim/`:

```bash
cd usb_sim_up-main/sim
make clean
make compile
```

Run the full-path three-speed test first:

```bash
make run TEST=usb_phy_full_path_speed_test SEED=1
```

Run directed tests:

```bash
make run TEST=usb_phy_reset_clock_mode_test SEED=1
make run TEST=usb_phy_tx_sie_protocol_test SEED=1
make run TEST=usb_phy_tx_encoding_test SEED=1
make run TEST=usb_phy_tx_eop_packet_test SEED=1
make run TEST=usb_phy_cdr_lock_recovery_test SEED=1
make run TEST=usb_phy_cdr_timing_stress_test SEED=1
make run TEST=usb_phy_rx_valid_packet_test SEED=1
make run TEST=usb_phy_rx_sync_guard_test SEED=1
make run TEST=usb_phy_rx_eop_line_fault_test SEED=1
make run TEST=usb_phy_rx_stuff_align_test SEED=1
make run TEST=usb_phy_rx_bus_reset_test SEED=1
make run TEST=usb_phy_rx_elastic_flow_test SEED=1
make run TEST=usb_phy_rx_elastic_overflow_test SEED=1
```

Run randomized tests:

```bash
make run TEST=usb_phy_tx_random_traffic_test SEED=10 USB_RANDOM_PKTS=1000
make run TEST=usb_phy_rx_random_packet_test SEED=20 USB_RANDOM_PKTS=1000
make run TEST=usb_phy_rx_random_fault_recovery_test SEED=30 USB_RANDOM_PKTS=500
make run TEST=usb_phy_cdr_random_timing_test SEED=40 USB_RANDOM_PKTS=500
make run TEST=usb_phy_elastic_random_stress_test SEED=50 USB_RANDOM_PKTS=1000
make run TEST=usb_phy_mixed_path_random_regression_test SEED=60 USB_RANDOM_PKTS=1000
```

Run the complete test list:

```bash
make regression
```

Or select one regression item through the Python runner:

```bash
python3 run_regression.py --test PHY-14 --seed 1 --random-packets 500
```

`Makefile`, `run_test.sh` and `run_regression.py` pass `-coverage all` and `-timescale 1ns/1ps` consistently. The regression runner reads classifications from `tests.f`, uses deterministic incrementing seeds and writes `regression_summary.txt`.

## 6. Testplan IDs

The project retains the testplan IDs present in the uploaded workbook: PHY-01 through PHY-14 and PHY-16 through PHY-34. PHY-15 is not present in the source testplan and has not been invented. Each populated testplan ID has a separately registered UVM test class/file.

PHY-22 through PHY-25 are interface/architecture gap tests. They must be reported as blocked when the corresponding documented top-level controls are absent; they are not functional passes. PHY-33 is an intentional negative assertion test.

## 7. Debug workflow

1. Check `compile.log` for Xcelium compile/elaboration errors.
2. Check the selected `<TEST>.log` for `UVM_ERROR`, `UVM_FATAL`, timeout and scoreboard comparison rows.
3. For TX failures, inspect `dp`, `dm`, `tx_valid`, SIE handshake, the sampled symbol stream and independently timestamped D+/D- transitions.
4. For RX failures, inspect `analog_d_plus`, `analog_d_minus`, CDR outputs, `recovered_bit_clk`, SYNC/EOP pulses, RX controller byte stream and SIE outputs.
5. For HS failures specifically, inspect `dut.dut_cdr.hs_dp_out`, `hs_dm_out`, `hs_strobe`, `dut.d_plus`, `dut.d_minus`, `dut.recovered_bit_clk`, `dut.dut_rx.sop_det`, `ctl_active`, `ctl_valid` and `ctl_data`.

The exact updated RTL / testbench mapping and source-selection notes are in `docs/MICROARCHITECTURE_ALIGNMENT.md`.

## 8. Verification policy and limitations

- Functional DUT RTL is included unchanged from the supplied updated RTL archive.
- All fixes in this package are in the testbench, compile filelist, bus routing, monitor, scoreboard or scripts.
- A failed DUT check must remain visible; the scoreboard is not weakened to obtain a pass.
- Digital RTL simulation does not establish analog electrical compliance such as voltage levels, output impedance, eye masks or rise/fall times.
- This workspace does not contain Cadence Xcelium. The project has been statically reviewed, but the final compile/elaboration and functional regressions must be executed in the user's Xcelium environment.
