class usb_sie_monitor extends uvm_component;
  `uvm_component_utils(usb_sie_monitor)

  virtual usb_phy_if vif;
  uvm_analysis_port #(usb_sie_packet) tx_accepted_ap;
  uvm_analysis_port #(usb_peer_packet) loopback_expected_ap;
  uvm_analysis_port #(usb_rx_observation) rx_packet_ap;
  uvm_analysis_port #(usb_coverage_item) coverage_ap;

  usb_sie_packet tx_build;
  usb_rx_observation rx_build;
  bit rx_was_active;

  // Sticky testbench observations prevent short status pulses being lost while
  // a testcase waits for the end of a long packet or recovery interval.
  bit rx_error_seen;
  bit stuff_error_seen;
  bit align_error_seen;
  bit line_error_seen;
  bit sync_error_seen;
  bit bus_reset_seen;
  bit overflow_seen;
  int unsigned rx_packets_started;
  int unsigned rx_packets_observed;

  function new(string name="usb_sie_monitor", uvm_component parent=null);
    super.new(name,parent);
    tx_accepted_ap = new("tx_accepted_ap",this);
    loopback_expected_ap = new("loopback_expected_ap",this);
    rx_packet_ap   = new("rx_packet_ap",this);
    coverage_ap    = new("coverage_ap",this);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual usb_phy_if)::get(this,"","phy_vif",vif))
      `uvm_fatal(get_full_name(),"Missing phy_vif")
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      @(vif.cb_mon);
      if (!vif.cb_mon.rst_n) begin
        tx_build = null;
        rx_build = null;
        rx_was_active = 1'b0;
        clear_status_observations();
      end else begin
        // TX transaction acceptance is defined at the 60-MHz SIE enable.
        if (vif.cb_mon.sie_clk_en && vif.cb_mon.sie_valid && vif.cb_mon.sie_ready) begin
          if (vif.cb_mon.sie_sop || tx_build == null) begin
            tx_build = usb_sie_packet::type_id::create("tx_accept_pkt");
            tx_build.speed = vif.cb_mon.usb_speed;
            tx_build.sof_packet = vif.cb_mon.sof_packet;
          end
          tx_build.data.push_back(vif.cb_mon.sie_data);
          if (vif.cb_mon.sie_eop) begin
            tx_accepted_ap.write(tx_build);
            if (vif.cb_mon.loopback_enable) begin
              usb_peer_packet loopback_expected;
              loopback_expected = usb_peer_packet::type_id::create("loopback_expected");
              loopback_expected.speed = tx_build.speed;
              loopback_expected.data = tx_build.data;
              loopback_expected.fault = USB_FAULT_NONE;
              loopback_expected.expect_packet = 1'b1;
              loopback_expected_ap.write(loopback_expected);
            end
            publish_cov(tx_build.speed,USB_DIR_TX,tx_build.data.size(),USB_FAULT_NONE,1'b0,
                        usb_payload_has_stuffing(tx_build.data),1'b1);
            tx_build = null;
          end
        end

        // Sample RX flags every PHY clock. The byte stream itself is sampled
        // only on sie_clk_en because that is the output contract of the EB.
        rx_error_seen    |= vif.cb_mon.RxError;
        stuff_error_seen |= vif.cb_mon.rx_stuff_err;
        align_error_seen |= vif.cb_mon.rx_align_err;
        line_error_seen  |= vif.cb_mon.rx_line_err;
        sync_error_seen  |= vif.cb_mon.rx_sync_err;
        bus_reset_seen   |= vif.cb_mon.rx_bus_reset;
        overflow_seen    |= vif.cb_mon.rx_eb_overflow;

        if (vif.cb_mon.RxActive && !rx_was_active) begin
          rx_packets_started++;
          rx_build = usb_rx_observation::type_id::create("rx_observed_pkt");
          rx_build.speed = vif.cb_mon.usb_speed;
        end

        if (vif.cb_mon.RxActive && rx_build == null) begin
          rx_build = usb_rx_observation::type_id::create("rx_observed_pkt");
          rx_build.speed = vif.cb_mon.usb_speed;
        end

        if (rx_build != null && vif.cb_mon.RxActive) begin
          if (vif.cb_mon.RxError)         rx_build.rx_error = 1'b1;
          if (vif.cb_mon.rx_stuff_err)    rx_build.stuff_error = 1'b1;
          if (vif.cb_mon.rx_align_err)    rx_build.align_error = 1'b1;
          if (vif.cb_mon.rx_line_err)     rx_build.line_error = 1'b1;
          if (vif.cb_mon.rx_sync_err)     rx_build.align_error = 1'b1;
          if (vif.cb_mon.rx_eb_overflow)  rx_build.overflow = 1'b1;
          rx_build.bus_reset |= vif.cb_mon.rx_bus_reset;
          if (vif.cb_mon.sie_clk_en && vif.cb_mon.RxValid) begin
            rx_build.data.push_back(vif.cb_mon.DataOut);
            rx_build.saw_sop |= vif.cb_mon.rx_sop;
            rx_build.saw_eop |= vif.cb_mon.rx_eop;
          end
        end

        if (!vif.cb_mon.RxActive && rx_was_active && rx_build != null) begin
          rx_packets_observed++;
          rx_packet_ap.write(rx_build);
          publish_cov(rx_build.speed,USB_DIR_RX,rx_build.data.size(),USB_FAULT_NONE,
                      rx_build.rx_error || rx_build.stuff_error ||
                      rx_build.align_error || rx_build.line_error,
                      usb_payload_has_stuffing(rx_build.data),rx_build.saw_eop);
          rx_build = null;
        end
        rx_was_active = vif.cb_mon.RxActive;
      end
    end
  endtask

  function void clear_status_observations();
    rx_error_seen = 1'b0;
    stuff_error_seen = 1'b0;
    align_error_seen = 1'b0;
    line_error_seen = 1'b0;
    sync_error_seen = 1'b0;
    bus_reset_seen = 1'b0;
    overflow_seen = 1'b0;
  endfunction

  function void publish_cov(speed_t speed, usb_direction_e dir, int len,
                            usb_fault_e fault, bit error_seen,
                            bit stuffed_seen=1'b0, bit eop_seen=1'b1);
    usb_coverage_item c = usb_coverage_item::type_id::create("cov_item");
    c.speed=speed;
    c.direction=dir;
    c.length=len;
    c.fault=fault;
    c.error_seen=error_seen;
    c.stuffed_seen=stuffed_seen;
    c.eop_seen=eop_seen;
    coverage_ap.write(c);
  endfunction
endclass
