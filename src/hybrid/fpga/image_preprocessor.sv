//image preprocessing pipeline implementing 
//1. BGR->RGB swap
//2. letterbox resize and
//3. normalization.

module image_preprocessor #(
	parameter int INPUT_WIDTH  = 1080,
	parameter int INPUT_HEIGHT = 1080,
	parameter int TARGET_SIZE  = 640,
	parameter int PAD_VALUE    = 8'd114,
	parameter int ADDR_WIDTH   = $clog2(INPUT_WIDTH * INPUT_HEIGHT)
) (
	input  logic                         clk,
	input  logic                         rst_n,
	input  logic                         start,
	
	output logic                         frame_rd_en,
	output logic [ADDR_WIDTH-1:0]        frame_rd_addr,
	input  logic [23:0]                  frame_rd_data,
	input  logic                         frame_rd_data_valid,
	
	output logic                         out_valid,
	output logic [15:0]                  out_r,
	output logic [15:0]                  out_g,
	output logic [15:0]                  out_b,
	output logic                         done
);
	localparam int SCALE_BASE   = (INPUT_WIDTH > INPUT_HEIGHT) ? INPUT_WIDTH : INPUT_HEIGHT;
	localparam int SCALE_NUM    = TARGET_SIZE;
	localparam int NEW_WIDTH    = (INPUT_WIDTH * SCALE_NUM) / SCALE_BASE;
	localparam int NEW_HEIGHT   = (INPUT_HEIGHT * SCALE_NUM) / SCALE_BASE;
	localparam int PAD_LEFT     = (TARGET_SIZE - NEW_WIDTH) >> 1;
	localparam int PAD_TOP      = (TARGET_SIZE - NEW_HEIGHT) >> 1;
	localparam int PAD_RIGHT    = TARGET_SIZE - NEW_WIDTH - PAD_LEFT;
	localparam int PAD_BOTTOM   = TARGET_SIZE - NEW_HEIGHT - PAD_TOP;
	localparam int SRC_W        = $clog2(INPUT_WIDTH);
	localparam int SRC_H        = $clog2(INPUT_HEIGHT);
	localparam int INPUT_PIXELS = INPUT_WIDTH * INPUT_HEIGHT;
	localparam logic [15:0] PAD_NORM = PAD_VALUE * 16'd257; // for Q0.16 values

	typedef enum logic [1:0] {
		S_IDLE,
		S_PROCESS,
		S_WAIT_DATA,
		S_DONE
	} state_e;

	state_e state_q;
	logic [9:0] out_x_q;
	logic [9:0] out_y_q;
	logic [SRC_W-1:0] mapped_x;
	logic [SRC_H-1:0] mapped_y;
	logic inside_letterbox;
	logic emit_last_pixel;

	// defaults
	always_ff @(posedge clk or negedge rst_n) begin
		if (!rst_n) begin
			state_q       <= S_IDLE;
			frame_rd_en   <= 1'b0;
			frame_rd_addr <= '0;
			out_valid     <= 1'b0;
			out_r         <= '0;
			out_g         <= '0;
			out_b         <= '0;
			done          <= 1'b0;
			out_x_q       <= '0;
			out_y_q       <= '0;
		end else begin
			frame_rd_en <= 1'b0;
			out_valid   <= 1'b0;
			done        <= 1'b0;

			case (state_q)
			S_IDLE: begin
				if (start) begin
					state_q <= S_PROCESS;
					out_x_q <= '0;
					out_y_q <= '0;
				end
			end

			S_PROCESS: begin
				if (inside_letterbox) begin
					frame_rd_en   <= 1'b1;
					frame_rd_addr <= calc_addr(mapped_x, mapped_y);
					state_q       <= S_WAIT_DATA;
				end else begin
					out_valid <= 1'b1;
					out_r     <= PAD_NORM;
					out_g     <= PAD_NORM;
					out_b     <= PAD_NORM;
					advance_coords();
				end
			end

			S_WAIT_DATA: begin
				if (frame_rd_data_valid) begin
					out_valid <= 1'b1;
					out_r     <= to_unit(frame_rd_data[7:0]);   // R
					out_g     <= to_unit(frame_rd_data[15:8]);  // G
					out_b     <= to_unit(frame_rd_data[23:16]); // B
					state_q   <= S_PROCESS;
					advance_coords();
				end
			end

			S_DONE: begin
				done    <= 1'b1;
				state_q <= S_IDLE;
			end

			default: state_q <= S_IDLE;
			endcase
		end
	end

	// determine when current coordinate falls inside the scaled image window
	assign inside_letterbox =
		(out_x_q >= PAD_LEFT) && (out_x_q < TARGET_SIZE - PAD_RIGHT) &&
		(out_y_q >= PAD_TOP)  && (out_y_q < TARGET_SIZE - PAD_BOTTOM);

	assign mapped_x = map_coord_x(out_x_q);
	assign mapped_y = map_coord_y(out_y_q);
	assign emit_last_pixel = (out_x_q == TARGET_SIZE - 1) && (out_y_q == TARGET_SIZE - 1);

	// advance (x,y) across the 640x640 canvas or send done on final pixel
	task automatic advance_coords;
		begin
			if (emit_last_pixel) begin
				out_x_q <= '0;
				out_y_q <= '0;
				state_q <= S_DONE;
			end else if (out_x_q == TARGET_SIZE - 1) begin
				out_x_q <= '0;
				out_y_q <= out_y_q + 10'd1;
			end else begin
				out_x_q <= out_x_q + 10'd1;
			end
		end
	endtask

	function automatic logic [15:0] to_unit(input logic [7:0] value);
		to_unit = value * 16'd257;
	endfunction

	function automatic logic [SRC_W-1:0] map_coord_x (input logic [9:0] coord);
		logic signed [31:0] relative;
		logic [31:0] scaled;
		begin
			relative = $signed({1'b0, coord}) - $signed(PAD_LEFT);
			if (relative < 0) begin
				relative = 0;
			end
			scaled = ($unsigned(relative) * SCALE_BASE + (SCALE_NUM >> 1)) / SCALE_NUM;
			if (scaled > INPUT_WIDTH - 1) begin
				scaled = INPUT_WIDTH - 1;
			end
			map_coord_x = scaled[SRC_W-1:0];
		end
	endfunction

	function automatic logic [SRC_H-1:0] map_coord_y (input logic [9:0] coord);
		logic signed [31:0] relative;
		logic [31:0] scaled;
		begin
			relative = $signed({1'b0, coord}) - $signed(PAD_TOP);
			if (relative < 0) begin
				relative = 0;
			end
			scaled = ($unsigned(relative) * SCALE_BASE + (SCALE_NUM >> 1)) / SCALE_NUM;
			if (scaled > INPUT_HEIGHT - 1) begin
				scaled = INPUT_HEIGHT - 1;
			end
			map_coord_y = scaled[SRC_H-1:0];
		end
	endfunction

	function automatic logic [ADDR_WIDTH-1:0] calc_addr (
		input logic [SRC_W-1:0] x,
		input logic [SRC_H-1:0] y
	);
		logic [ADDR_WIDTH-1:0] result;
		begin
			result = y;
			result = result * INPUT_WIDTH;
			result = result + x;
			calc_addr = result;
		end
	endfunction

endmodule
