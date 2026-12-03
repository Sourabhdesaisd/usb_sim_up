class usb_phy_mixed_path_random_regression_test extends usb_phy_base_test;
  `uvm_component_utils(usb_phy_mixed_path_random_regression_test)

  function new(string name="usb_phy_mixed_path_random_regression_test", uvm_component parent=null);
    super.new(name,parent);
  endfunction

  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    run_scenario("PHY-21");
    phase.drop_objection(this);
  endtask
endclass
