# Run from this sim directory: xrun -64bit -uvm -sv -f filelist.f -top tb_top
-incdir ../rtl
-incdir ../interface
-incdir ../tb
-incdir ../agents/sie_agent
-incdir ../agents/usb_bus_agent
-incdir ../reference_model
-incdir ../env
-incdir ../sequences
-incdir ../tests
../rtl/pkg.sv
../rtl/bit_enable.sv
../rtl/piso.sv
../rtl/bit_stuffer.sv
../rtl/nrzi_encoder.sv
../rtl/tx_data_line_state_converter.sv
../rtl/eop.sv
../rtl/tx_phy_mux.sv
../rtl/phy_tx_top.sv
../rtl/line_state_detector.sv
../rtl/bus_reset.sv
../rtl/sync_deglitch.sv
../rtl/oversampler.sv
../rtl/edge_err_detection.sv
../rtl/loop_filter.sv
../rtl/phase_acc.sv
../rtl/sampler.sv
../rtl/FSM.sv
../rtl/top.sv
../rtl/nrzi_decoder.sv
../rtl/bit_unstuffer.sv
../rtl/sipo.sv
../rtl/sync_eop_detector.sv
../rtl/rx_ctrl.sv
../rtl/usb_rx_elastic_buffer.sv
../rtl/phy_rx_top.sv
../rtl/phy_top.sv
../rtl/usb_sie_clk_gen.sv
../interface/usb_phy_if.sv
../interface/usb_bus_if.sv
../tb/usb_phy_tb_pkg.sv
../assertions/usb_phy_sva.sv
../top/tb_top.sv
