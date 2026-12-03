class usb_bus_monitor extends uvm_component;
  `uvm_component_utils(usb_bus_monitor)
  virtual usb_bus_if vif;
  int clk_hz = 480_000_000;
  uvm_analysis_port #(usb_wire_packet) tx_wire_ap;

  function new(string name="usb_bus_monitor", uvm_component parent=null);
    super.new(name,parent);
    tx_wire_ap = new("tx_wire_ap",this);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual usb_bus_if)::get(this,"","bus_vif",vif))
      `uvm_fatal(get_full_name(),"Missing bus_vif")
    void'(uvm_config_db#(int)::get(this,"","clk_hz",clk_hz));
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      @(posedge vif.clk);
      #1ps;
      if (vif.bus_contention === 1'b1)
        `uvm_error("USB_BUS","Bus contention: external peer and DUT are driving simultaneously")
      if (vif.phy_tx_valid === 1'b1) capture_tx_packet();
    end
  endtask

  // Capture logical USB symbols at the nominal bit sampling cadence so the
  // independent decoder can reconstruct the serial stream. Separately capture
  // actual D+/D- transitions asynchronously. Timing/jitter checks use the
  // transition timestamps, never the ideal sampling loop.
  task capture_tx_packet();
    usb_wire_packet pkt;
    speed_t speed;
    int cycles;
    int sample_watchdog;
    pkt = usb_wire_packet::type_id::create("tx_wire_pkt");
    speed = speed_t'(vif.usb_speed);
    pkt.speed = speed;
    pkt.start_time = $realtime;
    cycles = usb_bit_cycles(speed,clk_hz);
    if (cycles < 1) cycles = 1;
    sample_watchdog = 0;

    // First observed TX symbol / initial line state.
    pkt.symbols.push_back({vif.bus_dp,vif.bus_dm});
    pkt.symbol_times.push_back($realtime);
    pkt.line_edge_times.push_back($realtime);
    pkt.line_edge_states.push_back({vif.bus_dp,vif.bus_dm});

    fork : capture_threads
      begin : symbol_sampler
        while (vif.phy_tx_valid === 1'b1 && sample_watchdog < 300000) begin
          repeat (cycles) @(posedge vif.clk);
          #1ps;
          if (vif.phy_tx_valid === 1'b1) begin
            pkt.symbols.push_back({vif.bus_dp,vif.bus_dm});
            pkt.symbol_times.push_back($realtime);
          end
          sample_watchdog++;
        end
        if (sample_watchdog >= 300000)
          `uvm_error("USB_BUS_MON","TX symbol sampler exceeded its watchdog")
      end

      begin : asynchronous_edge_capture
        logic [1:0] previous_state;
        logic [1:0] current_state;
        int edge_watchdog;
        previous_state = {vif.bus_dp,vif.bus_dm};
        edge_watchdog = 0;
        while (vif.phy_tx_valid === 1'b1 && edge_watchdog < 300000) begin
          @(vif.bus_dp or vif.bus_dm or negedge vif.phy_tx_valid);
          #1ps;
          if (vif.phy_tx_valid !== 1'b1)
            break;
          current_state = {vif.bus_dp,vif.bus_dm};
          if (current_state !== previous_state) begin
            pkt.line_edge_times.push_back($realtime);
            pkt.line_edge_states.push_back(current_state);
            previous_state = current_state;
          end
          edge_watchdog++;
        end
        if (edge_watchdog >= 300000)
          `uvm_error("USB_BUS_MON","TX edge capture exceeded its watchdog")
      end
    join

    if (vif.phy_tx_valid === 1'b1)
      `uvm_error("USB_BUS_MON","TX_VALID remained high beyond wire monitor watchdog")
    pkt.end_time = $realtime;
    if (pkt.symbols.size() != 0) begin
      tx_wire_ap.write(pkt);
      `uvm_info("USB_BUS_MON",
        $sformatf("Captured DUT packet speed=%s symbols=%0d actual_line_edges=%0d",
                  speed.name(),pkt.symbols.size(),pkt.line_edge_times.size()-1),
        UVM_HIGH)
    end
  endtask
endclass
