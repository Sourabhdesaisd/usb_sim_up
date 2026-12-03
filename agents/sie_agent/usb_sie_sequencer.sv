class usb_sie_sequencer extends uvm_sequencer #(usb_sie_packet);
  `uvm_component_utils(usb_sie_sequencer)
  function new(string name="usb_sie_sequencer", uvm_component parent=null);
    super.new(name,parent);
  endfunction
endclass
