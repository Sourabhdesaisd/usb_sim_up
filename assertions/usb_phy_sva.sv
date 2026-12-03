module usb_phy_sva #(
  parameter int WIDTH = 8
)(
  input logic clk,
  input logic rst_n,
  input logic sie_clk_en,
  input logic sie_valid,
  input logic sie_ready,
  input logic [WIDTH-1:0] sie_data,
  input logic sie_sop,
  input logic sie_eop,
  input logic [1:0] usb_speed,
  input logic dp,
  input logic dm,
  input logic tx_valid,
  input logic [WIDTH-1:0] DataOut,
  input logic RxValid,
  input logic RxActive,
  input logic RxError,
  input logic [1:0] LineState,
  input logic rx_sop,
  input logic rx_eop,
  input logic rx_stuff_err,
  input logic rx_align_err,
  input logic rx_line_err,
  input logic rx_sync_err,
  input logic rx_bus_reset,
  input logic rx_eb_overflow
);
  default clocking cb @(posedge clk); endclocking

  // SIE must hold the complete beat stable while it is waiting for READY.
  property p_sie_stall_stable;
    disable iff (!rst_n)
    (sie_valid && !(sie_clk_en && sie_ready)) |=>
      $stable({sie_valid,sie_data,sie_sop,sie_eop});
  endproperty
  a_sie_stall_stable: assert property (p_sie_stall_stable)
    else $error("USB SIE contract violation: VALID/data/SOP/EOP changed while stalled");

  property p_tx_symbol_known;
    disable iff (!rst_n)
    tx_valid |-> !$isunknown({dp,dm});
  endproperty
  a_tx_symbol_known: assert property (p_tx_symbol_known)
    else $error("USB TX drove X/Z on D+/D- while TX_VALID was asserted");

  property p_tx_never_se1;
    disable iff (!rst_n)
    tx_valid |-> ({dp,dm} != 2'b11);
  endproperty
  a_tx_never_se1: assert property (p_tx_never_se1)
    else $error("USB TX drove SE1 (D+=1, D-=1)");

  property p_rxvalid_requires_active;
    disable iff (!rst_n)
    RxValid |-> RxActive;
  endproperty
  a_rxvalid_requires_active: assert property (p_rxvalid_requires_active)
    else $error("USB RX_VALID asserted while RX_ACTIVE was low");

  property p_rx_markers_require_valid;
    disable iff (!rst_n)
    (rx_sop || rx_eop) |-> RxValid;
  endproperty
  a_rx_markers_require_valid: assert property (p_rx_markers_require_valid)
    else $error("USB RX packet marker asserted without RX_VALID");

  property p_speed_stable_during_tx;
    disable iff (!rst_n)
    tx_valid |=> $stable(usb_speed);
  endproperty
  a_speed_stable_during_tx: assert property (p_speed_stable_during_tx)
    else $error("USB speed changed while TX packet was active");

  // Rev 3.0: every SIE-facing RX output is a registered clock-enable view.
  property p_rx_outputs_hold_without_sie_edge;
    disable iff (!rst_n)
    !sie_clk_en |=> $stable({DataOut,RxValid,RxActive,RxError,LineState,
                              rx_sop,rx_eop,rx_stuff_err,rx_align_err,
                              rx_line_err,rx_sync_err,rx_bus_reset,rx_eb_overflow});
  endproperty
  a_rx_outputs_hold_without_sie_edge: assert property (p_rx_outputs_hold_without_sie_edge)
    else $error("USB RX SIE outputs changed outside sie_clk_en");

  property p_rxerror_requires_active;
    disable iff (!rst_n)
    RxError |-> RxActive;
  endproperty
  a_rxerror_requires_active: assert property (p_rxerror_requires_active)
    else $error("USB RX_ERROR asserted while RX_ACTIVE was low");

  property p_speed_stable_during_rx;
    disable iff (!rst_n)
    RxActive |=> $stable(usb_speed);
  endproperty
  a_speed_stable_during_rx: assert property (p_speed_stable_during_rx)
    else $error("USB speed changed while RX packet was active");

endmodule
