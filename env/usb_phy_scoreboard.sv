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
  int total_checks_passed, total_checks_failed;
  int tx_packet_index, rx_packet_index;

  // Every scoreboard comparison is printed in an Expected / Actual / Result form.
  // UVM_NONE keeps these concise compare rows visible at the default verbosity.
  function void log_compare(string direction,
                            int packet_id,
                            string field_name,
                            string expected_value,
                            string actual_value,
                            bit passed);
    string result_text;
    result_text = passed ? "PASS" : "FAIL";
    if (passed) total_checks_passed++;
    else        total_checks_failed++;
    `uvm_info("USB_COMPARE",
      $sformatf("[%s] PKT[%0d] %-20s EXPECTED={%s} ACTUAL={%s} RESULT=%s",
                direction, packet_id, field_name, expected_value,
                actual_value, result_text), UVM_NONE)
  endfunction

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
    bit timing_ok;
    string reason;
    string actual_text;
    string expected_text;
    usb_sie_packet exp;
    usb_wire_packet act;
    int packet_id;
    int errors_before;
    int expected_cycles;
    realtime expected_period_ns;
    realtime tolerance_ns;
    realtime pair_tolerance_ns;
    realtime measured_min_ns;
    realtime measured_max_ns;
    realtime measured_ns;
    realtime max_abs_error_ns;
    realtime max_pair_error_ns;
    realtime total_actual_ns;
    realtime average_period_ns;
    realtime rate_error_ppm;
    int total_expected_bits;
    int bad_interval;
    int eop_se0_start_idx;
    int eop_j_idx;
    realtime eop_width_ns;
    realtime eop_min_ns;
    realtime eop_max_ns;
    bit eop_width_ok;
    while (exp_tx_q.size() && act_tx_q.size()) begin
      exp = exp_tx_q.pop_front();
      act = act_tx_q.pop_front();
      packet_id = tx_packet_index++;
      errors_before = tx_errors;
      decode_tx_wire(act,exp.sof_packet,decoded,protocol_error,reason);
      tx_packets_checked++;

      // Speed comparison.
      log_compare("TX",packet_id,"Speed",exp.speed.name(),act.speed.name(),
                  act.speed == exp.speed);
      if (act.speed != exp.speed) begin
        tx_errors++;
        `uvm_error("USB_TX_SB",$sformatf("TX speed mismatch: accepted SIE speed=%s captured wire speed=%s",exp.speed.name(),act.speed.name()))
      end

      // Measure actual pad transitions asynchronously. The nominal symbol
      // sampler is used only to reconstruct the serial bitstream; it is NOT
      // used as a self-referential timing measurement.
      expected_cycles = usb_bit_cycles(act.speed,480_000_000);
      expected_period_ns = expected_cycles * (1.0e9/480_000_000.0);
      case (act.speed)
        LS: begin
          tolerance_ns = 25.0; // USB 2.0 7.1.13.1.1 consecutive-transition jitter
          pair_tolerance_ns = 10.0;
        end
        FS: begin
          tolerance_ns = 2.0;
          pair_tolerance_ns = 1.0;
        end
        default: begin
          tolerance_ns = 0.001; // digital edge-grid check only; HS eye is analog
          pair_tolerance_ns = 0.001;
        end
      endcase
      measured_min_ns = 1.0e30;
      measured_max_ns = 0.0;
      timing_ok = 1'b1;
      bad_interval = -1;
      max_abs_error_ns = 0.0;
      max_pair_error_ns = 0.0;
      total_actual_ns = 0.0;
      total_expected_bits = 0;
      average_period_ns = 0.0;
      rate_error_ppm = 0.0;

      if ((act.line_edge_times.size() < 2) ||
          (act.line_edge_states.size() != act.line_edge_times.size())) begin
        timing_ok = 1'b0;
      end else begin
        for (int t=1; t<act.line_edge_times.size(); t++) begin
          int gap_bits;
          realtime expected_gap_ns;
          realtime residual_ns;
          measured_ns = act.line_edge_times[t] - act.line_edge_times[t-1];
          if (measured_ns < measured_min_ns) measured_min_ns = measured_ns;
          if (measured_ns > measured_max_ns) measured_max_ns = measured_ns;
          gap_bits = $rtoi((measured_ns / expected_period_ns) + 0.5);
          if (gap_bits < 1) gap_bits = 1;
          expected_gap_ns = gap_bits * expected_period_ns;
          residual_ns = measured_ns - expected_gap_ns;
          if (residual_ns < 0.0) residual_ns = -residual_ns;
          if (residual_ns > max_abs_error_ns) max_abs_error_ns = residual_ns;
          total_actual_ns += measured_ns;
          total_expected_bits += gap_bits;
          if (residual_ns > tolerance_ns) begin
            timing_ok = 1'b0;
            if (bad_interval < 0) bad_interval = t;
          end

          // USB paired-transition jitter: compare two successive same-polarity
          // JK transitions (J-K-J-K or K-J-K-J). EOP/SE0 transitions are
          // intentionally excluded by requiring all four states to be J/K.
          if ((act.speed != HS) && (t >= 3)) begin
            logic [1:0] j_state;
            logic [1:0] k_state;
            realtime pair_delta_ns;
            realtime pair_expected_ns;
            realtime pair_residual_ns;
            int pair_bits;
            j_state = usb_j_state(act.speed);
            k_state = usb_k_state(act.speed);
            if (((act.line_edge_states[t-3] == j_state) &&
                 (act.line_edge_states[t-2] == k_state) &&
                 (act.line_edge_states[t-1] == j_state) &&
                 (act.line_edge_states[t]   == k_state)) ||
                ((act.line_edge_states[t-3] == k_state) &&
                 (act.line_edge_states[t-2] == j_state) &&
                 (act.line_edge_states[t-1] == k_state) &&
                 (act.line_edge_states[t]   == j_state))) begin
              pair_delta_ns = act.line_edge_times[t] - act.line_edge_times[t-2];
              pair_bits = $rtoi((pair_delta_ns / expected_period_ns) + 0.5);
              if (pair_bits < 1) pair_bits = 1;
              pair_expected_ns = pair_bits * expected_period_ns;
              pair_residual_ns = pair_delta_ns - pair_expected_ns;
              if (pair_residual_ns < 0.0) pair_residual_ns = -pair_residual_ns;
              if (pair_residual_ns > max_pair_error_ns)
                max_pair_error_ns = pair_residual_ns;
              if (pair_residual_ns > pair_tolerance_ns) begin
                timing_ok = 1'b0;
                if (bad_interval < 0) bad_interval = t;
              end
            end
          end
        end
        if (total_expected_bits > 0) begin
          average_period_ns = total_actual_ns / total_expected_bits;
          rate_error_ppm = ((average_period_ns - expected_period_ns) /
                            expected_period_ns) * 1.0e6;
          // This PHY supports HS and is therefore treated as a high-speed-
          // capable function: USB 2.0 7.1.11 requires +/-500 ppm when it
          // transmits at any supported speed.
          if ((rate_error_ppm < -500.0) || (rate_error_ppm > 500.0))
            timing_ok = 1'b0;
        end else begin
          timing_ok = 1'b0;
        end
      end

      case (act.speed)
        LS: expected_text = $sformatf("integer*N x %0.3f ns; jitter +/-25 ns / paired +/-10 ns; rate +/-500 ppm",expected_period_ns);
        FS: expected_text = $sformatf("integer*N x %0.3f ns; jitter +/-2 ns / paired +/-1 ns; rate +/-500 ppm",expected_period_ns);
        default: expected_text = $sformatf("480-MHz edge grid (%0.3f ns/bit); rate +/-500 ppm; analog eye not modeled",expected_period_ns);
      endcase
      if (act.line_edge_times.size() >= 2)
        actual_text = $sformatf("edges=%0d gap_range=%0.3f..%0.3f ns max_grid_error=%0.3f ns max_pair_error=%0.3f ns avg_bit=%0.6f ns rate_error=%0.1f ppm%s",
                                act.line_edge_times.size(),measured_min_ns,measured_max_ns,
                                max_abs_error_ns,max_pair_error_ns,average_period_ns,rate_error_ppm,
                                timing_ok ? "" : $sformatf(", first_bad_interval=%0d",bad_interval));
      else
        actual_text = $sformatf("insufficient actual D+/D- transitions=%0d",act.line_edge_times.size());
      log_compare("TX",packet_id,"Transition timing",expected_text,actual_text,timing_ok);
      if (!timing_ok) begin
        tx_errors++;
        `uvm_error("USB_TX_SB",$sformatf("TX actual pad-transition timing failed: expected %s actual %s",expected_text,actual_text))
      end

      // Check the actual FS/LS SE0 EOP width from the asynchronous D+/D- edge
      // timestamps. USB 2.0 7.1.13.2.1 specifies 160..175 ns for FS and
      // 1.25..1.50 us for LS at the transmitter. This is a digital pin-level
      // timing check; it does not model analog crossover/rise/fall behavior.
      if (act.speed != HS) begin
        eop_se0_start_idx = -1;
        eop_j_idx = -1;
        eop_width_ns = 0.0;
        eop_min_ns = (act.speed == FS) ? 160.0 : 1250.0;
        eop_max_ns = (act.speed == FS) ? 175.0 : 1500.0;
        eop_width_ok = 1'b0;
        for (int t=1; t<act.line_edge_states.size(); t++) begin
          if ((eop_se0_start_idx < 0) && (act.line_edge_states[t] == 2'b00))
            eop_se0_start_idx = t;
          else if ((eop_se0_start_idx >= 0) &&
                   (act.line_edge_states[t] == usb_j_state(act.speed))) begin
            eop_j_idx = t;
            break;
          end
        end
        if ((eop_se0_start_idx >= 0) && (eop_j_idx > eop_se0_start_idx) &&
            (act.line_edge_times.size() == act.line_edge_states.size())) begin
          eop_width_ns = act.line_edge_times[eop_j_idx] -
                         act.line_edge_times[eop_se0_start_idx];
          eop_width_ok = (eop_width_ns >= eop_min_ns) &&
                         (eop_width_ns <= eop_max_ns);
          actual_text = $sformatf("SE0 width=%0.3f ns (SE0 edge[%0d] to J edge[%0d])",
                                  eop_width_ns,eop_se0_start_idx,eop_j_idx);
        end else begin
          actual_text = $sformatf("SE0-to-J EOP edge pair missing (SE0 index=%0d J index=%0d)",
                                  eop_se0_start_idx,eop_j_idx);
        end
        expected_text = $sformatf("%0.0f..%0.0f ns",eop_min_ns,eop_max_ns);
        log_compare("TX",packet_id,"EOP SE0 width",expected_text,actual_text,eop_width_ok);
        if (!eop_width_ok) begin
          tx_errors++;
          `uvm_error("USB_TX_SB",$sformatf("TX EOP SE0 width outside USB 2.0 range: expected=%s actual=%s",expected_text,actual_text))
        end
      end

      // Protocol decode result (SYNC, NRZI, bit stuffing, payload alignment and EOP).
      expected_text = "valid SYNC + stuffed NRZI payload + valid EOP";
      actual_text = protocol_error ? $sformatf("decode error: %s",reason) : "valid decoded USB packet";
      log_compare("TX",packet_id,"Wire protocol",expected_text,actual_text,!protocol_error);
      if (protocol_error) begin
        tx_errors++;
        `uvm_error("USB_TX_SB",$sformatf("TX wire decode error at speed=%s: %s",act.speed.name(),reason))
      end

      // Compare decoded payload length and every byte. Missing and extra bytes
      // are printed explicitly so the log never hides where the mismatch occurs.
      expected_text = $sformatf("%0d bytes",exp.data.size());
      actual_text = $sformatf("%0d bytes",decoded.size());
      log_compare("TX",packet_id,"Payload length",expected_text,actual_text,
                  decoded.size() == exp.data.size());
      if (decoded.size() != exp.data.size()) begin
        tx_errors++;
        `uvm_error("USB_TX_SB",$sformatf("TX byte count mismatch speed=%s expected=%0d actual=%0d",exp.speed.name(),exp.data.size(),decoded.size()))
      end
      for (int i=0; i<exp.data.size(); i++) begin
        bit byte_ok;
        tx_bytes_checked++;
        byte_ok = (i < decoded.size()) && (decoded[i] === exp.data[i]);
        expected_text = $sformatf("0x%02h",exp.data[i]);
        actual_text = (i < decoded.size()) ? $sformatf("0x%02h",decoded[i]) : "<MISSING>";
        log_compare("TX",packet_id,$sformatf("Payload byte[%0d]",i),
                    expected_text,actual_text,byte_ok);
        if (!byte_ok) begin
          tx_errors++;
          `uvm_error("USB_TX_SB",$sformatf("TX payload byte[%0d] mismatch expected=%s actual=%s speed=%s",i,expected_text,actual_text,exp.speed.name()))
        end
      end
      for (int i=exp.data.size(); i<decoded.size(); i++) begin
        log_compare("TX",packet_id,$sformatf("Extra byte[%0d]",i),
                    "<NO EXTRA BYTE>",$sformatf("0x%02h",decoded[i]),1'b0);
        tx_errors++;
        `uvm_error("USB_TX_SB",$sformatf("Unexpected extra TX decoded byte[%0d]=0x%02h",i,decoded[i]))
      end

      log_compare("TX",packet_id,"Packet result",
                  "all TX checks pass",
                  (tx_errors == errors_before) ? "all checks passed" :
                    $sformatf("%0d check(s) failed",tx_errors-errors_before),
                  tx_errors == errors_before);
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
    int packet_id;
    int errors_before;
    string expected_text;
    string actual_text;
    bit expected_rx_error;
    while (exp_rx_q.size() && act_rx_q.size()) begin
      exp = exp_rx_q.pop_front();
      act = act_rx_q.pop_front();
      packet_id = rx_packet_index++;
      errors_before = rx_errors;
      rx_packets_checked++;

      log_compare("RX",packet_id,"Speed",exp.speed.name(),act.speed.name(),
                  act.speed == exp.speed);
      if (act.speed != exp.speed) begin
        rx_errors++;
        `uvm_error("USB_RX_SB",$sformatf("RX speed mismatch: peer speed=%s observed speed=%s",exp.speed.name(),act.speed.name()))
      end

      expected_text = $sformatf("%0d bytes",exp.data.size());
      actual_text = $sformatf("%0d bytes",act.data.size());
      log_compare("RX",packet_id,"Payload length",expected_text,actual_text,
                  act.data.size() == exp.data.size());
      if (act.data.size() != exp.data.size()) begin
        rx_errors++;
        `uvm_error("USB_RX_SB",$sformatf("RX byte count mismatch speed=%s expected=%0d actual=%0d",exp.speed.name(),exp.data.size(),act.data.size()))
      end
      for (int i=0; i<exp.data.size(); i++) begin
        bit byte_ok;
        rx_bytes_checked++;
        byte_ok = (i < act.data.size()) && (act.data[i] === exp.data[i]);
        expected_text = $sformatf("0x%02h",exp.data[i]);
        actual_text = (i < act.data.size()) ? $sformatf("0x%02h",act.data[i]) : "<MISSING>";
        log_compare("RX",packet_id,$sformatf("Payload byte[%0d]",i),
                    expected_text,actual_text,byte_ok);
        if (!byte_ok) begin
          rx_errors++;
          `uvm_error("USB_RX_SB",$sformatf("RX payload byte[%0d] mismatch expected=%s actual=%s speed=%s",i,expected_text,actual_text,exp.speed.name()))
        end
      end
      for (int i=exp.data.size(); i<act.data.size(); i++) begin
        log_compare("RX",packet_id,$sformatf("Extra byte[%0d]",i),
                    "<NO EXTRA BYTE>",$sformatf("0x%02h",act.data[i]),1'b0);
        rx_errors++;
        `uvm_error("USB_RX_SB",$sformatf("Unexpected extra RX byte[%0d]=0x%02h",i,act.data[i]))
      end

      expected_rx_error = exp.expect_error || exp.expect_overflow;
      log_compare("RX",packet_id,"RxError",expected_rx_error ? "1" : "0",
                  act.rx_error ? "1" : "0",act.rx_error == expected_rx_error);
      if (act.rx_error != expected_rx_error) begin
        rx_errors++;
        `uvm_error("USB_RX_SB",$sformatf("RX error status mismatch expected=%0b actual=%0b",expected_rx_error,act.rx_error))
      end
      log_compare("RX",packet_id,"Overflow",exp.expect_overflow ? "1" : "0",
                  act.overflow ? "1" : "0",act.overflow == exp.expect_overflow);
      if (act.overflow != exp.expect_overflow) begin
        rx_errors++;
        `uvm_error("USB_RX_SB",$sformatf("RX overflow mismatch expected=%0b actual=%0b",exp.expect_overflow,act.overflow))
      end

      log_compare("RX",packet_id,"Stuff error","0",act.stuff_error ? "1" : "0",!act.stuff_error);
      log_compare("RX",packet_id,"Align error","0",act.align_error ? "1" : "0",!act.align_error);
      log_compare("RX",packet_id,"Line error","0",act.line_error ? "1" : "0",!act.line_error);
      log_compare("RX",packet_id,"Bus reset","0",act.bus_reset ? "1" : "0",!act.bus_reset);
      if (act.stuff_error || act.align_error || act.line_error || act.bus_reset) begin
        rx_errors++;
        `uvm_error("USB_RX_SB","Unexpected RX stuff/alignment/line/bus-reset status on a legal peer packet")
      end

      if (exp.data.size() == 0) begin
        log_compare("RX",packet_id,"SOP marker","0",act.saw_sop ? "1" : "0",!act.saw_sop);
        log_compare("RX",packet_id,"EOP marker","0",act.saw_eop ? "1" : "0",!act.saw_eop);
        if (act.saw_sop || act.saw_eop) begin
          rx_errors++;
          `uvm_error("USB_RX_SB","Zero-byte packet unexpectedly asserted RX SOP/EOP")
        end
      end else if (exp.expect_overflow) begin
        log_compare("RX",packet_id,"SOP marker","1",act.saw_sop ? "1" : "0",act.saw_sop);
        if (!act.saw_sop) begin
          rx_errors++;
          `uvm_error("USB_RX_SB","Overflowed RX packet lost its first-byte SOP marker")
        end
        log_compare("RX",packet_id,"EOP marker","not required after overflow",
                    act.saw_eop ? "1" : "0",1'b1);
      end else begin
        log_compare("RX",packet_id,"SOP marker","1",act.saw_sop ? "1" : "0",act.saw_sop);
        log_compare("RX",packet_id,"EOP marker","1",act.saw_eop ? "1" : "0",act.saw_eop);
        if (!act.saw_sop || !act.saw_eop) begin
          rx_errors++;
          `uvm_error("USB_RX_SB",$sformatf("RX packet markers missing: SOP=%0b EOP=%0b",act.saw_sop,act.saw_eop))
        end
      end

      log_compare("RX",packet_id,"Packet result",
                  "all RX checks pass",
                  (rx_errors == errors_before) ? "all checks passed" :
                    $sformatf("%0d check(s) failed",rx_errors-errors_before),
                  rx_errors == errors_before);
    end
  endfunction

  function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    compare_tx_queues();
    compare_rx_queues();
    if (exp_tx_q.size() != 0) begin
      log_compare("TX",tx_packet_index,"Unmatched expected packets",
                  $sformatf("0 remaining expected"),
                  $sformatf("%0d expected packet(s) had no wire capture",exp_tx_q.size()),1'b0);
      tx_errors += exp_tx_q.size();
      `uvm_error("USB_TX_SB",$sformatf("%0d expected TX packets had no captured wire packet",exp_tx_q.size()))
    end
    if (act_tx_q.size() != 0) begin
      log_compare("TX",tx_packet_index,"Unmatched actual packets",
                  "0 unexpected wire packets",
                  $sformatf("%0d unexpected DUT TX wire packet(s)",act_tx_q.size()),1'b0);
      tx_errors += act_tx_q.size();
      `uvm_error("USB_TX_SB",$sformatf("%0d unexpected DUT TX wire packets",act_tx_q.size()))
    end
    if (exp_rx_q.size() != 0) begin
      log_compare("RX",rx_packet_index,"Unmatched expected packets",
                  "0 remaining expected",
                  $sformatf("%0d peer packet(s) were not observed",exp_rx_q.size()),1'b0);
      rx_errors += exp_rx_q.size();
      `uvm_error("USB_RX_SB",$sformatf("%0d legal peer RX packets were not observed",exp_rx_q.size()))
    end
    if (act_rx_q.size() != 0) begin
      log_compare("RX",rx_packet_index,"Unmatched actual packets",
                  "0 unexpected RX packets",
                  $sformatf("%0d unexpected RX packet(s) were observed",act_rx_q.size()),1'b0);
      rx_errors += act_rx_q.size();
      `uvm_error("USB_RX_SB",$sformatf("%0d unexpected RX packets were observed",act_rx_q.size()))
    end
  endfunction

  function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("USB_SB_REPORT",
      $sformatf("\n================ USB PHY SCOREBOARD ================\nTX packets=%0d bytes=%0d errors=%0d\nRX packets=%0d bytes=%0d errors=%0d\nCHECKS: PASS=%0d FAIL=%0d\nOVERALL RESULT=%s\n=====================================================",
      tx_packets_checked,tx_bytes_checked,tx_errors,rx_packets_checked,rx_bytes_checked,rx_errors,
      total_checks_passed,total_checks_failed,
      ((tx_errors+rx_errors)==0) ? "PASS" : "FAIL"),UVM_NONE)
    if (tx_errors+rx_errors != 0)
      `uvm_error("USB_SB_REPORT","USB PHY scoreboard reported mismatches")
  endfunction
endclass

