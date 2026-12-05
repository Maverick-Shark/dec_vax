// echo_station.v - the station at the other end of the DEUNA's frame port
// in the CPU test bench (tb_cpu.v): it takes each frame the DEUNA sends
// and gives it back with the destination and source addresses swapped, so
// that a test program receives an answer to what it sent. Through the
// frame port (vax_deuna.v): reads the frame at buffer byte 0 a byte at a
// time (the buffer's read takes a clock), writes the answer at byte 2048,
// tx_ack, then rx_req until rx_ack. A frame the DEUNA sends while the
// answer waits is taken (tx_ack) and gets no answer: the DEUNA must never
// wait for its tx_ack while a frame for it waits for its rx_ack. A frame
// of type 99-99 cannot be sent: tx_fail, no answer (the DEUNA's RTRY).

`default_nettype none

module echo_station (
	input  wire        clk,
	input  wire        rst,
	output reg  [11:0] fb_ad,
	output reg   [7:0] fb_wd,
	output reg         fb_we,
	input  wire  [7:0] fb_rd,
	input  wire        tx_req,
	input  wire [11:0] tx_len,
	output reg         tx_ack,
	output reg         tx_fail,
	output reg         rx_req,
	output reg  [11:0] rx_len,
	input  wire        rx_ack
);
	localparam [2:0] E_IDLE = 3'd0, E_RD = 3'd1, E_LAT = 3'd2, E_WR = 3'd3,
	                 E_ACK = 3'd4, E_TXW = 3'd5, E_RXW = 3'd6;
	reg   [2:0] es;
	reg  [11:0] i, n;
	reg         f12, f13;            // the type's bytes are 99 99
	// where byte i of the frame goes in the answer
	wire [11:0] j = (i < 12'd6) ? i + 12'd6 : (i < 12'd12) ? i - 12'd6 : i;

	always @(posedge clk) begin
		fb_we  <= 1'b0;
		tx_ack <= 1'b0;
		tx_fail <= 1'b0;
		if (rst) begin
			es <= E_IDLE;
			rx_req <= 1'b0;
			rx_len <= 12'd0;
			fb_ad <= 12'd0;
		end else case (es)
		E_IDLE: if (tx_req) begin
			n <= tx_len;
			i <= 12'd0;
			f12 <= 1'b0;
			f13 <= 1'b0;
			fb_ad <= 12'd0;
			es <= E_LAT;
		end
		E_RD: begin fb_ad <= i; es <= E_LAT; end
		E_LAT: es <= E_WR;                   // the buffer's read
		E_WR: begin
			fb_we <= 1'b1;
			fb_ad <= 12'd2048 + j;
			fb_wd <= fb_rd;
			if (i == 12'd12) f12 <= (fb_rd == 8'h99);
			if (i == 12'd13) f13 <= (fb_rd == 8'h99);
			i <= i + 12'd1;
			es <= (i + 12'd1 == n) ? E_ACK : E_RD;
		end
		E_ACK: begin
			tx_ack <= 1'b1;
			tx_fail <= f12 && f13;
			es <= E_TXW;
		end
		E_TXW: if (!tx_req) begin            // then the answer
			if (f12 && f13)
				es <= E_IDLE;
			else begin
				rx_len <= n;
				rx_req <= 1'b1;
				es <= E_RXW;
			end
		end
		E_RXW: if (rx_ack) begin
			rx_req <= 1'b0;
			es <= E_IDLE;
		end else if (tx_req && !tx_ack)
			tx_ack <= 1'b1;              // sent while the answer waits: no answer
		default: es <= E_IDLE;
		endcase
	end
endmodule

`default_nettype wire
