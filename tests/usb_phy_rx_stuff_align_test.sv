class usb_phy_rx_stuff_align_test extends usb_phy_base_test;
  `uvm_component_utils(usb_phy_rx_stuff_align_test)

  function new(string name="usb_phy_rx_stuff_align_test", uvm_component parent=null);
    super.new(name,parent);
  endfunction

  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    run_scenario("PHY-10");
    phase.drop_objection(this);
  endtask
endclass
