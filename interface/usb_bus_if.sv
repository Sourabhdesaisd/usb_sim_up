`timescale 1ns/1ps
interface usb_bus_if(input logic clk);
  logic rst_n;
  logic [1:0] usb_speed;

  logic device_dp, device_dm, device_oe;
  logic phy_dp, phy_dm, phy_tx_valid;
  tri bus_dp, bus_dm;

  assign bus_dp = (device_oe === 1'b1) ? device_dp : 1'bz;
  assign bus_dm = (device_oe === 1'b1) ? device_dm : 1'bz;
  assign bus_dp = (phy_tx_valid === 1'b1) ? phy_dp : 1'bz;
  assign bus_dm = (phy_tx_valid === 1'b1) ? phy_dm : 1'bz;

  // Weak passive idle bias; active BFM/DUT drivers take precedence.
  assign (weak0, weak1) bus_dp =
      (usb_speed == 2'b00) ? 1'b0 :
      (usb_speed == 2'b10) ? 1'b0 : 1'b1;
  assign (weak0, weak1) bus_dm =
      (usb_speed == 2'b00) ? 1'b1 : 1'b0;

  logic bus_contention;
  always_comb bus_contention = (device_oe === 1'b1) && (phy_tx_valid === 1'b1);

  clocking cb_drv @(posedge clk);
    default input #1step output #0;
    input rst_n;
    output device_dp, device_dm, device_oe;
  endclocking

  clocking cb_mon @(posedge clk);
    default input #1step;
    input rst_n, device_dp, device_dm, device_oe;
    input phy_dp, phy_dm, phy_tx_valid;
    input bus_dp, bus_dm, bus_contention;
  endclocking

  modport USB_BFM_DRIVER(clocking cb_drv, input clk);
  modport USB_BUS_MONITOR(clocking cb_mon, input clk);
endinterface

