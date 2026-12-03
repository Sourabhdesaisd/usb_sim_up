class usb_bus_agent extends uvm_agent;
  `uvm_component_utils(usb_bus_agent)
  usb_slave_model slave_model;
  usb_bus_monitor mon;
  function new(string name="usb_bus_agent", uvm_component parent=null); super.new(name,parent); endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    slave_model = usb_slave_model::type_id::create("slave_model",this);
    mon = usb_bus_monitor::type_id::create("mon",this);
  endfunction
endclass
