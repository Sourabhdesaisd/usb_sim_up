class usb_phy_coverage extends uvm_component;
  `uvm_component_utils(usb_phy_coverage)
  uvm_analysis_imp #(usb_coverage_item,usb_phy_coverage) cov_imp;
  usb_coverage_item item;

  covergroup cg_usb_phy;
    option.per_instance = 1;
    cp_speed : coverpoint item.speed {
      bins ls = {LS}; bins fs = {FS}; bins hs = {HS};
    }
    cp_dir : coverpoint item.direction {
      bins tx = {USB_DIR_TX}; bins rx = {USB_DIR_RX};
    }
    cp_len : coverpoint item.length {
      bins len_zero = {0}; bins len_one = {1}; bins len_2_3 = {[2:3]};
      bins len_4_16 = {[4:16]}; bins len_17_64 = {[17:64]}; bins len_65_1027 = {[65:1027]};
    }
    cp_fault : coverpoint item.fault;
    cp_error : coverpoint item.error_seen { bins clean={0}; bins error={1}; }
    cp_stuffed : coverpoint item.stuffed_seen { bins no_stuff={0}; bins has_stuff={1}; }
    cp_eop : coverpoint item.eop_seen { bins no_eop={0}; bins has_eop={1}; }
    cross_speed_dir : cross cp_speed,cp_dir;
    cross_speed_error : cross cp_speed,cp_error;
    cross_speed_fault : cross cp_speed,cp_fault;
  endgroup

  function new(string name="usb_phy_coverage",uvm_component parent=null);
    super.new(name,parent);
    cg_usb_phy = new();
  endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    cov_imp = new("cov_imp",this);
  endfunction
  function void write(usb_coverage_item t);
    item=t;
    cg_usb_phy.sample();
  endfunction
  function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("USB_COV",$sformatf("USB PHY functional coverage = %0.2f%%",cg_usb_phy.get_coverage()),UVM_NONE)
  endfunction
endclass
