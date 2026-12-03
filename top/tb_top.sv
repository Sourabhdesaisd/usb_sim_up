`timescale 1ns/1ps

module tb_top;
  import uvm_pkg::*;
  import usb_phy_pkg::*;
  import usb_phy_tb_pkg::*;
  `include "uvm_macros.svh"

  localparam int WIDTH   = 8;
  localparam int CLK_HZ  = 480_000_000;
  localparam int SIE_DIV = 8;

  logic clk = 1'b0;
  logic sie_clk_unused;
  logic raw_sie_clk_en;
  logic rx_bus_route_enable;
  logic idle_dp;
  logic idle_dm;

  // 480 MHz PHY clock. The filelist/run scripts also set Xcelium's global
  // precision to 1 ps so the fractional half-period is not rounded to 1 ns.
  always #1.041666667 clk = ~clk;

  usb_phy_if #(.WIDTH(WIDTH)) phy_if(clk);
  usb_bus_if bus_if(clk);

  usb_sie_clk_gen #(.DIV(SIE_DIV)) u_sie_clk_gen (
    .clk        (clk),
    .rst_n      (phy_if.rst_n),
    .sie_clk    (sie_clk_unused),
    .sie_clk_en (raw_sie_clk_en)
  );

  // SIE clock enable is gated only for verification scenarios that test
  // elastic-buffer backpressure. Normal traffic keeps the gate enabled.
  assign phy_if.sie_clk_en = raw_sie_clk_en & phy_if.sie_clk_gate;

  // Resolved two-driver USB bus: DUT TX or external peer BFM.
  assign bus_if.rst_n        = phy_if.rst_n;
  assign bus_if.usb_speed    = phy_if.usb_speed;
  assign bus_if.phy_dp       = phy_if.dp;
  assign bus_if.phy_dm       = phy_if.dm;
  assign bus_if.phy_tx_valid = phy_if.tx_valid;

  // PHY Rev 3.0 CDR has only analog_d_plus / analog_d_minus inputs.
  // Route the actual bus into RX when the external peer is driving, or when
  // PHY-14 explicitly enables TX-to-RX loopback. For TX-only tests, hold the
  // CDR input at the selected speed's idle level to avoid self-reception.
  assign rx_bus_route_enable = (bus_if.device_oe === 1'b1) ||
                               (phy_if.loopback_enable === 1'b1);
  always_comb begin
    case (phy_if.usb_speed)
      LS: begin idle_dp = 1'b0; idle_dm = 1'b1; end // LS J
      FS: begin idle_dp = 1'b1; idle_dm = 1'b0; end // FS J
      HS: begin idle_dp = 1'b0; idle_dm = 1'b0; end // HS idle / SE0
      default: begin idle_dp = 1'b1; idle_dm = 1'b0; end
    endcase
  end
  assign phy_if.analog_d_plus  = rx_bus_route_enable ? bus_if.bus_dp : idle_dp;
  assign phy_if.analog_d_minus = rx_bus_route_enable ? bus_if.bus_dm : idle_dm;

  // Updated RTL interface: analog_enable and analog_serial are not ports in
  // PHY Rev 3.0 / CDR v8. Do not connect the obsolete legacy ports.
  phy_top #(
    .WIDTH(WIDTH),
    .CLK_HZ(CLK_HZ),
    .FIFO_DEPTH(16),
    .BAD_LIMIT(8),
    .HS_SYNC_MIN_ALT(11),
    .HS_SYNC_MAX_ALT(31),
    .FSLS_SYNC_MIN_ALT(7),
    .FSLS_SYNC_MAX_ALT(15),
    .SYNC_ERR_MIN(5),
    .EOP_SE0_MIN(1),
    .EOP_SE0_MAX(3),
    .HS_HOLDOFF_MAX(16384),
    .RESET_SE0_NS(2500),
    .ALIGN_IN_RXERROR(1'b0),
    .EB_DEPTH(16),
    .EB_PREFILL(2)
  ) dut (
    .clk              (clk),
    .rst_n            (phy_if.rst_n),
    .usb_speed        (phy_if.usb_speed),
    .sie_clk_en       (phy_if.sie_clk_en),
    .dp               (phy_if.dp),
    .dm               (phy_if.dm),
    .tx_valid         (phy_if.tx_valid),
    .analog_d_plus    (phy_if.analog_d_plus),
    .analog_d_minus   (phy_if.analog_d_minus),
    .sof_packet       (phy_if.sof_packet),
    .sie_data         (phy_if.sie_data),
    .sie_valid        (phy_if.sie_valid),
    .sie_sop          (phy_if.sie_sop),
    .sie_eop           (phy_if.sie_eop),
    .sie_ready        (phy_if.sie_ready),
    .DataOut          (phy_if.DataOut),
    .RxValid          (phy_if.RxValid),
    .RxActive         (phy_if.RxActive),
    .RxError          (phy_if.RxError),
    .LineState        (phy_if.LineState),
    .rx_sop           (phy_if.rx_sop),
    .rx_eop           (phy_if.rx_eop),
    .rx_stuff_err     (phy_if.rx_stuff_err),
    .rx_align_err     (phy_if.rx_align_err),
    .rx_line_err      (phy_if.rx_line_err),
    .rx_sync_err      (phy_if.rx_sync_err),
    .rx_bus_reset     (phy_if.rx_bus_reset)
  );

  // Verification-only hierarchical observations. The updated top contains
  // these exact net names; the DUT interface itself is left unchanged.
  assign phy_if.effective_speed   = dut.speed;
  assign phy_if.rx_eb_overflow    = dut.rx_eb_overflow;
  assign phy_if.tx_bit_tick       = dut.dut_tx.bit_tick;
  assign phy_if.recovered_bit_clk = dut.recovered_bit_clk;

  usb_phy_sva #(.WIDTH(WIDTH)) u_usb_phy_sva (
    .clk          (clk),
    .rst_n        (phy_if.rst_n),
    .sie_clk_en   (phy_if.sie_clk_en),
    .sie_valid    (phy_if.sie_valid),
    .sie_ready    (phy_if.sie_ready),
    .sie_data     (phy_if.sie_data),
    .sie_sop      (phy_if.sie_sop),
    .sie_eop      (phy_if.sie_eop),
    .usb_speed    (phy_if.usb_speed),
    .dp           (phy_if.dp),
    .dm           (phy_if.dm),
    .tx_valid     (phy_if.tx_valid),
    .DataOut      (phy_if.DataOut),
    .RxValid      (phy_if.RxValid),
    .RxActive     (phy_if.RxActive),
    .RxError      (phy_if.RxError),
    .LineState    (phy_if.LineState),
    .rx_sop       (phy_if.rx_sop),
    .rx_eop       (phy_if.rx_eop),
    .rx_stuff_err (phy_if.rx_stuff_err),
    .rx_align_err (phy_if.rx_align_err),
    .rx_line_err  (phy_if.rx_line_err),
    .rx_sync_err  (phy_if.rx_sync_err),
    .rx_bus_reset (phy_if.rx_bus_reset),
    .rx_eb_overflow(phy_if.rx_eb_overflow)
  );

  initial begin
    phy_if.rst_n           = 1'b0;
    phy_if.usb_speed       = FS;
    phy_if.sie_clk_gate    = 1'b1;
    phy_if.sof_packet      = 1'b0;
    phy_if.sie_data        = '0;
    phy_if.sie_valid       = 1'b0;
    phy_if.sie_sop         = 1'b0;
    phy_if.sie_eop         = 1'b0;
    phy_if.loopback_enable = 1'b0;
    bus_if.device_dp       = 1'b0;
    bus_if.device_dm       = 1'b0;
    bus_if.device_oe       = 1'b0;
    repeat (12) @(posedge clk);
    @(negedge clk);
    phy_if.rst_n = 1'b1;
    repeat (8) @(posedge clk);
  end

  initial begin
    uvm_config_db#(virtual usb_phy_if)::set(null,"*","phy_vif",phy_if);
    uvm_config_db#(virtual usb_bus_if)::set(null,"*","bus_vif",bus_if);
    run_test();
  end

  initial begin
    $shm_open("wave.shm");
    $shm_probe("ACTMF");
  end
endmodule
