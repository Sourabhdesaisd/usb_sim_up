# Updated USB 2.0 PHY Rev 3.0 source set.
# IMPORTANT: compile only this hierarchical RTL set. The RTL drop also retains
# legacy flat files at ../rtl/*.sv; do not compile those alongside this set because
# they contain duplicate module names and the older CDR implementation.

-incdir ../rtl
-incdir ../rtl/phy_top
-incdir ../rtl/phy_tx
-incdir ../rtl/phy_rx
-incdir ../interface
-incdir ../tb
-incdir ../agents/sie_agent
-incdir ../agents/usb_bus_agent
-incdir ../reference_model
-incdir ../env
-incdir ../sequences
-incdir ../tests
-incdir ../assertions

# Package first
../rtl/phy_top/pkg.sv

# TX datapath: direct SIE-to-PISO implementation
../rtl/phy_tx/bit_enable.sv
../rtl/phy_tx/piso.sv
../rtl/phy_tx/bit_stuffer.sv
../rtl/phy_tx/nrzi_encoder.sv
../rtl/phy_tx/tx_data_line_state_converter.sv
../rtl/phy_tx/eop.sv
../rtl/phy_tx/tx_phy_mux.sv
../rtl/phy_top/phy_tx_top.sv

# RX datapath and CDR building blocks
../rtl/phy_rx/line_state_detector.sv
../rtl/phy_rx/bus_reset.sv
../rtl/phy_rx/sync_eop_detector.sv
../rtl/phy_rx/rx_ctrl.sv
../rtl/phy_rx/nrzi_decoder.sv
../rtl/phy_rx/bit_unstuffer.sv
../rtl/phy_rx/sipo.sv
../rtl/phy_rx/usb_elbuffer.sv
../rtl/phy_top/phy_rx_top.sv

# LS/FS edge-resynchronised CDR and HS retimer
../rtl/phy_rx/sync_deglitch.sv
../rtl/phy_rx/err.sv
../rtl/phy_rx/phase_acc.sv
../rtl/phy_rx/over.sv
../rtl/phy_rx/ls_fs_top.sv
../rtl/phy_rx/hs.sv
../rtl/phy_top/top_ls_fs_hs.sv

# Rev 3.0 integration top and SIE clock enable generator
../rtl/phy_top/phy_top.sv
../rtl/phy_top/usb_clk_div.sv

# Verification interfaces, package, assertions and top
../interface/usb_phy_if.sv
../interface/usb_bus_if.sv
../tb/usb_phy_tb_pkg.sv
../assertions/usb_phy_sva.sv
../top/tb_top.sv
