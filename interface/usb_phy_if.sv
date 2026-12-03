`timescale 1ns/1ps
interface usb_phy_if #(
  parameter int WIDTH = 8
)(input logic clk);
  import usb_phy_pkg::*;

  logic rst_n;
  speed_t usb_speed;
  logic sie_clk_en;
  logic sie_clk_gate;

  logic sof_packet;
  logic [WIDTH-1:0] sie_data;
  logic sie_valid;
  logic sie_sop;
  logic sie_eop;
  logic sie_ready;

  logic dp, dm, tx_valid;

  logic analog_d_plus, analog_d_minus;
  logic analog_enable;
  logic analog_enable_req;
  logic [1:0] effective_speed; // verification-only observation of phy_top speed decode
  logic loopback_enable;
  logic analog_serial;
  logic recovered_bit_clk;
  logic tx_bit_tick; // hierarchical verification tap used for TX rate measurement

  logic [WIDTH-1:0] DataOut;
  logic RxValid, RxActive, RxError;
  logic [1:0] LineState;
  logic rx_sop, rx_eop;
  logic rx_stuff_err, rx_align_err, rx_line_err, rx_sync_err;
  logic rx_bus_reset, rx_eb_overflow;

  clocking cb_drv @(posedge clk);
    default input #1step output #0;
    input rst_n, sie_ready, sie_clk_en, tx_valid;
    output usb_speed, sof_packet, sie_data, sie_valid, sie_sop, sie_eop;
  endclocking

  clocking cb_mon @(posedge clk);
    default input #1step;
    input rst_n, usb_speed, sie_clk_en;
    input sof_packet, sie_data, sie_valid, sie_sop, sie_eop, sie_ready;
    input dp, dm, tx_valid, tx_bit_tick;
    input analog_d_plus, analog_d_minus, analog_enable, analog_serial, loopback_enable;
    input DataOut, RxValid, RxActive, RxError, LineState;
    input rx_sop, rx_eop;
    input rx_stuff_err, rx_align_err, rx_line_err, rx_sync_err;
    input rx_bus_reset, rx_eb_overflow;
  endclocking

  modport PHY_DRIVER(clocking cb_drv, input clk);
  modport PHY_MONITOR(clocking cb_mon, input clk);
endinterface

