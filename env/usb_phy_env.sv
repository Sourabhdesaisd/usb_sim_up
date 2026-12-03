class usb_phy_env extends uvm_env;
  `uvm_component_utils(usb_phy_env)
  usb_sie_agent       sie_agt;
  usb_bus_agent       bus_agt;
  usb_phy_scoreboard  sb;
  usb_phy_coverage    coverage;

  function new(string name="usb_phy_env",uvm_component parent=null);
    super.new(name,parent);
  endfunction

  function void build_phase(uvm_phase phase);
    usb_phy_env_config cfg;
    super.build_phase(phase);
    if (!uvm_config_db#(usb_phy_env_config)::get(this,"","usb_phy_env_config",cfg))
      `uvm_fatal(get_full_name(),"Missing usb_phy_env_config")
    uvm_config_db#(int)::set(this,"*","clk_hz",cfg.clk_hz);
    sie_agt = usb_sie_agent::type_id::create("sie_agt",this);
    bus_agt = usb_bus_agent::type_id::create("bus_agt",this);
    sb = usb_phy_scoreboard::type_id::create("sb",this);
    coverage = usb_phy_coverage::type_id::create("coverage",this);
  endfunction

  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    // UART-reference flow: agent monitor / slave model analysis ports feed
    // the scoreboard and functional coverage.
    sie_agt.mon.tx_accepted_ap.connect(sb.tx_expected_imp);
    sie_agt.mon.rx_packet_ap.connect(sb.rx_observed_imp);
    sie_agt.mon.loopback_expected_ap.connect(sb.rx_expected_imp);
    bus_agt.mon.tx_wire_ap.connect(sb.tx_wire_imp);
    bus_agt.slave_model.expected_rx_ap.connect(sb.rx_expected_imp);
    bus_agt.slave_model.coverage_ap.connect(coverage.cov_imp);
    sie_agt.mon.coverage_ap.connect(coverage.cov_imp);
  endfunction
endclass
