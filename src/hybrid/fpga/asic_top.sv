module asic_top #(
	parameter int INPUT_WIDTH  = 1080,
	parameter int INPUT_HEIGHT = 1080,
	parameter int TARGET_SIZE  = 640,
	parameter int PAD_VALUE    = 8'd114
) (
	input  logic                                            clk,
	input  logic                                            rst_n,
	input  logic                                            start,
	output logic                                            frame_rd_en,
	output logic [$clog2(INPUT_WIDTH * INPUT_HEIGHT)-1:0]   frame_rd_addr,
	input  logic [23:0]                                     frame_rd_data,
	input  logic                                            frame_rd_data_valid,
	output logic                                            out_valid,
	output logic [15:0]                                     out_r,
	output logic [15:0]                                     out_g,
	output logic [15:0]                                     out_b,
	output logic                                            done
);

	image_preprocessor #(
		.INPUT_WIDTH (INPUT_WIDTH),
		.INPUT_HEIGHT(INPUT_HEIGHT),
		.TARGET_SIZE (TARGET_SIZE),
		.PAD_VALUE   (PAD_VALUE)
	) u_image_preprocessor (
		.clk                (clk),
		.rst_n              (rst_n),
		.start              (start),
		.frame_rd_en        (frame_rd_en),
		.frame_rd_addr      (frame_rd_addr),
		.frame_rd_data      (frame_rd_data),
		.frame_rd_data_valid(frame_rd_data_valid),
		.out_valid          (out_valid),
		.out_r              (out_r),
		.out_g              (out_g),
		.out_b              (out_b),
		.done               (done)
	);

endmodule
