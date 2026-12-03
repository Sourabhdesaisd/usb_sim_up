class usb_sie_agent extends uvm_agent;
  `uvm_component_utils(usb_sie_agent)
  usb_sie_sequencer sqr;
  usb_sie_driver drv;
  usb_sie_monitor mon;
  function new(string name="usb_sie_agent", uvm_component parent=null); super.new(name,parent); endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    sqr = usb_sie_sequencer::type_id::create("sqr",this);
    drv = usb_sie_driver::type_id::create("drv",this);
    mon = usb_sie_monitor::type_id::create("mon",this);
  endfunction
  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass
