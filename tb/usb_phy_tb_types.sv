// USB PHY verification transactions and common helpers.

typedef enum int {
  USB_FAULT_NONE,
  USB_FAULT_BAD_SYNC,
  USB_FAULT_BAD_STUFF,
  USB_FAULT_EOP_SHORT,
  USB_FAULT_EOP_LONG,
  USB_FAULT_EOP_MISSING,
  USB_FAULT_SE1,
  USB_FAULT_PARTIAL_BYTE,
  USB_FAULT_STUCK_LINE,
  USB_FAULT_RESET_SE0,
  USB_FAULT_SYNC_MIN,
  USB_FAULT_TRUNCATED_SYNC,
  USB_FAULT_SYNC_DRIBBLE,
  USB_FAULT_EOP_DRIBBLE,
  USB_FAULT_GLITCH
} usb_fault_e;

function automatic bit usb_peer_fault_is_legal(input usb_fault_e fault);
  case (fault)
    USB_FAULT_NONE, USB_FAULT_SYNC_MIN, USB_FAULT_SYNC_DRIBBLE,
    USB_FAULT_EOP_DRIBBLE, USB_FAULT_GLITCH: return 1'b1;
    default: return 1'b0;
  endcase
endfunction

// A one-bit FS/LS SE0 is the minimum accepted EOP boundary used by this DUT
// parameterization. The same shortened EOP is malformed for HS (which uses
// the high-speed EOP symbol sequence rather than an SE0 field).
function automatic bit usb_peer_packet_is_legal(input speed_t speed,
                                                 input usb_fault_e fault);
  if ((fault == USB_FAULT_EOP_SHORT) && (speed != HS))
    return 1'b1;
  return usb_peer_fault_is_legal(fault);
endfunction

// Predict whether the payload will require at least one inserted USB zero.
// The terminal SYNC one is the first one in the stuffing counter, per USB 2.0.
function automatic bit usb_payload_has_stuffing(input byte unsigned data[$]);
  int ones_count;
  bit found;
  ones_count = 1;
  found = 1'b0;
  foreach (data[b]) begin
    for (int k=0; k<8; k++) begin
      if (ones_count == 6) begin
        found = 1'b1;
        ones_count = 0; // transmitter inserts a zero before the next data bit
      end
      if (data[b][k]) begin
        ones_count++;
        if (ones_count == 6) found = 1'b1; // includes a final stuffed bit
      end else begin
        ones_count = 0;
      end
    end
  end
  return found;
endfunction

typedef enum int { USB_DIR_TX, USB_DIR_RX } usb_direction_e;

function automatic int usb_bit_cycles(input speed_t speed,
                                      input int clk_hz = 480_000_000);
  case (speed)
    LS: return (clk_hz / 1_500_000);
    FS: return (clk_hz / 12_000_000);
    HS: return (clk_hz / 480_000_000);
    default: return 0;
  endcase
endfunction

function automatic logic [1:0] usb_j_state(input speed_t speed);
  return (speed == LS) ? 2'b01 : 2'b10;
endfunction

function automatic logic [1:0] usb_k_state(input speed_t speed);
  return ~usb_j_state(speed);
endfunction

class usb_phy_env_config extends uvm_object;
  `uvm_object_utils(usb_phy_env_config)
  virtual usb_phy_if phy_vif;
  virtual usb_bus_if bus_vif;
  int clk_hz = 480_000_000;
  int sie_div = 8;
  bit enable_tx_monitor = 1'b1;
  bit enable_rx_monitor = 1'b1;
  function new(string name="usb_phy_env_config"); super.new(name); endfunction
endclass

class usb_sie_packet extends uvm_sequence_item;
  `uvm_object_utils(usb_sie_packet)
  speed_t speed = FS;
  bit sof_packet = 1'b0;
  byte unsigned data[$];
  function new(string name="usb_sie_packet"); super.new(name); endfunction
endclass

class usb_peer_packet extends uvm_object;
  `uvm_object_utils(usb_peer_packet)
  speed_t speed = FS;
  byte unsigned data[$];
  // Optional separate RX oracle data supports expected truncation on EB overflow.
  byte unsigned compare_data[$];
  bit compare_data_valid = 1'b0;
  bit expect_overflow = 1'b0;
  usb_fault_e fault = USB_FAULT_NONE;
  bit expect_packet = 1'b1;
  bit expect_error = 1'b0;
  int phase_offset_cycles = 0;
  int jitter_ps = 0;              // deterministic bounded edge perturbation in ps
  int frequency_offset_ppm = 0;   // source bit-rate offset relative to nominal
  bit sof_packet = 1'b0;
  function new(string name="usb_peer_packet"); super.new(name); endfunction
endclass

class usb_wire_packet extends uvm_object;
  `uvm_object_utils(usb_wire_packet)
  speed_t speed = FS;
  logic [1:0] symbols[$];
  // symbol_times are ideal-bit sample timestamps used to reconstruct symbols.
  // line_edge_times are captured asynchronously from real D+/D- transitions
  // and are the independent timing/jitter measurement source.
  realtime symbol_times[$];
  realtime line_edge_times[$];
  logic [1:0] line_edge_states[$];
  realtime start_time;
  realtime end_time;
  function new(string name="usb_wire_packet"); super.new(name); endfunction
endclass

class usb_rx_observation extends uvm_object;
  `uvm_object_utils(usb_rx_observation)
  speed_t speed = FS;
  byte unsigned data[$];
  bit saw_sop;
  bit saw_eop;
  bit rx_error;
  bit stuff_error;
  bit align_error;
  bit line_error;
  bit bus_reset;
  bit overflow;
  function new(string name="usb_rx_observation"); super.new(name); endfunction
endclass

class usb_coverage_item extends uvm_object;
  `uvm_object_utils(usb_coverage_item)
  speed_t speed = FS;
  usb_direction_e direction = USB_DIR_TX;
  int length = 0;
  usb_fault_e fault = USB_FAULT_NONE;
  bit error_seen = 0;
  bit stuffed_seen = 0;
  bit eop_seen = 0;
  function new(string name="usb_coverage_item"); super.new(name); endfunction
endclass
