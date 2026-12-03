`uvm_analysis_imp_decl(_tx_expected)
`uvm_analysis_imp_decl(_tx_wire)
`uvm_analysis_imp_decl(_rx_expected)
`uvm_analysis_imp_decl(_rx_observed)

class usb_phy_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(usb_phy_scoreboard)

  uvm_analysis_imp_tx_expected #(usb_sie_packet, usb_phy_scoreboard) tx_expected_imp;
  uvm_analysis_imp_tx_wire     #(usb_wire_packet, usb_phy_scoreboard) tx_wire_imp;
  uvm_analysis_imp_rx_expected #(usb_peer_packet, usb_phy_scoreboard) rx_expected_imp;
  uvm_analysis_imp_rx_observed #(usb_rx_observation, usb_phy_scoreboard) rx_observed_imp;

  usb_sie_packet      exp_tx_q[$];
  usb_wire_packet     act_tx_q[$];
  usb_peer_packet     exp_rx_q[$];
  usb_rx_observation  act_rx_q[$];

  int tx_packets_checked, tx_errors;
  int rx_packets_checked, rx_errors;
  int tx_bytes_checked, rx_bytes_checked;

  function new(string name="usb_phy_scoreboard", uvm_component parent=null);
    super.new(name,parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    tx_expected_imp = new("tx_expected_imp",this);
    tx_wire_imp     = new("tx_wire_imp",this);
    rx_expected_imp = new("rx_expected_imp",this);
    rx_observed_imp = new("rx_observed_imp",this);
  endfunction

  function void write_tx_expected(usb_sie_packet t);
    exp_tx_q.push_back(t);
    compare_tx_queues();
  endfunction

  function void write_tx_wire(usb_wire_packet t);
    act_tx_q.push_back(t);
    compare_tx_queues();
  endfunction

  function void write_rx_expected(usb_peer_packet t);
    usb_peer_packet exp;
    if (t.expect_packet && usb_peer_packet_is_legal(t.speed,t.fault)) begin
      exp = usb_peer_packet::type_id::create("rx_expected_copy");
      exp.speed = t.speed;
      if (t.compare_data_valid) exp.data = t.compare_data;
      else                      exp.data = t.data;
      exp.expect_overflow = t.expect_overflow;
      exp.expect_error = t.expect_error;
      exp.expect_packet = t.expect_packet;
      exp.fault = t.fault;
      exp_rx_q.push_back(exp);
    end
    compare_rx_queues();
  endfunction

  function void write_rx_observed(usb_rx_observation t);
    act_rx_q.push_back(t);
    compare_rx_queues();
  endfunction

  function void compare_tx_queues();
    byte unsigned decoded[$];
    bit protocol_error;
    string reason;
    usb_sie_packet exp;
    usb_wire_packet act;
    while (exp_tx_q.size() && act_tx_q.size()) begin
      exp = exp_tx_q.pop_front();
      act = act_tx_q.pop_front();
      decode_tx_wire(act,exp.sof_packet,decoded,protocol_error,reason);
      tx_packets_checked++;
      if (act.speed != exp.speed) begin
        tx_errors++;
        `uvm_error("USB_TX_SB",$sformatf("TX speed mismatch: accepted SIE speed=%s captured wire speed=%s",exp.speed.name(),act.speed.name()))
      end
      if (protocol_error) begin
        tx_errors++;
        `uvm_error("USB_TX_SB",$sformatf("TX wire decode error at speed=%s: %s",act.speed.name(),reason))
      end
      if (decoded.size() != exp.data.size()) begin
        tx_errors++;
        `uvm_error("USB_TX_SB",$sformatf("TX byte count mismatch speed=%s expected=%0d actual=%0d",exp.speed.name(),exp.data.size(),decoded.size()))
      end else begin
        foreach (exp.data[i]) begin
          tx_bytes_checked++;
          if (decoded[i] !== exp.data[i]) begin
            tx_errors++;
            `uvm_error("USB_TX_SB",$sformatf("TX mismatch byte[%0d] expected=0x%02h actual=0x%02h speed=%s",i,exp.data[i],decoded[i],exp.speed.name()))
          end
        end
      end
    end
  endfunction

  function void decode_tx_wire(usb_wire_packet pkt,
                               input bit expected_sof,
                               output byte unsigned bytes[$],
                               output bit protocol_error,
                               output string reason);
    int sync_len;
    int eop_start;
    int run_count;
    int hs_eop_length;
    int hs_eop_actual_length;
    int expected_bit_cycles;
    realtime expected_bit_period_ns;
    realtime measured_bit_period_ns;
    realtime bit_period_tolerance_ns;
    logic [1:0] prev_line;
    logic [1:0] sym;
    logic [1:0] exp_line;
    bit bit_value;
    bit [7:0] acc;
    int bit_pos;
    int ones_count;
    bytes.delete();
    protocol_error = 1'b0;
    reason = "";
    sync_len = (pkt.speed == HS) ? 32 : 8;
    if (pkt.symbols.size() < sync_len + 1) begin
      protocol_error = 1'b1;
      reason = "packet shorter than SYNC plus payload/EOP";
      return;
    end
    if (pkt.symbol_times.size() != pkt.symbols.size()) begin
      protocol_error = 1'b1;
      reason = "wire monitor symbol/timestamp queue size mismatch";
      return;
    end

    // Measure every captured symbol interval on the actual D+/D- TX waveform.
    // The delivered top is parameterized at 480 MHz; one symbol must occupy
    // exactly 320/40/1 reference clocks for LS/FS/HS respectively.
    expected_bit_cycles = usb_bit_cycles(pkt.speed,480_000_000);
    expected_bit_period_ns = expected_bit_cycles * (1.0e9/480_000_000.0);
    bit_period_tolerance_ns = 0.5 * (1.0e9/480_000_000.0);
    for (int t=1; t<pkt.symbol_times.size(); t++) begin
      measured_bit_period_ns = pkt.symbol_times[t] - pkt.symbol_times[t-1];
      if ((measured_bit_period_ns < expected_bit_period_ns-bit_period_tolerance_ns) ||
          (measured_bit_period_ns > expected_bit_period_ns+bit_period_tolerance_ns)) begin
        protocol_error = 1'b1;
        reason = $sformatf("TX symbol interval[%0d] measured=%0.3f ns expected=%0.3f ns (%0d clocks)",
                           t,measured_bit_period_ns,expected_bit_period_ns,expected_bit_cycles);
        return;
      end
    end

    // Check the nominal source SYNC independently from the data decoder.
    exp_line = usb_j_state(pkt.speed);
    for (int s=0; s<sync_len; s++) begin
      bit sync_data;
      sync_data = (s == sync_len-1);
      if (!sync_data) exp_line = ~exp_line;
      if (pkt.symbols[s] !== exp_line) begin
        protocol_error = 1'b1;
        reason = $sformatf("SYNC symbol[%0d] expected=%b actual=%b",s,exp_line,pkt.symbols[s]);
        return;
      end
    end

    // Locate EOP independently: SE0 for LS/FS, 8 same-polarity symbols for HS.
    eop_start = -1;
    if (pkt.speed != HS) begin
      for (int i=sync_len; i<pkt.symbols.size(); i++) begin
        if (pkt.symbols[i] == 2'b00) begin eop_start=i; break; end
      end
      if (eop_start < 0) begin
        protocol_error = 1'b1;
        reason = "FS/LS EOP SE0 not found";
        return;
      end
      if (eop_start+2 >= pkt.symbols.size() || pkt.symbols[eop_start+1] != 2'b00 ||
          pkt.symbols[eop_start+2] != usb_j_state(pkt.speed)) begin
        protocol_error = 1'b1;
        reason = "FS/LS EOP is not SE0, SE0, J";
      end
      if (pkt.symbols.size() != eop_start+3) begin
        protocol_error = 1'b1;
        reason = $sformatf("FS/LS TX capture contains %0d symbols after EOP start; expected exactly 3",pkt.symbols.size()-eop_start);
      end
    end else begin
      prev_line = pkt.symbols[sync_len-1];
      run_count = 1;
      for (int i=sync_len; i<pkt.symbols.size(); i++) begin
        sym = pkt.symbols[i];
        if (sym == prev_line) run_count++;
        else run_count = 1;
        prev_line = sym;
        if (run_count >= 8) begin eop_start = i-7; break; end
      end
      if (eop_start < 0) begin
        protocol_error = 1'b1;
        reason = "HS eight-identical-symbol EOP not found";
        return;
      end
      hs_eop_length = expected_sof ? 40 : 8;
      if (eop_start + hs_eop_length > pkt.symbols.size()) begin
        protocol_error = 1'b1;
        reason = $sformatf("HS EOP too short: expected %0d symbols",hs_eop_length);
        return;
      end
      if (eop_start == 0 ||
          pkt.symbols[eop_start] !== ~pkt.symbols[eop_start-1]) begin
        protocol_error = 1'b1;
        reason = "HS EOP polarity is not opposite to the final data symbol";
      end
      hs_eop_actual_length = 0;
      for (int j=eop_start; j<pkt.symbols.size(); j++) begin
        if (pkt.symbols[j] !== pkt.symbols[eop_start]) break;
        hs_eop_actual_length++;
      end
      if (hs_eop_actual_length != hs_eop_length) begin
        protocol_error = 1'b1;
        reason = $sformatf("HS EOP length mismatch: expected=%0d actual=%0d",hs_eop_length,hs_eop_actual_length);
      end
    end

    // NRZI decode and de-stuff the payload. Final SYNC one seeds the run count.
    prev_line = pkt.symbols[sync_len-1];
    ones_count = 1;
    bit_pos = 0;
    acc = '0;
    for (int i=sync_len; i<eop_start; i++) begin
      sym = pkt.symbols[i];
      if ((sym != usb_j_state(pkt.speed)) && (sym != usb_k_state(pkt.speed))) begin
        protocol_error = 1'b1;
        reason = "non-J/K line symbol inside packet data";
        continue;
      end
      bit_value = (sym == prev_line); // NRZI: unchanged=1, transition=0
      prev_line = sym;
      if (ones_count == 6) begin
        if (bit_value !== 1'b0) begin
          protocol_error = 1'b1;
          reason = "missing stuffed zero after six consecutive ones";
        end
        ones_count = 0;
      end else begin
        acc[bit_pos] = bit_value;
        bit_pos++;
        if (bit_pos == 8) begin
          bytes.push_back(acc);
          bit_pos = 0;
          acc = '0;
        end
        if (bit_value) ones_count++;
        else           ones_count = 0;
      end
    end
    if (bit_pos != 0) begin
      protocol_error = 1'b1;
      reason = $sformatf("payload ended with %0d residual bits (not byte aligned)",bit_pos);
    end
  endfunction

  function void compare_rx_queues();
    usb_peer_packet exp;
    usb_rx_observation act;
    while (exp_rx_q.size() && act_rx_q.size()) begin
      exp = exp_rx_q.pop_front();
      act = act_rx_q.pop_front();
      rx_packets_checked++;
      if (act.speed != exp.speed) begin
        rx_errors++;
        `uvm_error("USB_RX_SB",$sformatf("RX speed mismatch: peer speed=%s observed speed=%s",exp.speed.name(),act.speed.name()))
      end
      if (act.data.size() != exp.data.size()) begin
        rx_errors++;
        `uvm_error("USB_RX_SB",$sformatf("RX byte count mismatch speed=%s expected=%0d actual=%0d",exp.speed.name(),exp.data.size(),act.data.size()))
      end else begin
        foreach (exp.data[i]) begin
          rx_bytes_checked++;
          if (act.data[i] !== exp.data[i]) begin
            rx_errors++;
            `uvm_error("USB_RX_SB",$sformatf("RX mismatch byte[%0d] expected=0x%02h actual=0x%02h speed=%s",i,exp.data[i],act.data[i],exp.speed.name()))
          end
        end
      end
      if (exp.expect_overflow) begin
        if (!act.overflow || !act.rx_error) begin
          rx_errors++;
          `uvm_error("USB_RX_SB",$sformatf("Expected EB overflow status: overflow=%0b RxError=%0b",act.overflow,act.rx_error))
        end
        if (act.stuff_error || act.align_error || act.line_error) begin
          rx_errors++;
          `uvm_error("USB_RX_SB","Unexpected non-overflow RX error flag during EB overflow test")
        end
      end else if (act.rx_error || act.stuff_error || act.align_error || act.line_error) begin
        rx_errors++;
        `uvm_error("USB_RX_SB","Unexpected RX error flag on a legal peer packet")
      end
      // The supplied rx_ctrl contract explicitly produces no DataOut, SOP or
      // EOP for a SYNC+EOP packet with no complete byte. RxActive still frames
      // the event, so an empty expected packet is checked without byte markers.
      if (exp.data.size() == 0) begin
        if (act.saw_sop || act.saw_eop) begin
          rx_errors++;
          `uvm_error("USB_RX_SB","Zero-byte packet unexpectedly asserted RX SOP/EOP")
        end
      end else if (exp.expect_overflow) begin
        if (!act.saw_sop) begin
          rx_errors++;
          `uvm_error("USB_RX_SB","Overflowed RX packet lost its first-byte SOP marker")
        end
        // The final source byte, which carries EOP, may be among the dropped
        // bytes. The ordered retained prefix is checked above; T_END reports overflow.
      end else if (!act.saw_sop || !act.saw_eop) begin
        rx_errors++;
        `uvm_error("USB_RX_SB",$sformatf("RX packet markers missing: SOP=%0b EOP=%0b",act.saw_sop,act.saw_eop))
      end
    end
  endfunction

  function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    compare_tx_queues();
    compare_rx_queues();
    if (exp_tx_q.size() != 0) begin
      tx_errors += exp_tx_q.size();
      `uvm_error("USB_TX_SB",$sformatf("%0d expected TX packets had no captured wire packet",exp_tx_q.size()))
    end
    if (act_tx_q.size() != 0) begin
      tx_errors += act_tx_q.size();
      `uvm_error("USB_TX_SB",$sformatf("%0d unexpected DUT TX wire packets",act_tx_q.size()))
    end
    if (exp_rx_q.size() != 0) begin
      rx_errors += exp_rx_q.size();
      `uvm_error("USB_RX_SB",$sformatf("%0d legal peer RX packets were not observed",exp_rx_q.size()))
    end
    if (act_rx_q.size() != 0) begin
      rx_errors += act_rx_q.size();
      `uvm_error("USB_RX_SB",$sformatf("%0d unexpected RX packets were observed",act_rx_q.size()))
    end
  endfunction

  function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("USB_SB_REPORT",
      $sformatf("\n=========== USB PHY SCOREBOARD ===========\nTX packets=%0d bytes=%0d errors=%0d\nRX packets=%0d bytes=%0d errors=%0d\nRESULT=%s\n===========================================",
      tx_packets_checked,tx_bytes_checked,tx_errors,rx_packets_checked,rx_bytes_checked,rx_errors,
      ((tx_errors+rx_errors)==0) ? "PASS" : "FAIL"),UVM_NONE)
    if (tx_errors+rx_errors != 0)
      `uvm_error("USB_SB_REPORT","USB PHY scoreboard reported mismatches")
  endfunction
endclass
