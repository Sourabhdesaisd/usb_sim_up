class usb_phy_rx_line_reset_error_test extends usb_phy_base_test;
  `uvm_component_utils(usb_phy_rx_line_reset_error_test)

  function new(string name="usb_phy_rx_line_reset_error_test", uvm_component parent=null);
    super.new(name,parent);
  endfunction

  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    run_scenario("PHY-27");
    phase.drop_objection(this);
  endtask
endclass
