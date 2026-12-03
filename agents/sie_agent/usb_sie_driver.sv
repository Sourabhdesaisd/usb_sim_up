class usb_sie_driver extends uvm_driver #(usb_sie_packet);
  `uvm_component_utils(usb_sie_driver)
  virtual usb_phy_if vif;
  int accepted_count;

  function new(string name="usb_sie_driver", uvm_component parent=null);
    super.new(name,parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual usb_phy_if)::get(this,"","phy_vif",vif))
      `uvm_fatal(get_full_name(),"Missing phy_vif")
  endfunction

  task run_phase(uvm_phase phase);
    usb_sie_packet req;
    drive_idle();
    forever begin
      seq_item_port.get_next_item(req);
      drive_packet(req);
      seq_item_port.item_done();
    end
  endtask

  task drive_idle();
    @(vif.cb_drv);
    vif.cb_drv.sie_valid <= 1'b0;
    vif.cb_drv.sie_sop   <= 1'b0;
    vif.cb_drv.sie_eop   <= 1'b0;
    vif.cb_drv.sie_data  <= '0;
    vif.cb_drv.sof_packet <= 1'b0;
  endtask

  task drive_packet(usb_sie_packet req);
    bit accepted;
    if (req.data.size() == 0)
      `uvm_fatal("SIE_DRV","Empty TX packet is not legal for this byte-stream interface")

    @(vif.cb_drv);
    vif.cb_drv.usb_speed  <= req.speed;
    vif.cb_drv.sof_packet <= req.sof_packet;

    foreach (req.data[i]) begin
      vif.cb_drv.sie_data  <= req.data[i];
      vif.cb_drv.sie_valid <= 1'b1;
      vif.cb_drv.sie_sop   <= (i == 0);
      vif.cb_drv.sie_eop   <= (i == req.data.size()-1);
      accepted = 1'b0;
      // The SIE samples ready only on the enabled 60-MHz boundary.
      while (!accepted) begin
        @(vif.cb_drv);
        if (vif.cb_drv.sie_clk_en && vif.cb_drv.sie_ready)
          accepted = 1'b1;
      end
      accepted_count++;
    end

    // Deassert in the same clocking event that accepted the last byte. The
    // clocking output skew updates after the DUT sampled this edge, so the
    // next SIE edge sees VALID low and cannot accept the last byte twice.
    // Keep the SOF sideband asserted through the packet because the supplied
    // EOP generator samples it at eop_start, not at the SIE byte-accept event.
    vif.cb_drv.sie_valid <= 1'b0;
    vif.cb_drv.sie_sop   <= 1'b0;
    vif.cb_drv.sie_eop   <= 1'b0;
    vif.cb_drv.sie_data  <= '0;

    if (req.sof_packet && req.speed == HS) begin
      bit tx_started;
      tx_started = 1'b0;
      while (!tx_started) begin
        @(vif.cb_drv);
        if (vif.cb_drv.tx_valid) tx_started = 1'b1;
      end
      while (vif.cb_drv.tx_valid)
        @(vif.cb_drv);
    end

    @(vif.cb_drv);
    vif.cb_drv.sof_packet <= 1'b0;
  endtask
endclass
