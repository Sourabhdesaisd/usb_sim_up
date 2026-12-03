# PHY-14 Updated RTL / Testbench Root-Cause Review

## Conclusion

The latest updated RTL includes a valid HS CDR retimer path. The previous PHY-14 timeout was produced by a simulation setup that selected the legacy flat RTL filelist, not by the updated hierarchical source tree. The updated testbench ZIP itself also still had an old flat `filelist.f` and a `tb_top.sv` instance map with legacy CDR ports. Both have now been corrected in this package.

## Evidence in the updated RTL

1. `rtl/phy_top/phy_top.sv` instantiates `usb_cdr_top` and connects `analog_d_plus` / `analog_d_minus` to its D+/D- inputs.
2. `rtl/phy_top/top_ls_fs_hs.sv` instantiates both `usb_fs_ls_cdr_core` and `usb_hs_cdr`, selecting the HS outputs when `speed == 2'b10`.
3. `rtl/phy_rx/hs.sv` implements a two-flop rising-edge synchronizer followed by falling-edge data resampling; `cdr_strobe` is asserted when HS is enabled.
4. The package speed encoding in `rtl/phy_top/pkg.sv` is LS=00, FS=01, HS=10. The core logic uses those same constants.

The previous log therefore does not show the updated HS retimer running: the prior flat filelist included `rtl/top.sv`, which is the legacy CDR source. The corrected filelist compiles the new nested source set and deliberately excludes duplicate legacy module files.

## Testbench issues corrected

### Old top-level port map

The old TB connected `analog_enable` and `analog_serial`, which are absent from the updated PHY Rev 3.0 `phy_top` port list. The corrected top connects only the two analog line inputs. It uses a testbench-only mux to route the resolved bus into RX for external peer traffic and explicit loopback, while holding the CDR input at speed-specific idle for TX-only tests.

### Old RTL file selection

The old `sim/filelist.f` referenced flat legacy files. The corrected list explicitly selects:

- `rtl/phy_top/pkg.sv`
- `rtl/phy_tx/*` sources
- `rtl/phy_rx/*` sources
- `rtl/phy_top/phy_tx_top.sv`
- `rtl/phy_top/phy_rx_top.sv`
- `rtl/phy_top/top_ls_fs_hs.sv`
- `rtl/phy_top/phy_top.sv`
- `rtl/phy_top/usb_clk_div.sv`

The complete RTL archive retains both generations; compiling both creates duplicate module definitions. Use only the corrected filelist.

### Self-referential TX timing measurement

The previous bus monitor sampled symbols every number of clocks calculated from the expected bit period. Its timestamps therefore proved the monitor cadence, not the actual output edge timing. The corrected monitor keeps a nominal bit sampler only for wire decoding and adds an asynchronous D+/D- event monitor. The scoreboard uses those actual line-transition timestamps for transition jitter and rate checks.

LS/FS jitter checks include both consecutive and paired transitions per USB 2.0 Section 7.1.13.1.1. The TX rate checker applies ±500 ppm at all speeds because this PHY supports HS and is therefore treated as a high-speed-capable function under Section 7.1.11. HS electrical eye-mask compliance is not claimed by this digital checker.

## RTL review notes

- The comments in `rtl/phy_top/top_ls_fs_hs.sv` and `rtl/phy_rx/ls_fs_top.sv` describe the LS/FS speed encodings in reverse. The actual `USB_LS=2'd0`, `USB_FS=2'd1` logic agrees with the package and CDR v8; this is a documentation/comment issue only. No DUT RTL was changed.
- `phy_top` keeps `rx_eb_overflow` internal. The testbench observes this internal optional status for coverage and scoreboard checks, as described by the Rev 3.0 integration architecture.
- The HS CDR adds a fixed synchronizer/retimer latency. RX sampling is driven by the CDR strobe, so the RX decoder should consume the retimed output; the testbench does not add a compensating fake clock or bypass the CDR.

## Verification status

Static checks performed on the corrected package:

- all paths in `sim/filelist.f` exist;
- the selected source list contains each required module exactly once;
- both CDR branches and the updated integration top are selected;
- no legacy `analog_enable` / `analog_serial` port connection remains;
- the updated top-level port map is aligned with the supplied PHY Rev 3.0 module;
- Python regression script syntax is valid.

Cadence Xcelium is not installed in this workspace. Consequently, this package has not been compiled or simulated here. The next required action is to run `make clean`, `make compile`, then `make run TEST=usb_phy_full_path_speed_test SEED=1` in the user's Xcelium 20.09 environment. Any remaining HS RX timeout after this corrected source selection must be investigated as a real datapath integration/RTL issue or a separate testbench stimulus/monitor defect, using the CDR and RX internal signals listed in `MICROARCHITECTURE_ALIGNMENT.md`.


## Additional verification-quality fixes

- The selected `usb_sie_clk_gen` source is now `rtl/phy_top/usb_clk_div.sv` from the updated RTL archive, not the legacy flat copy.
- The SIE monitor records `rx_sync_err` as a separate sticky idle-time event; it is not misclassified as `rx_align_err` or attached to an individual packet. Packet comparisons check packet-scoped flags and bus-reset status; broken-SYNC tests inspect the separate `sync_error_seen` monitor flag.
- The SVA module checks that all SIE-facing RX data, qualifiers and optional status outputs remain stable outside `sie_clk_en`, that `RxError` is only asserted while `RxActive` is high, and that speed remains stable while RX is active.
- The TX scoreboard additionally measures the actual LS/FS EOP SE0 width from asynchronous pad transitions: FS 160..175 ns and LS 1.25..1.50 us per USB 2.0 Section 7.1.13.2.1. This is a digital timing check, not analog crossover compliance.


## HS clocking assumption and compliance boundary

CDR v8 explicitly defines the HS branch as a two-flop synchronizer plus falling-edge retimer, with no phase detector, loop filter, NCO or phase-tracking loop. Its timing overview assumes the 480 MHz `clk` is locked to the incoming HS data. The HS retimer therefore provides fixed latency and a valid sample every clock; it does not, by itself, prove reception of an arbitrary independent peer clock with frequency offset or phase drift.

PHY-14 TX-to-RX loopback uses the DUT's own 480 MHz transmitter clock on the resolved bus. It verifies the new CDR mux, HS retimer, RX datapath and elastic-buffer integration for that synchronous case. It is not a substitute for a test with an independently clocked HS peer at the USB 2.0 tolerance limits. Any external-peer HS tolerance requirement beyond the clock-lock assumption must be reviewed as an architecture requirement and tested with the intended clock relationship.

Digital RTL checks also do not establish HS analog eye-mask, differential amplitude, termination impedance, common-mode, or rise/fall compliance. Those require an electrical/analog model or compliance measurement.
