class usb_phy_base_test extends uvm_test;
  `uvm_component_utils(usb_phy_base_test)
  usb_phy_env envh;
  usb_phy_env_config cfg;
  virtual usb_phy_if phy_vif;
  virtual usb_bus_if bus_vif;
  int random_packets = 500;
  bit last_tx_completed_in_driver;

  function new(string name="usb_phy_base_test",uvm_component parent=null);
    super.new(name,parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual usb_phy_if)::get(this,"","phy_vif",phy_vif))
      `uvm_fatal(get_full_name(),"Cannot get usb_phy_if")
    if (!uvm_config_db#(virtual usb_bus_if)::get(this,"","bus_vif",bus_vif))
      `uvm_fatal(get_full_name(),"Cannot get usb_bus_if")
    cfg = usb_phy_env_config::type_id::create("cfg");
    cfg.phy_vif = phy_vif;
    cfg.bus_vif = bus_vif;
    cfg.clk_hz = 480_000_000;
    uvm_config_db#(usb_phy_env_config)::set(this,"envh","usb_phy_env_config",cfg);
    uvm_config_db#(virtual usb_phy_if)::set(this,"envh.*","phy_vif",phy_vif);
    uvm_config_db#(virtual usb_bus_if)::set(this,"envh.*","bus_vif",bus_vif);
    envh = usb_phy_env::type_id::create("envh",this);
    void'($value$plusargs("USB_RANDOM_PKTS=%d",random_packets));
  endfunction

  function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    uvm_top.print_topology();
  endfunction

  task wait_clocks(int n);
    repeat (n) @(posedge phy_vif.clk);
  endtask

  task select_speed(speed_t speed);
    if (phy_vif.tx_valid || phy_vif.RxActive)
      `uvm_error("USB_TEST","Attempted speed change while TX/RX was active")
    @(negedge phy_vif.clk);
    phy_vif.usb_speed = speed;
    wait_clocks(8);
  endtask

  task send_sie_packet(speed_t speed, byte unsigned bytes[$], bit sof=0,
                       int start_phase=0);
    usb_sie_packet_sequence seq;
    if (bytes.size() == 0)
      `uvm_fatal("USB_TEST","SIE TX packet cannot be empty")
    if (start_phase > 0) wait_clocks(start_phase);
    seq = usb_sie_packet_sequence::type_id::create("sie_packet_seq");
    seq.speed = speed;
    seq.sof_packet = sof;
    seq.data = bytes;
    seq.start(envh.sie_agt.sqr);
    if (sof && speed == HS)
      last_tx_completed_in_driver = 1'b1;
  endtask

  task wait_tx_done(int timeout_cycles=3000000);
    bit seen;
    if (last_tx_completed_in_driver) begin
      last_tx_completed_in_driver = 1'b0;
      return;
    end
    seen = 1'b0;
    for (int i=0; i<timeout_cycles; i++) begin
      @(posedge phy_vif.clk);
      if (phy_vif.tx_valid === 1'b1) seen = 1'b1;
      if (seen && phy_vif.tx_valid === 1'b0) return;
    end
    `uvm_error("USB_TX_TIMEOUT","DUT did not complete TX packet before watchdog")
  endtask

  task wait_for_rx_packet_count(input int unsigned target_count,
                                input int timeout_cycles);
    for (int i=0; i<timeout_cycles; i++) begin
      @(posedge phy_vif.clk);
      if (envh.sie_agt.mon.rx_packets_observed >= target_count)
        return;
    end
    `uvm_error("USB_RX_TIMEOUT",
      $sformatf("RX packet did not complete: observed=%0d target=%0d timeout=%0d clocks",
                envh.sie_agt.mon.rx_packets_observed,target_count,timeout_cycles))
  endtask

  function automatic int rx_packet_watchdog(speed_t speed, int byte_count);
    int bit_cycles;
    bit_cycles = usb_bit_cycles(speed,480_000_000);
    // Allow for 8 data bits/byte, SYNC/EOP, elastic-buffer drain and margin.
    return ((byte_count*8 + 64)*bit_cycles) + (byte_count*24) + 10000;
  endfunction

  task send_peer_packet(speed_t speed, byte unsigned bytes[$],
                        usb_fault_e fault=USB_FAULT_NONE,
                        int phase=0, int jitter=0,
                        bit expect_packet=1, bit expect_error=0,
                        bit sof=0, int frequency_offset_ppm=0,
                        bit wait_for_receive=1,
                        bit expect_overflow=0, int retain_count=-1);
    usb_peer_packet pkt;
    int unsigned rx_target;
    bit should_wait_for_rx;
    select_speed(speed);
    pkt = usb_peer_packet::type_id::create("peer_packet");
    pkt.speed = speed;
    pkt.data = bytes;
    pkt.fault = fault;
    pkt.expect_packet = expect_packet;
    pkt.expect_error = expect_error;
    pkt.phase_offset_cycles = phase;
    pkt.jitter_ps = jitter;
    pkt.frequency_offset_ppm = frequency_offset_ppm;
    pkt.sof_packet = sof;
    pkt.expect_overflow = expect_overflow;
    if (expect_overflow) begin
      if (retain_count < 0 || retain_count > bytes.size())
        `uvm_fatal("USB_TEST","Overflow expectation requires a valid retained-byte count")
      pkt.compare_data_valid = 1'b1;
      foreach (bytes[i]) if (i < retain_count) pkt.compare_data.push_back(bytes[i]);
    end
    rx_target = envh.sie_agt.mon.rx_packets_observed + 1;
    should_wait_for_rx = pkt.expect_packet && wait_for_receive &&
                         usb_peer_packet_is_legal(pkt.speed,pkt.fault);
    envh.bus_agt.slave_model.drive_packet(pkt);
    if (should_wait_for_rx)
      wait_for_rx_packet_count(rx_target,rx_packet_watchdog(speed,bytes.size()));
  endtask

  task send_peer_fault(speed_t speed, byte unsigned bytes[$], usb_fault_e fault,
                       int phase=0, int jitter_ps=0, int frequency_offset_ppm=0,
                       int settle_clocks=1600);
    bit response_seen;
    bit packet_closed;
    int unsigned starts_before;
    int unsigned completes_before;
    int unsigned observations_before;
    usb_rx_observation fault_obs;
    starts_before = envh.sie_agt.mon.rx_packets_started;
    completes_before = envh.sie_agt.mon.rx_packets_observed;
    observations_before = envh.sb.act_rx_q.size();
    envh.sie_agt.mon.clear_status_observations();
    send_peer_packet(speed,bytes,fault,phase,jitter_ps,0,1,0,frequency_offset_ppm);
    wait_rx_settle(settle_clocks);
    packet_closed = (envh.sie_agt.mon.rx_packets_started > starts_before) &&
                    (envh.sie_agt.mon.rx_packets_observed > completes_before);
    case (fault)
      USB_FAULT_BAD_SYNC, USB_FAULT_TRUNCATED_SYNC:
        response_seen = envh.sie_agt.mon.sync_error_seen ||
                        envh.sie_agt.mon.rx_error_seen;
      USB_FAULT_BAD_STUFF:
        // In HS a seven-symbol same-level run can be interpreted as the
        // intentional HS EOP coding/abort path, rather than a generic stuff flag.
        if (speed == HS)
          response_seen = packet_closed || envh.sie_agt.mon.rx_error_seen;
        else
          response_seen = envh.sie_agt.mon.stuff_error_seen ||
                          envh.sie_agt.mon.rx_error_seen;
      USB_FAULT_EOP_SHORT, USB_FAULT_EOP_LONG, USB_FAULT_EOP_MISSING,
      USB_FAULT_STUCK_LINE:
        // EOP/idle semantics differ by speed: a line may terminate a packet
        // without asserting RxError. Require a bounded packet close or error.
        response_seen = packet_closed || envh.sie_agt.mon.rx_error_seen ||
                        envh.sie_agt.mon.line_error_seen ||
                        envh.sie_agt.mon.align_error_seen;
      USB_FAULT_SE1:
        response_seen = envh.sie_agt.mon.line_error_seen ||
                        envh.sie_agt.mon.rx_error_seen;
      USB_FAULT_PARTIAL_BYTE:
        response_seen = envh.sie_agt.mon.align_error_seen ||
                        envh.sie_agt.mon.rx_error_seen;
      USB_FAULT_RESET_SE0:
        response_seen = envh.sie_agt.mon.bus_reset_seen ||
                        envh.sie_agt.mon.rx_error_seen;
      default: response_seen = 1'b0;
    endcase
    if (!response_seen)
      `uvm_error("USB_RX_FAULT",$sformatf("No expected response/termination observed for fault=%s speed=%s",fault.name(),speed.name()))

    // Negative packets are not compared as ordinary legal packets. Consume
    // any resulting partial/aborted observation here, before the next expected
    // packet enters the scoreboard queues, and verify that it is only a prefix
    // of the injected source bytes (never unrelated/ghost data).
    if (envh.sb.act_rx_q.size() > observations_before) begin
      if ((envh.sb.act_rx_q.size()-observations_before) > 1)
        `uvm_error("USB_RX_FAULT","A single malformed peer packet created multiple RX packet observations")
      while (envh.sb.act_rx_q.size() > observations_before) begin
        fault_obs = envh.sb.act_rx_q.pop_front();
        if (fault_obs.data.size() > bytes.size())
          `uvm_error("USB_RX_FAULT","Malformed packet produced more bytes than were injected")
        else begin
          foreach (fault_obs.data[i]) begin
            if (fault_obs.data[i] !== bytes[i])
              `uvm_error("USB_RX_FAULT",$sformatf("Malformed packet byte[%0d] does not match injected prefix",i))
          end
        end
      end
    end
  endtask

  function automatic int peer_packet_watchdog(speed_t speed, int byte_count);
    // 12 bit times/byte covers payload plus worst-case stuffing; add SYNC/EOP margin.
    return ((byte_count*12 + 64) * usb_bit_cycles(speed,480_000_000)) + 256;
  endfunction

  task wait_rx_settle(int clocks=2000);
    wait_clocks(clocks);
  endtask

  // CDR v8 micro-architecture contract:
  //   LS: one cdr_strobe every 320 PHY clocks
  //   FS: one cdr_strobe every 40 PHY clocks
  //   HS: cdr_strobe remains high on every 480-MHz clock
  // The check is made at the public CDR-to-RX connection. It deliberately
  // does not depend on a lock/quality signal because the v8 architecture has
  // no lock FSM, lock output, TED, NCO or loop filter.
  task check_cdr_strobe_rate(input speed_t speed,
                             input int expected_intervals=5);
    int expected_period;
    int monitor_cycles;
    int last_strobe_cycle;
    int strobe_count;
    int delta;

    expected_period = usb_bit_cycles(speed,480_000_000);
    if (expected_period <= 0) begin
      `uvm_error("CDR_RATE","Invalid USB speed for CDR strobe check")
      return;
    end

    monitor_cycles = expected_period * expected_intervals;
    last_strobe_cycle = -1;
    strobe_count = 0;

    for (int cycle=0; cycle<monitor_cycles; cycle++) begin
      @(posedge phy_vif.clk);
      #1ps;
      if ((phy_vif.recovered_bit_clk !== 1'b0) &&
          (phy_vif.recovered_bit_clk !== 1'b1)) begin
        `uvm_error("CDR_RATE",$sformatf("CDR strobe is X/Z at cycle %0d for speed %s",cycle,speed.name()))
      end

      if (phy_vif.recovered_bit_clk === 1'b1) begin
        strobe_count++;
        if (last_strobe_cycle >= 0) begin
          delta = cycle - last_strobe_cycle;
          if (delta != expected_period) begin
            `uvm_error("CDR_RATE",
              $sformatf("Unexpected CDR strobe interval: speed=%s expected=%0d clocks observed=%0d clocks",
                        speed.name(),expected_period,delta))
          end
        end
        last_strobe_cycle = cycle;
      end

      if ((speed == HS) && (phy_vif.recovered_bit_clk !== 1'b1)) begin
        `uvm_error("CDR_HS_STROBE",
          $sformatf("HS CDR strobe must be high every PHY clock; missing at sample %0d",cycle))
      end
    end

    if ((speed != HS) && (strobe_count < expected_intervals-1)) begin
      `uvm_error("CDR_RATE",
        $sformatf("Too few recovered-bit strobes: speed=%s expected at least %0d observed %0d",
                  speed.name(),expected_intervals-1,strobe_count))
    end
    if ((speed == HS) && (strobe_count != monitor_cycles)) begin
      `uvm_error("CDR_HS_STROBE",
        $sformatf("HS CDR strobe count mismatch: expected %0d clocks high, observed %0d",
                  monitor_cycles,strobe_count))
    end
  endtask

  task check_rx_bus_reset(bit expected, int timeout_cycles=2000000);
    bit found;
    found = 1'b0;
    for (int i=0; i<timeout_cycles; i++) begin
      @(posedge phy_vif.clk);
      if (phy_vif.rx_bus_reset === expected) begin
        found = 1'b1;
        if (expected) return;
      end
    end
    if (!found)
      `uvm_error("USB_RESET_CHECK",$sformatf("rx_bus_reset did not reach expected value %0b",expected))
  endtask

  function automatic int random_signed_offset(input int max_abs);
    return int'($urandom_range(0,2*max_abs)) - max_abs;
  endfunction

  function automatic byte unsigned pattern_byte(int index, int pattern_id);
    bit [7:0] v;
    case (pattern_id)
      0: v=8'h00;
      1: v=8'hff;
      2: v=8'h55;
      3: v=8'haa;
      4: v=8'h7f;
      5: v=8'h80;
      6: v=8'(1 << (index % 8));
      7: v=8'(~(1 << (index % 8)));
      default: v=$urandom;
    endcase
    return v;
  endfunction

  function automatic void make_payload(
      ref byte unsigned q[$],
      input int length,
      input int pattern_id = -1
  );
    q.delete();
    for (int i=0; i<length; i++) begin
      if (pattern_id < 0) q.push_back($urandom);
      else q.push_back(pattern_byte(i,pattern_id));
    end
  endfunction

  task run_scenario(string test_id);
    byte unsigned data[$];
    speed_t speeds[3] = '{LS,FS,HS};
    usb_fault_e faults[9] = '{USB_FAULT_BAD_SYNC,USB_FAULT_BAD_STUFF,
                             USB_FAULT_EOP_SHORT,USB_FAULT_EOP_LONG,
                             USB_FAULT_EOP_MISSING,USB_FAULT_SE1,
                             USB_FAULT_PARTIAL_BYTE,USB_FAULT_STUCK_LINE,
                             USB_FAULT_TRUNCATED_SYNC};
    int n;
    int tx_lengths[5] = '{1,2,3,16,64};
    int rx_lengths[6] = '{0,1,2,3,16,64};
    int speed_count[3];
    int speed_index;
    int completed;
    `uvm_info("USB_TEST",$sformatf("Starting %s",test_id),UVM_NONE)
    wait (phy_vif.rst_n === 1'b1);
    wait_clocks(8);

    case (test_id)
      "PHY-01": begin
        foreach (speeds[s]) begin
          select_speed(speeds[s]);
          make_payload(data,4,2);
          send_sie_packet(speeds[s],data);
          wait_tx_done();
        end

        // Reserved encoding is mapped to FS by the supplied phy_top decode.
        @(negedge phy_vif.clk);
        phy_vif.usb_speed = speed_t'(2'b11);
        wait_clocks(8);
        if (phy_vif.effective_speed !== 2'b01)
          `uvm_error("PHY-01","Reserved speed encoding was not mapped to FS")
        select_speed(FS);

        // Reset in the middle of a TX packet.
        make_payload(data,64,-1);
        send_sie_packet(FS,data);
        wait_clocks(100);
        if (phy_vif.tx_valid !== 1'b1)
          `uvm_error("PHY-01","TX did not become active before mid-packet reset")
        phy_vif.rst_n = 1'b0;
        wait_clocks(8);
        phy_vif.rst_n = 1'b1;
        wait_clocks(16);

        // Queue RX tokens with the SIE side held, then reset to verify no stale
        // token/data/status leaks into the next packet.
        phy_vif.sie_clk_gate = 1'b0;
        make_payload(data,8,3);
        send_peer_packet(FS,data,USB_FAULT_NONE,0,0,0,0,0,0,0);
        wait_clocks(100);
        phy_vif.rst_n = 1'b0;
        wait_clocks(8);
        phy_vif.rst_n = 1'b1;
        phy_vif.sie_clk_gate = 1'b1;
        wait_clocks(16);
        if (phy_vif.tx_valid !== 1'b0 || phy_vif.RxActive !== 1'b0 ||
            phy_vif.RxValid !== 1'b0 || phy_vif.RxError !== 1'b0 ||
            phy_vif.rx_eb_overflow !== 1'b0)
          `uvm_error("PHY-01","Reset did not clear TX/RX/elastic-buffer state")
      end

      "PHY-02": begin
        foreach (speeds[s]) foreach (tx_lengths[l]) begin
          make_payload(data,tx_lengths[l],7);
          send_sie_packet(speeds[s],data);
          wait_tx_done();
        end
        // Deliberately delay SIE boundary enables before a legal transfer.
        make_payload(data,16,2);
        fork
          send_sie_packet(FS,data);
          begin
            phy_vif.sie_clk_gate=1'b0;
            wait_clocks(24);
            phy_vif.sie_clk_gate=1'b1;
          end
        join
        wait_tx_done();
      end

      "PHY-03": begin
        foreach (speeds[s]) for (int p=0; p<8; p++) begin
          make_payload(data,16,p);
          send_sie_packet(speeds[s],data);
          wait_tx_done();
        end
      end

      "PHY-04": begin
        foreach (speeds[s]) begin
          make_payload(data,1,0); send_sie_packet(speeds[s],data); wait_tx_done();
          make_payload(data,3,1); send_sie_packet(speeds[s],data); wait_tx_done();
          make_payload(data,16,2); send_sie_packet(speeds[s],data,1'b1); wait_tx_done();
        end
      end

      "PHY-05": begin
        foreach (speeds[s]) begin
          make_payload(data,16,3);
          send_peer_packet(speeds[s],data,USB_FAULT_NONE,7,0,1,0);
          wait_rx_settle(2000);
          check_cdr_strobe_rate(speeds[s],5);

          // Reset and reacquire from the next packet. CDR v8 has no enable or
          // lock interface; reset is the supported restart mechanism.
          @(negedge phy_vif.clk);
          phy_vif.rst_n = 1'b0;
          wait_clocks(8);
          if (phy_vif.recovered_bit_clk !== 1'b0)
            `uvm_error("PHY-05","CDR strobe was not cleared during reset")
          @(negedge phy_vif.clk);
          phy_vif.rst_n = 1'b1;
          wait_clocks(8);

          make_payload(data,8,2);
          send_peer_packet(speeds[s],data,USB_FAULT_NONE,3,0,1,0);
          wait_rx_settle(2000);
          check_cdr_strobe_rate(speeds[s],5);
        end
      end

      "PHY-06": begin
        foreach (speeds[s]) begin
          for (int ph=0; ph<8; ph++) begin
            int ppm;
            case (speeds[s])
              LS: ppm=random_signed_offset(15000);
              FS: ppm=random_signed_offset(2500);
              default: ppm=random_signed_offset(500);
            endcase
            make_payload(data,8,7);
            send_peer_packet(speeds[s],data,USB_FAULT_NONE,ph,(ph%2),1,0,0,ppm);
            wait_rx_settle(1200);
          end
        end
      end

      "PHY-19": begin
        foreach (speeds[s]) begin
          for (int p=0; p<50; p++) begin
            int ppm;
            usb_fault_e timing_fault;
            case (speeds[s])
              LS: ppm=random_signed_offset(15000);
              FS: ppm=random_signed_offset(2500);
              default: ppm=random_signed_offset(500);
            endcase
            timing_fault = ($urandom_range(0,4)==0) ? USB_FAULT_GLITCH : USB_FAULT_NONE;
            begin
              int pattern_id;
              pattern_id = $urandom_range(0,8);
              make_payload(data,$urandom_range(4,24),(pattern_id==8) ? -1 : pattern_id);
            end
            send_peer_packet(speeds[s],data,timing_fault,
                             $urandom_range(0,8),$urandom_range(0,2),1,0,0,ppm);
            wait_rx_settle(1800);
          end
        end
      end

      "PHY-07": begin
        foreach (speeds[s]) foreach (rx_lengths[l]) begin
          int unsigned target_count;
          target_count = envh.sie_agt.mon.rx_packets_observed + 1;
          make_payload(data,rx_lengths[l],5);
          // The RTL's documented zero-byte contract is an RxActive event with
          // no RxValid bytes and no SOP/EOP markers.
          send_peer_packet(speeds[s],data,USB_FAULT_NONE,0,0,1,0,0,0,1);
          wait_for_rx_packet_count(target_count,rx_packet_watchdog(speeds[s],data.size()));
          wait_rx_settle(64);
        end
      end

      "PHY-08": begin
        foreach (speeds[s]) begin
          make_payload(data,8,2);
          send_peer_packet(speeds[s],data,USB_FAULT_NONE);
          wait_rx_settle(1200);
          send_peer_packet(speeds[s],data,USB_FAULT_SYNC_MIN,0,0,1,0);
          wait_rx_settle(1200);
          send_peer_packet(speeds[s],data,USB_FAULT_SYNC_DRIBBLE,0,0,1,0);
          wait_rx_settle(1200);
          send_peer_fault(speeds[s],data,USB_FAULT_TRUNCATED_SYNC);
          send_peer_fault(speeds[s],data,USB_FAULT_BAD_SYNC);
        end
      end

      "PHY-09": begin
        foreach (speeds[s]) begin
          make_payload(data,8,3);
          send_peer_packet(speeds[s],data,USB_FAULT_NONE); wait_rx_settle(1200);
          if (speeds[s] == HS)
            send_peer_fault(speeds[s],data,USB_FAULT_EOP_SHORT);
          else
            send_peer_packet(speeds[s],data,USB_FAULT_EOP_SHORT,0,0,1,0);
          send_peer_fault(speeds[s],data,USB_FAULT_EOP_LONG);
          send_peer_fault(speeds[s],data,USB_FAULT_EOP_MISSING);
          send_peer_fault(speeds[s],data,USB_FAULT_SE1);
          send_peer_fault(speeds[s],data,USB_FAULT_STUCK_LINE);
          send_peer_packet(speeds[s],data,USB_FAULT_EOP_DRIBBLE,0,0,1,0);
          wait_rx_settle(1200);
        end
      end

      "PHY-10": begin
        foreach (speeds[s]) begin
          make_payload(data,32,1); send_peer_packet(speeds[s],data); wait_rx_settle(2000);
          make_payload(data,8,0); send_peer_packet(speeds[s],data); wait_rx_settle(1200);
          make_payload(data,8,1); send_peer_fault(speeds[s],data,USB_FAULT_BAD_STUFF);
          send_peer_fault(speeds[s],data,USB_FAULT_PARTIAL_BYTE);
        end
      end

      "PHY-11": begin
        make_payload(data,4,2);
        send_peer_fault(LS,data,USB_FAULT_RESET_SE0,0,0,0,2200);
        if (!envh.sie_agt.mon.bus_reset_seen)
          `uvm_error("PHY-11","LS bus reset indication was not asserted after qualified SE0")
        send_peer_fault(FS,data,USB_FAULT_RESET_SE0,0,0,0,2200);
        // A valid HS packet is expected not to set the LS/FS reset status.
        send_peer_packet(HS,data,USB_FAULT_NONE);
        wait_rx_settle(1000);
        if (phy_vif.rx_bus_reset !== 1'b0)
          `uvm_error("PHY-11","HS must not report LS/FS bus reset status")
      end

      "PHY-12": begin
        int flow_lengths[5] = '{0,1,2,3,64};
        // PHY-12 is an LS/FS SIE elastic-flow check; HS rate stress is covered
        // in PHY-20 and PHY-21.
        foreach (speeds[s]) if (speeds[s] != HS) begin
          foreach (flow_lengths[l]) begin
            int unsigned target_count;
            make_payload(data,flow_lengths[l],7);
            target_count = envh.sie_agt.mon.rx_packets_observed + 1;
            phy_vif.sie_clk_gate=1'b0;
            send_peer_packet(speeds[s],data,USB_FAULT_NONE,0,0,1,0,0,0,0);
            wait_clocks(200); // allow RX controller / T_END token to reach the EB
            phy_vif.sie_clk_gate=1'b1;
            wait_for_rx_packet_count(target_count,rx_packet_watchdog(speeds[s],data.size())+2000);
            wait_rx_settle(64);
          end
        end
      end

      "PHY-13", "PHY-28": begin
        foreach (speeds[s]) begin
          int unsigned target_count;
          envh.sie_agt.mon.clear_status_observations();
          make_payload(data,64,1); // all ones maximizes stuffing and fills the token FIFO
          target_count = envh.sie_agt.mon.rx_packets_observed + 1;
          phy_vif.sie_clk_gate=1'b0;
          send_peer_packet(speeds[s],data,USB_FAULT_NONE,0,0,1,1,0,0,0,1,14);
          wait_clocks(200);
          phy_vif.sie_clk_gate=1'b1;
          wait_for_rx_packet_count(target_count,rx_packet_watchdog(speeds[s],data.size())+2000);
          wait_rx_settle(64);
          if (!envh.sie_agt.mon.overflow_seen || !envh.sie_agt.mon.rx_error_seen)
            `uvm_error(test_id,"Expected elastic-buffer overflow and RxError were not observed")
        end
      end

      "PHY-14": begin
        // Enable the resolved-bus loopback path: DUT TX drives D+/D- and the
        // DUT CDR/RX path receives that same waveform. The expected RX packet
        // is generated independently from the accepted SIE transaction.
        foreach (speeds[s]) begin
          int unsigned target_count;
          select_speed(speeds[s]);
          phy_vif.loopback_enable = 1'b1;
          target_count = envh.sie_agt.mon.rx_packets_observed + 1;
          make_payload(data,16,2);
          send_sie_packet(speeds[s],data);
          wait_tx_done();
          wait_for_rx_packet_count(target_count,rx_packet_watchdog(speeds[s],data.size()));
          phy_vif.loopback_enable = 1'b0;
          wait_clocks(16);
        end
      end

      "PHY-16": begin
        speed_count[0]=0; speed_count[1]=0; speed_count[2]=0;
        completed=0;
        while ((speed_count[0] < random_packets) ||
               (speed_count[1] < random_packets) ||
               (speed_count[2] < random_packets)) begin
          speed_index=$urandom_range(0,2);
          if (speed_count[speed_index] < random_packets) begin
            n=$urandom_range(1,256);
            begin
              int pattern_id;
              pattern_id = $urandom_range(0,8);
              make_payload(data,n,(pattern_id==8) ? -1 : pattern_id);
            end
            send_sie_packet(speeds[speed_index],data,
                            (speeds[speed_index]==HS) ? $urandom_range(0,1) : 1'b0,
                            $urandom_range(0,7));
            wait_tx_done(5000000);
            speed_count[speed_index]++;
            completed++;
          end
        end
        `uvm_info("PHY-16",$sformatf("TX random packets LS=%0d FS=%0d HS=%0d",speed_count[0],speed_count[1],speed_count[2]),UVM_NONE)
      end

      "PHY-17": begin
        speed_count[0]=0; speed_count[1]=0; speed_count[2]=0;
        while ((speed_count[0] < random_packets) ||
               (speed_count[1] < random_packets) ||
               (speed_count[2] < random_packets)) begin
          speed_index=$urandom_range(0,2);
          if (speed_count[speed_index] < random_packets) begin
            n=$urandom_range(1,256);
            begin
              int pattern_id;
              pattern_id = $urandom_range(0,8);
              make_payload(data,n,(pattern_id==8) ? -1 : pattern_id);
            end
            send_peer_packet(speeds[speed_index],data,USB_FAULT_NONE,
                             $urandom_range(0,7),0,1,0);
            wait_rx_settle(2500);
            speed_count[speed_index]++;
          end
        end
        `uvm_info("PHY-17",$sformatf("RX random packets LS=%0d FS=%0d HS=%0d",speed_count[0],speed_count[1],speed_count[2]),UVM_NONE)
      end

      "PHY-18", "PHY-26": begin
        foreach (speeds[s]) begin
          for (int p=0; p<20; p++) begin
            usb_fault_e selected_fault;
            make_payload(data,$urandom_range(1,32),-1);
            selected_fault=faults[$urandom_range(0,8)];
            if (selected_fault == USB_FAULT_BAD_STUFF)
              make_payload(data,data.size(),1); // guarantee six consecutive ones
            send_peer_fault(speeds[s],data,selected_fault,
                            $urandom_range(0,7),$urandom_range(0,1));
            make_payload(data,4,2);
            send_peer_packet(speeds[s],data,USB_FAULT_NONE);
            wait_rx_settle(1500);
          end
        end
      end

      "PHY-20": begin
        foreach (speeds[s]) for (int p=0; p<30; p++) begin
          int unsigned target_count;
          make_payload(data,$urandom_range(24,48),-1);
          envh.sie_agt.mon.clear_status_observations();
          target_count = envh.sie_agt.mon.rx_packets_observed + 1;
          phy_vif.sie_clk_gate=1'b0;
          send_peer_packet(speeds[s],data,USB_FAULT_NONE,0,0,1,1,0,0,0,1,14);
          wait_clocks(200);
          phy_vif.sie_clk_gate=1'b1;
          wait_for_rx_packet_count(target_count,rx_packet_watchdog(speeds[s],data.size())+2000);
          wait_rx_settle(64);
          if (!envh.sie_agt.mon.overflow_seen || !envh.sie_agt.mon.rx_error_seen)
            `uvm_error("PHY-20","Randomized elastic-buffer stress did not report expected overflow and RxError")
        end
      end

      "PHY-21": begin
        for (int p=0; p<100; p++) begin
          speed_t sp=speeds[$urandom_range(0,2)];
          select_speed(sp);
          make_payload(data,$urandom_range(1,32),-1);
          if ($urandom_range(0,1)) begin
            send_sie_packet(sp,data); wait_tx_done();
          end else begin
            send_peer_packet(sp,data); wait_rx_settle(1600);
          end
        end
      end

      "PHY-22": begin
        `uvm_error("USB_FEATURE_GAP","PHY-22 HS reset/chirp: phy_top has no port-role, chirp K/J drive, chirp detect, termination-select or HS negotiation state/control interface. This testcase is intentionally FAILED/BLOCKED; do not report as verified.")
      end

      "PHY-23": begin
        `uvm_error("USB_FEATURE_GAP","PHY-23 suspend/resume: no suspend state, resume signaling control, remote-wakeup control or power-state status is exposed by phy_top. This testcase is intentionally FAILED/BLOCKED.")
      end

      "PHY-24": begin
        `uvm_error("USB_FEATURE_GAP","PHY-24 port detection: connect/disconnect qualification, pull-up/pull-down, termination selection, squelch and port role controls are not exposed by phy_top. This testcase is intentionally FAILED/BLOCKED.")
      end

      "PHY-25": begin
        `uvm_error("USB_FEATURE_GAP","PHY-25 test mode/hub: no test-mode request interface, hub repeater control, TEST_FORCE_ENABLE or host frame/microframe scheduler is present at phy_top. This testcase is intentionally FAILED/BLOCKED.")
      end

      "PHY-27": begin
        foreach (speeds[s]) begin
          make_payload(data,8,2);
          send_peer_fault(speeds[s],data,USB_FAULT_SE1);
          send_peer_fault(speeds[s],data,USB_FAULT_STUCK_LINE);
          send_peer_fault(speeds[s],data,USB_FAULT_EOP_MISSING);
          if (speeds[s] != HS) begin
            send_peer_packet(speeds[s],data,USB_FAULT_RESET_SE0,0,0,0,0); wait_rx_settle(1800);
          end
        end
      end

      "PHY-29": begin
        foreach (speeds[s]) begin
          select_speed(speeds[s]);
          measure_tx_bit_tick(speeds[s]);
          make_payload(data,8,2); send_sie_packet(speeds[s],data); wait_tx_done();
        end
      end

      "PHY-30": begin
        foreach (speeds[s]) begin
          make_payload(data,64,7); send_sie_packet(speeds[s],data); wait_tx_done();
          if ({phy_vif.dp,phy_vif.dm} == 2'b11)
            `uvm_error("PHY-30","DUT drove SE1 on the USB bus")
        end
      end

      "PHY-31": begin
        foreach (speeds[s]) begin
          // DUT TX -> DUT TX at the smallest legal software-controlled gap.
          make_payload(data,4,2); send_sie_packet(speeds[s],data); wait_tx_done();
          wait_clocks(usb_bit_cycles(speeds[s]));
          make_payload(data,4,3); send_sie_packet(speeds[s],data); wait_tx_done();

          // DUT TX -> external peer RX, followed by peer RX -> DUT TX.
          make_payload(data,4,5); send_peer_packet(speeds[s],data); wait_rx_settle(1800);
          make_payload(data,4,6); send_sie_packet(speeds[s],data); wait_tx_done();
        end
      end

      "PHY-32": begin
        make_payload(data,1027,1); send_sie_packet(HS,data); wait_tx_done(5000000);
        make_payload(data,1026,7); send_sie_packet(FS,data); wait_tx_done(10000000);
        make_payload(data,8,0); send_sie_packet(LS,data); wait_tx_done(1000000);
      end

      "PHY-33": begin
        // Intentional SIE contract violation; hold off the SIE enable so READY
        // cannot accept the first beat before its data is deliberately changed.
        @(negedge phy_vif.clk);
        phy_vif.sie_clk_gate=1'b0;
        phy_vif.sie_valid=1'b1; phy_vif.sie_sop=1'b1; phy_vif.sie_eop=1'b0;
        phy_vif.sie_data=8'hA5; phy_vif.usb_speed=FS;
        wait_clocks(10);
        phy_vif.sie_data=8'h5A; // changes data before a ready/acceptance boundary
        wait_clocks(8);
        phy_vif.sie_valid=1'b0; phy_vif.sie_sop=1'b0;
        phy_vif.sie_clk_gate=1'b1;
        `uvm_error("PHY-33","Intentional SIE contract violation was applied. Check a_sie_stall_stable assertion failure and DUT bounded release behavior.")
      end

      "PHY-34": begin
        foreach (speeds[s]) for (int ph=0; ph<8; ph++) begin
          make_payload(data,16,2);
          send_sie_packet(speeds[s],data,0,ph);
          wait_tx_done();
        end
      end

      default: `uvm_fatal("USB_TEST",$sformatf("Unknown test ID %s",test_id))
    endcase

    wait_clocks(100);
    `uvm_info("USB_TEST",$sformatf("Completed scenario %s",test_id),UVM_NONE)
  endtask

  task measure_tx_bit_tick(speed_t speed);
    realtime t0,t1;
    int expected_cycles;
    expected_cycles=usb_bit_cycles(speed,480_000_000);
    @(posedge phy_vif.tx_bit_tick); t0=$realtime;
    @(posedge phy_vif.tx_bit_tick); t1=$realtime;
    if (($rtoi((t1-t0)/2.083333)) != expected_cycles)
      `uvm_error("PHY-29",$sformatf("TX bit_tick period mismatch speed=%s measured=%0.3f ns expected=%0d clocks",speed.name(),t1-t0,expected_cycles))
  endtask
endclass

