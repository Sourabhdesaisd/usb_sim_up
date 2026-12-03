# USB PHY Micro-Architecture Alignment Review

## Reference documents

1. `USB_2_0_CDR_Micro-Architecture_v8.docx`
2. `USB_2_0_PHY_Final_Micro-Architecture_Specification_rev3.docx`
3. `USB_2_0_Digital_PHY_Testplan.xlsx`

## CDR v8 behavioral requirements

- One 480-MHz clock is used for all speed modes. No clock-enable is used by the CDR datapath.
- Speed encoding is LS=`2'b00`, FS=`2'b01`, HS=`2'b10`.
- LS uses OSR=320 and FS uses OSR=40. A two-flop synchronizer feeds an optional deglitch stage. D+ transitions restart the phase counter; D+ and D- are sampled at the centre of each bit.
- LS/FS `cdr_strobe` is a one-clock pulse aligned with the sampled line data. The nominal period is 320 PHY clocks in LS and 40 in FS. The first strobe follows the edge detector according to the documented `sample_phase + 1` timing.
- HS uses a 2-FF synchronizer on the rising edge and a falling-edge resample. Its `cdr_strobe` is high on every clock while HS is selected. There is no HS phase tracking.
- CDR v8 has no lock FSM, lock output, quality output, TED, loop filter or NCO. Its top-level interface has no `enable` or `rx_serial` input.

## PHY Rev 3.0 top-level contract

- PHY logic uses `clk` at 480 MHz; the SIE interface is represented by `sie_clk_en` at a divide-by-eight (60-MHz) cadence.
- The top-level analog receive inputs are `analog_d_plus` and `analog_d_minus`. The Rev 3.0 document explicitly says `analog_serial` and `analog_enable` no longer exist.
- The CDR provides recovered line levels and a sample strobe to the RX datapath.
- The transmit path uses direct SIE-to-PISO handshaking; the TX FIFO was removed.
- The receive elastic buffer hands SIE outputs out only on `sie_clk_en`.

## Comparison with the supplied RTL archive

The uploaded RTL ZIP (and the project's copied RTL) contains the older `usb2_cdr_top` implementation in `rtl/top.sv`. Its port list includes `enable` and `rx_serial`, and the implementation contains `usb2_cdr_error_detection`, `usb2_cdr_loop_filter`, `usb2_cdr_phase_acc` and `usb2_cdr_lock_fsm`. It also contains `en_eff = enable & (speed != 2'b10)`, which disables the CDR for HS. Its `phy_top.sv` still has `analog_enable` and `analog_serial`.

This does not match the CDR v8 / PHY Rev 3.0 contract. This project deliberately does not modify functional RTL or manufacture a verification-only HS sample clock. PHY-05 checks public recovered-strobe behavior instead of a non-existent v8 lock status, and should report the mismatch if the legacy source is compiled.

## Verification policy

- Preserve source testplan IDs (PHY-01..PHY-14 and PHY-16..PHY-34); the uploaded spreadsheet has no PHY-15 row.
- Keep one independently selectable test file per populated testplan row.
- Keep reference-model encoding/decoding independent from DUT RTL.
- Report interface gaps as blocked or failing checks, never as passes.
- Do not edit functional RTL to make tests pass.
