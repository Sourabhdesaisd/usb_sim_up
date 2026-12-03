// Independent external USB peer BFM. It generates the line waveform from
// USB 2.0 signaling rules and does not instantiate or call DUT encoder logic.
class usb_slave_model extends uvm_component;
  `uvm_component_utils(usb_slave_model)

  virtual usb_bus_if bus_vif;
  virtual usb_phy_if phy_vif;
  uvm_analysis_port #(usb_peer_packet) expected_rx_ap;
  uvm_analysis_port #(usb_coverage_item) coverage_ap;

  int clk_hz = 480_000_000;
  bit driving;

  function new(string name="usb_slave_model", uvm_component parent=null);
    super.new(name,parent);
    expected_rx_ap = new("expected_rx_ap",this);
    coverage_ap = new("coverage_ap",this);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual usb_bus_if)::get(this,"","bus_vif",bus_vif))
      `uvm_fatal(get_full_name(),"Missing bus_vif")
    if (!uvm_config_db#(virtual usb_phy_if)::get(this,"","phy_vif",phy_vif))
      `uvm_fatal(get_full_name(),"Missing phy_vif")
    void'(uvm_config_db#(int)::get(this,"","clk_hz",clk_hz));
  endfunction

  function automatic realtime nominal_bit_time_ns(input speed_t speed);
    case (speed)
      LS: return 1.0e9 / 1.5e6;
      FS: return 1.0e9 / 12.0e6;
      HS: return 1.0e9 / 480.0e6;
      default: return 1.0e9 / 12.0e6;
    endcase
  endfunction

  // External peer is an asynchronous line source. A realtime delay preserves
  // sub-clock phase, frequency offset and edge-jitter stimulus for the CDR.
  task drive_line_timed(input logic [1:0] line, input realtime duration_ns);
    bus_vif.device_oe = 1'b1;
    bus_vif.device_dp = line[1];
    bus_vif.device_dm = line[0];
    #(duration_ns);
  endtask

  task release_bus();
    bus_vif.device_oe = 1'b0;
    bus_vif.device_dp = 1'b0;
    bus_vif.device_dm = 1'b0;
  endtask

  task send_encoded_bit(input bit data_bit,
                        ref bit nrzi_state,
                        input speed_t speed,
                        input realtime bit_period_ns,
                        input int jitter_ps=0);
    realtime edge_period_ns;
    if (!data_bit) nrzi_state = ~nrzi_state;
    edge_period_ns = bit_period_ns;
    if (jitter_ps != 0) begin
      if ($urandom_range(0,1)) edge_period_ns += (jitter_ps / 1000.0);
      else                     edge_period_ns -= (jitter_ps / 1000.0);
    end
    if (edge_period_ns <= 0.0) edge_period_ns = bit_period_ns;
    drive_line_timed(nrzi_state ? usb_j_state(speed) : usb_k_state(speed),
                     edge_period_ns);
  endtask

  task drive_packet(usb_peer_packet pkt);
    realtime nominal_period_ns;
    realtime bit_period_ns;
    int sync_bits;
    int ones_count;
    bit nrzi_state;
    bit bad_stuff_done;
    bit sync_bit;
    logic [1:0] eop_line;
    int rate_hz;

    if (driving)
      `uvm_fatal("USB_BFM","drive_packet called while another peer packet is active")
    driving = 1'b1;

    case (pkt.speed)
      LS: rate_hz = 1_500_000;
      FS: rate_hz = 12_000_000;
      HS: rate_hz = 480_000_000;
      default: rate_hz = 12_000_000;
    endcase
    nominal_period_ns = nominal_bit_time_ns(pkt.speed);
    // frequency_offset_ppm changes the source bit rate; bit period is its inverse.
    bit_period_ns = nominal_period_ns / (1.0 + (pkt.frequency_offset_ppm / 1.0e6));
    if (bit_period_ns <= 0.0)
      `uvm_fatal("USB_BFM","Invalid peer bit period after frequency-offset calculation")

    phy_vif.analog_enable_req = 1'b1;
    begin
      usb_coverage_item cov;
      cov = usb_coverage_item::type_id::create("peer_coverage");
      cov.speed = pkt.speed;
      cov.direction = USB_DIR_RX;
      cov.length = pkt.data.size();
      cov.fault = pkt.fault;
      cov.error_seen = !usb_peer_packet_is_legal(pkt.speed,pkt.fault);
      cov.stuffed_seen = usb_payload_has_stuffing(pkt.data);
      cov.eop_seen = (pkt.fault != USB_FAULT_EOP_MISSING);
      coverage_ap.write(cov);
    end
    if (pkt.expect_packet && usb_peer_packet_is_legal(pkt.speed,pkt.fault))
      expected_rx_ap.write(pkt);

    // Bus idle before packet: J for LS/FS and SE0 for HS.
    if (pkt.speed == HS) drive_line_timed(2'b00,4.0*nominal_period_ns);
    else                 drive_line_timed(usb_j_state(pkt.speed),4.0*nominal_period_ns);
    if (pkt.phase_offset_cycles > 0)
      repeat (pkt.phase_offset_cycles) @(bus_vif.cb_mon);
    if (pkt.fault == USB_FAULT_GLITCH) begin
      drive_line_timed(usb_k_state(pkt.speed),0.5);
      drive_line_timed(usb_j_state(pkt.speed),0.5);
    end

    // SYNC is 00000001 (LS/FS) or 31 zeroes + one (HS), LSB first.
    sync_bits = (pkt.speed == HS) ? 32 : 8;
    case (pkt.fault)
      USB_FAULT_SYNC_MIN:       sync_bits = (pkt.speed == HS) ? 12 : 8;
      USB_FAULT_TRUNCATED_SYNC: sync_bits = (pkt.speed == HS) ? 10 : 6;
      USB_FAULT_SYNC_DRIBBLE:   sync_bits = (pkt.speed == HS) ? 32 : 16;
      default: ;
    endcase
    nrzi_state = 1'b1; // Start from J before SYNC.
    for (int s=0; s<sync_bits; s++) begin
      sync_bit = (s == sync_bits-1);
      if (pkt.fault == USB_FAULT_BAD_SYNC && s == (sync_bits/2))
        sync_bit = 1'b1;
      send_encoded_bit(sync_bit,nrzi_state,pkt.speed,bit_period_ns,pkt.jitter_ps);
    end

    // Final SYNC '1' participates in the six-consecutive-ones count.
    ones_count = 1;
    bad_stuff_done = 1'b0;
    foreach (pkt.data[b]) begin
      for (int k=0; k<8; k++) begin
        bit data_bit;
        data_bit = pkt.data[b][k];
        if (pkt.fault == USB_FAULT_PARTIAL_BYTE && b == pkt.data.size()-1 && k >= 5)
          break;

        if (ones_count == 6) begin
          if (pkt.fault == USB_FAULT_BAD_STUFF && !bad_stuff_done) begin
            // Intentionally emit a seventh consecutive one instead of stuffed zero.
            send_encoded_bit(1'b1,nrzi_state,pkt.speed,bit_period_ns,pkt.jitter_ps);
            ones_count = 6;
            bad_stuff_done = 1'b1;
          end else begin
            send_encoded_bit(1'b0,nrzi_state,pkt.speed,bit_period_ns,pkt.jitter_ps);
            ones_count = 0;
          end
        end

        send_encoded_bit(data_bit,nrzi_state,pkt.speed,bit_period_ns,pkt.jitter_ps);
        if (data_bit) ones_count++;
        else          ones_count = 0;
      end
    end

    // USB bit stuffing also applies when the sixth one is the final data bit.
    if (ones_count == 6 && pkt.fault != USB_FAULT_BAD_STUFF)
      send_encoded_bit(1'b0,nrzi_state,pkt.speed,bit_period_ns,pkt.jitter_ps);

    if (pkt.speed == HS) begin
      eop_line = nrzi_state ? usb_k_state(pkt.speed) : usb_j_state(pkt.speed);
      case (pkt.fault)
        USB_FAULT_EOP_SHORT: repeat (7)  drive_line_timed(eop_line,bit_period_ns);
        USB_FAULT_EOP_LONG:  repeat (12) drive_line_timed(eop_line,bit_period_ns);
        USB_FAULT_EOP_MISSING: drive_line_timed(nrzi_state ? usb_j_state(pkt.speed) : usb_k_state(pkt.speed),bit_period_ns);
        USB_FAULT_SE1: drive_line_timed(2'b11,bit_period_ns);
        USB_FAULT_STUCK_LINE: drive_line_timed(eop_line,16.0*bit_period_ns);
        default: repeat (pkt.sof_packet ? 40 : 8) drive_line_timed(eop_line,bit_period_ns);
      endcase
      drive_line_timed(2'b00,4.0*nominal_period_ns); // HS idle = SE0
    end else begin
      if (pkt.fault == USB_FAULT_EOP_DRIBBLE)
        drive_line_timed(nrzi_state ? usb_j_state(pkt.speed) : usb_k_state(pkt.speed),bit_period_ns);
      case (pkt.fault)
        USB_FAULT_EOP_SHORT: begin
          drive_line_timed(2'b00,bit_period_ns);
          drive_line_timed(usb_j_state(pkt.speed),bit_period_ns);
        end
        USB_FAULT_EOP_LONG: begin
          repeat (4) drive_line_timed(2'b00,bit_period_ns);
          drive_line_timed(usb_j_state(pkt.speed),bit_period_ns);
        end
        USB_FAULT_EOP_MISSING:
          drive_line_timed(usb_j_state(pkt.speed),bit_period_ns);
        USB_FAULT_SE1: begin
          drive_line_timed(2'b11,bit_period_ns);
          drive_line_timed(2'b00,bit_period_ns);
          drive_line_timed(usb_j_state(pkt.speed),bit_period_ns);
        end
        USB_FAULT_RESET_SE0: begin
          drive_line_timed(2'b00,2600.0);
          drive_line_timed(usb_j_state(pkt.speed),4.0*nominal_period_ns);
        end
        USB_FAULT_STUCK_LINE:
          drive_line_timed(usb_k_state(pkt.speed),16.0*bit_period_ns);
        default: begin
          drive_line_timed(2'b00,2.0*bit_period_ns);
          drive_line_timed(usb_j_state(pkt.speed),bit_period_ns);
        end
      endcase
      drive_line_timed(usb_j_state(pkt.speed),4.0*nominal_period_ns);
    end

    release_bus();
    driving = 1'b0;
    `uvm_info("USB_BFM",
      $sformatf("Peer packet sent: speed=%s bytes=%0d fault=%s ppm=%0d jitter=%0dps",
                pkt.speed.name(),pkt.data.size(),pkt.fault.name(),
                pkt.frequency_offset_ppm,pkt.jitter_ps),UVM_MEDIUM)
  endtask
endclass
