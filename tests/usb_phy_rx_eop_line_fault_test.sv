class usb_phy_rx_eop_line_fault_test extends usb_phy_base_test;
  `uvm_component_utils(usb_phy_rx_eop_line_fault_test)

  function new(string name="usb_phy_rx_eop_line_fault_test", uvm_component parent=null);
    super.new(name,parent);
  endfunction

  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    run_scenario("PHY-09");
    phase.drop_objection(this);
  endtask
endclass
