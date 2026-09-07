/*
 * Tiny Tapeout SKY26c 
 * https://github.com/synapticrw/tt-synapticrwteardown2026
 */

// Leaky integrate and fire neuron. 
// single neuron, 8 bit membrane potential.
// inputs increase potential, which leak back down every clock cycle. Once it crosses the threshold -> spike + reset.
// 

`default_nettype none

module tt_um_synapticrw_lif_neuron (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered, so you can ignore it
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);

  localparam [7:0] THRESH_HI = 8'd128;
  localparam [7:0] THRESH_LO = 8'd64;
  localparam [2:0] REFRAC_CYCLES = 3'd4;

  // dip switches
  wire       spike_in    = ui_in[0];
  wire [3:0] weight      = ui_in[4:1];   // how much one input spike adds
  wire [1:0] leak_sel    = ui_in[6:5];
  wire       thresh_sel  = ui_in[7];     // 1 = easy mode (64)

  wire [7:0] threshold = thresh_sel ? THRESH_LO : THRESH_HI;

  reg [2:0] leak;
  always @(*) begin
    case (leak_sel)
      2'b00:   leak = 3'd0;
      2'b01:   leak = 3'd1;
      2'b10:   leak = 3'd2;
      default: leak = 3'd4;
    endcase
  end

  // spike_in is a switch, totally async to clk. 2 flops to sync it, 3rd one
  // for edge detect. metastability is the one thing i know will bite you here
  reg [2:0] spike_sync;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) spike_sync <= 3'b000;
    else        spike_sync <= {spike_sync[1:0], spike_in};
  end
  wire spike_edge = spike_sync[1] & ~spike_sync[2];

  reg [7:0] v_mem;
  reg [2:0] refrac;
  reg       spike_out;

  wire in_refrac = |refrac;

  // add weight (9 bits so we can catch overflow and clamp to 255)
  wire [8:0] v_charged = {1'b0, v_mem} +
                         ((spike_edge && !in_refrac) ? {5'b0, weight} : 9'd0);
  wire [7:0] v_sat = v_charged[8] ? 8'hFF : v_charged[7:0];

  // then leak. unsigned so guard against wrapping under 0
  wire [7:0] v_next = (v_sat > {5'b0, leak}) ? (v_sat - {5'b0, leak}) : 8'd0;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      v_mem     <= 8'd0;
      refrac    <= 3'd0;
      spike_out <= 1'b0;
    end else if (in_refrac) begin
      // hold spike high through refractory so its actually visible on the LED
      v_mem     <= 8'd0;
      refrac    <= refrac - 3'd1;
      spike_out <= 1'b1;
    end else if (v_next >= threshold) begin
      v_mem     <= 8'd0;
      refrac    <= REFRAC_CYCLES;
      spike_out <= 1'b1;
    end else begin
      v_mem     <= v_next;
      refrac    <= 3'd0;
      spike_out <= 1'b0;
    end
  end

  // 7 seg shows top nibble of v_mem as hex. watch it count up then snap to 0
  reg [6:0] seg;
  always @(*) begin
    case (v_mem[7:4])
      4'h0: seg = 7'h3F;
      4'h1: seg = 7'h06;
      4'h2: seg = 7'h5B;
      4'h3: seg = 7'h4F;
      4'h4: seg = 7'h66;
      4'h5: seg = 7'h6D;
      4'h6: seg = 7'h7D;
      4'h7: seg = 7'h07;
      4'h8: seg = 7'h7F;
      4'h9: seg = 7'h6F;
      4'hA: seg = 7'h77;
      4'hB: seg = 7'h7C;
      4'hC: seg = 7'h39;
      4'hD: seg = 7'h5E;
      4'hE: seg = 7'h79;
      default: seg = 7'h71;
    endcase
  end

  assign uo_out  = {spike_out, seg};  // spike on the decimal point
  assign uio_out = v_mem;             // full v_mem for a logic analyzer
  assign uio_oe  = 8'hFF;

  // List all unused inputs to prevent lint warnings
  wire _unused = &{ena, uio_in, 1'b0};

endmodule
