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

  task capture_tx_packet();
    usb_wire_packet pkt;
    speed_t speed;
    int cycles;
    int symbol_watchdog;
    pkt = usb_wire_packet::type_id::create("tx_wire_pkt");
    speed = speed_t'(vif.usb_speed);
    pkt.speed = speed;
    pkt.start_time = $realtime;
    cycles = usb_bit_cycles(speed,clk_hz);
    if (cycles < 1) cycles = 1;
    symbol_watchdog = 0;
    while (vif.phy_tx_valid === 1'b1 && symbol_watchdog < 300000) begin
      if (vif.bus_contention === 1'b1)
        `uvm_error("USB_BUS","Bus contention occurred during DUT TX")
      pkt.symbols.push_back({vif.phy_dp,vif.phy_dm});
      pkt.symbol_times.push_back($realtime);
      repeat (cycles) @(posedge vif.clk);
      #1ps;
      symbol_watchdog++;
    end
    if (vif.phy_tx_valid === 1'b1)
      `uvm_error("USB_BUS_MON","TX_VALID remained high beyond wire monitor watchdog")
    pkt.end_time = $realtime;
    if (pkt.symbols.size() != 0) begin
      tx_wire_ap.write(pkt);
      `uvm_info("USB_BUS_MON",$sformatf("Captured DUT packet speed=%s symbols=%0d",speed.name(),pkt.symbols.size()),UVM_HIGH)
    end
  endtask
endclass
