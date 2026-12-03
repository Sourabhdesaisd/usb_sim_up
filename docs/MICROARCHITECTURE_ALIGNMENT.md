# Updated RTL / UVM Integration Review

## Source set selected for simulation

The latest `rtl_updated.zip` contains two generations of RTL files:

- Legacy flat files directly under `rtl/` (for example `rtl/top.sv`, `rtl/phy_top.sv`, and `rtl/phy_tx_top.sv`).
- The updated hierarchical Rev 3.0 implementation under `rtl/phy_top/`, `rtl/phy_tx/`, and `rtl/phy_rx/`.

These files include duplicate module names. They must not be wildcard-compiled together.

The corrected `sim/filelist.f` explicitly compiles the updated hierarchical implementation only:

- `rtl/phy_top/pkg.sv`
- TX modules from `rtl/phy_tx/` and `rtl/phy_top/phy_tx_top.sv`
- RX modules from `rtl/phy_rx/` and `rtl/phy_top/phy_rx_top.sv`
- LS/FS CDR modules from `rtl/phy_rx/`
- HS retimer from `rtl/phy_rx/hs.sv`
- CDR mux/top from `rtl/phy_top/top_ls_fs_hs.sv`
- Integration top from `rtl/phy_top/phy_top.sv`
- `rtl/phy_top/usb_clk_div.sv`

## CDR v8 check

The updated source set now contains the required `usb_cdr_top` with both branches:

- LS/FS: `usb_fs_ls_cdr_core`, OSR 320 for LS and 40 for FS, edge-resynchronised phase counter, centre sampling and one-cycle `cdr_strobe` per bit.
- HS: `usb_hs_cdr`, two-flop rising-edge synchronizer, falling-edge resampling, and `cdr_strobe` asserted every clock while enabled.
- `usb_cdr_top` selects HS outputs when `speed == 2'b10`; otherwise it selects LS/FS outputs.

This is materially different from the legacy flat `rtl/top.sv`, which contained an LS/FS-only CDR and disabled its CDR when HS was selected. The old conclusion from the previous run log remains applicable to that legacy source set, but it does not describe the new hierarchical source set.

### Comment-only discrepancy

The comment in `rtl/phy_top/top_ls_fs_hs.sv` says speed `0 = FS, 1 = LS`, and the comment in `rtl/phy_rx/ls_fs_top.sv` also describes the old encoding. The actual logic uses `USB_LS = 2'd0` and `USB_FS = 2'd1`, matching `usb_phy_pkg` and CDR v8. No RTL change was made; the comment discrepancy is recorded for the RTL owner.

## PHY Rev 3.0 top-level interface

The updated `rtl/phy_top/phy_top.sv` exposes:

- `analog_d_plus`
- `analog_d_minus`

It does **not** expose the legacy `analog_enable` or `analog_serial` ports. The corrected `top/tb_top.sv` no longer connects those obsolete ports.

The testbench connects the resolved two-driver bus to the two analog inputs when:

- the external USB peer BFM is driving (`bus_if.device_oe`), or
- the TX-to-RX loopback test enables `phy_if.loopback_enable`.

For TX-only tests, the CDR inputs are held at the idle line state for the selected speed, preventing the DUT from receiving its own TX traffic unintentionally. This is testbench routing only; no functional DUT RTL was changed.

## Full-path HS diagnosis

The previous PHY-14 log was produced with the legacy flat source list. It showed TX passing at LS/FS/HS and RX passing at LS/FS but timing out at HS. The updated RTL source set includes the HS retimer, so the previous log cannot be used to judge this updated source set.

The corrected testbench filelist now selects the updated CDR. After Xcelium recompilation, PHY-14 must be rerun to determine whether HS RX passes. If it still fails, inspect in order:

