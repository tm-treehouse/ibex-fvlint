// SPDX-License-Identifier: Apache-2.0
//
// Ibex's environment for fvlint.
//
// The buses behave like OBI buses: the instruction and data buses, and the
// revocation bitmap port of the CHERIoT load filter (trvk_revbm_*).  A grant
// comes only for a pending request, and an answer (rvalid) only for a request
// that was granted, a cycle or more before.  Without this the core can be
// handed an instruction it never fetched.
//
// The CHERIoT enables are set at reset and keep their value.  Ibex allows a
// single switch from off to on at runtime, but only through a software
// sequence that keeps loads and stores out of the way (doc/03_reference/
// cheriot.rst); an enable that changes at any other time changes the meaning
// of the instruction in flight.  This environment covers the configured-at-
// reset case, not the switch.
//
// The heap base (trvk_heap_base_addr_i) is part of the address map, like
// boot_addr_i: set at integration and kept.  The load filter's revocation
// bitmap address is computed from it combinationally, so a heap base that
// changes while a bitmap read waits for its grant changes the address.
module fvlint_assumptions (
  input clk_i, input rst_ni,
  input instr_req_o, input instr_gnt_i, input instr_rvalid_i,
  input data_req_o, input data_gnt_i, input data_rvalid_i,
  input trvk_revbm_req_o, input trvk_revbm_gnt_i, input trvk_revbm_rvalid_i,
  input [3:0] cheriot_enable_i, input [3:0] cheriot_enable_shadow_i, input [3:0] cheriot_enable_cmp_i,
  input [31:0] trvk_heap_base_addr_i
);
  fvl_assume_obi #(.W(4), .RST_ACTIVE(0)) u_instr (clk_i, rst_ni, instr_req_o, instr_gnt_i, instr_rvalid_i);
  fvl_assume_obi #(.W(4), .RST_ACTIVE(0)) u_data (clk_i, rst_ni, data_req_o, data_gnt_i, data_rvalid_i);
  fvl_assume_obi #(.W(4), .RST_ACTIVE(0)) u_revbm (clk_i, rst_ni, trvk_revbm_req_o, trvk_revbm_gnt_i,
                                                    trvk_revbm_rvalid_i);
  fvl_assume_stable #(.W(4), .RST_ACTIVE(0)) u_cheriot (clk_i, rst_ni, cheriot_enable_i);
  fvl_assume_stable #(.W(4), .RST_ACTIVE(0)) u_cheriot_shadow (clk_i, rst_ni, cheriot_enable_shadow_i);
  fvl_assume_stable #(.W(4), .RST_ACTIVE(0)) u_cheriot_cmp (clk_i, rst_ni, cheriot_enable_cmp_i);
  fvl_assume_stable #(.W(32), .RST_ACTIVE(0)) u_heap_base (clk_i, rst_ni, trvk_heap_base_addr_i);
endmodule