1. `dut.dut_cdr.hs_strobe` / `dut.recovered_bit_clk`: high every clock in HS.
2. `dut.dut_cdr.hs_dp_out` and `dut.dut_cdr.hs_dm_out`: delayed line samples from the falling-edge retimer.
3. `dut.d_plus` / `dut.d_minus`: selected CDR outputs delivered to RX.
4. `dut.dut_rx.sop_det`, `eop_det`, `ctl_active`, `ctl_valid`, and `ctl_data`.
5. `phy_if.RxActive`, `RxValid`, `DataOut`, `rx_sop`, `rx_eop`, `RxError`.

Do not create a testbench-generated HS strobe. The verification checks the public CDR-to-RX contract and reports a real DUT failure if the retimer does not meet it.

## TX timing checker correction

The previous bus monitor captured line symbols at a loop cadence derived from the expected bit period and then reported those sample timestamps as measured TX symbol timing. That sampling cadence cannot independently prove transmitter timing.

The corrected bus monitor now has two distinct capture mechanisms:

- Nominal bit-rate sampling, used only to reconstruct the serial symbols for independent USB wire decoding.
- Asynchronous D+/D- transition-event capture, used for actual transition timing/jitter checks.

The scoreboard checks LS/FS consecutive-transition jitter against USB 2.0 Section 7.1.13.1.1 (±25 ns LS and ±2 ns FS), paired-transition jitter (±10 ns LS and ±1 ns FS), and source-rate accuracy. Because this RTL is a high-speed-capable PHY, the TX rate check uses ±500 ppm at all supported speeds as required by USB 2.0 Section 7.1.11 for high-speed-capable functions. HS checks the digital transition grid and ±500 ppm logical rate; analog HS eye-pattern, amplitude, impedance and rise/fall compliance remain outside a pure RTL digital simulation.

## Verification-only policy

- The new RTL archive is copied unchanged into `rtl/`.
- The UVM testbench, interfaces, source list, monitor, scoreboard and scripts are the only edited files.
- No functional DUT RTL was modified to force PHY-14 to pass.
- A clean Xcelium compile and PHY-14 rerun are still required in the user's Cadence environment; this workspace has no `xrun` executable.


## Additional verification-quality fixes

- The selected `usb_sie_clk_gen` source is now `rtl/phy_top/usb_clk_div.sv` from the updated RTL archive, not the legacy flat copy.
- The SIE monitor records `rx_sync_err` as a separate sticky idle-time event; it is not misclassified as `rx_align_err` or attached to an individual packet. Packet comparisons check packet-scoped flags and bus-reset status; broken-SYNC tests inspect the separate `sync_error_seen` monitor flag.
- The SVA module checks that all SIE-facing RX data, qualifiers and optional status outputs remain stable outside `sie_clk_en`, that `RxError` is only asserted while `RxActive` is high, and that speed remains stable while RX is active.
- The TX scoreboard additionally measures the actual LS/FS EOP SE0 width from asynchronous pad transitions: FS 160..175 ns and LS 1.25..1.50 us per USB 2.0 Section 7.1.13.2.1. This is a digital timing check, not analog crossover compliance.


## HS clocking assumption and compliance boundary

CDR v8 explicitly defines the HS branch as a two-flop synchronizer plus falling-edge retimer, with no phase detector, loop filter, NCO or phase-tracking loop. Its timing overview assumes the 480 MHz `clk` is locked to the incoming HS data. The HS retimer therefore provides fixed latency and a valid sample every clock; it does not, by itself, prove reception of an arbitrary independent peer clock with frequency offset or phase drift.

PHY-14 TX-to-RX loopback uses the DUT's own 480 MHz transmitter clock on the resolved bus. It verifies the new CDR mux, HS retimer, RX datapath and elastic-buffer integration for that synchronous case. It is not a substitute for a test with an independently clocked HS peer at the USB 2.0 tolerance limits. Any external-peer HS tolerance requirement beyond the clock-lock assumption must be reviewed as an architecture requirement and tested with the intended clock relationship.

Digital RTL checks also do not establish HS analog eye-mask, differential amplitude, termination impedance, common-mode, or rise/fall compliance. Those require an electrical/analog model or compliance measurement.
