module ice40_top (
    input  logic        clk_12mhz,
    
    // FTDI FIFO interface
    inout  wire  [7:0]  ftdi_data,
    input  logic        ftdi_rxf_n,
    input  logic        ftdi_txe_n,
    output logic        ftdi_rd_n,
    output logic        ftdi_wr_n,
    output logic        ftdi_oe_n,
    output logic        ftdi_siwu_n,
    
    // Status LED
    output logic        led
);
    // Parameters - use smaller size for iCE40 memory constraints
    localparam int IMG_WIDTH  = 64;
    localparam int IMG_HEIGHT = 64;
    localparam int TARGET_SIZE = 64;
    localparam int TOTAL_PIXELS = IMG_WIDTH * IMG_HEIGHT;
    
    // Internal signals
    logic       rst_n;
    logic [7:0] rx_data, tx_data;
    logic       rx_valid, rx_ready;
    logic       tx_valid, tx_ready;
    
    // Frame buffer (small for testing)
    logic [23:0] frame_buffer [0:TOTAL_PIXELS-1];
    logic [$clog2(TOTAL_PIXELS)-1:0] write_addr;
    logic [1:0] byte_cnt;
    logic [23:0] pixel_build;
    
    // Preprocessor interface
    logic        preproc_start, preproc_done;
    logic        frame_rd_en, frame_rd_data_valid;
    logic [$clog2(TOTAL_PIXELS)-1:0] frame_rd_addr;
    logic [23:0] frame_rd_data;
    logic        out_valid;
    logic [15:0] out_r, out_g, out_b;
    
    // Output buffer
    logic [15:0] out_r_q, out_g_q, out_b_q;
    logic [2:0]  tx_byte_cnt;
    logic        sending;
    
    // Reset generation
    logic [3:0] rst_cnt = 4'd0;
    always_ff @(posedge clk_12mhz) begin
        if (rst_cnt != 4'hF)
            rst_cnt <= rst_cnt + 1;
    end
    assign rst_n = (rst_cnt == 4'hF);
    
    // FTDI FIFO interface
    ftdi_fifo u_ftdi (
        .clk        (clk_12mhz),
        .rst_n      (rst_n),
        .ftdi_data  (ftdi_data),
        .ftdi_rxf_n (ftdi_rxf_n),
        .ftdi_txe_n (ftdi_txe_n),
        .ftdi_rd_n  (ftdi_rd_n),
        .ftdi_wr_n  (ftdi_wr_n),
        .ftdi_oe_n  (ftdi_oe_n),
        .ftdi_siwu_n(ftdi_siwu_n),
        .rx_data    (rx_data),
        .rx_valid   (rx_valid),
        .rx_ready   (rx_ready),
        .tx_data    (tx_data),
        .tx_valid   (tx_valid),
        .tx_ready   (tx_ready)
    );
    
    // State machine
    typedef enum logic [2:0] {
        ST_IDLE,
        ST_RECEIVE,
        ST_PROCESS,
        ST_SEND
    } main_state_e;
    
    main_state_e main_state;
    
    always_ff @(posedge clk_12mhz or negedge rst_n) begin
        if (!rst_n) begin
            main_state      <= ST_IDLE;
            write_addr      <= '0;
            byte_cnt        <= '0;
            pixel_build     <= '0;
            preproc_start   <= 1'b0;
            rx_ready        <= 1'b0;
            tx_valid        <= 1'b0;
            tx_byte_cnt     <= '0;
            sending         <= 1'b0;
            led             <= 1'b0;
        end else begin
            preproc_start <= 1'b0;
            
            case (main_state)
                ST_IDLE: begin
                    rx_ready   <= 1'b1;
                    write_addr <= '0;
                    byte_cnt   <= '0;
                    tx_byte_cnt <= '0;
                    if (rx_valid) begin
                        // First byte received, start receiving frame
                        pixel_build[7:0] <= rx_data;
                        byte_cnt <= 2'd1;
                        main_state <= ST_RECEIVE;
                    end
                end
                
                ST_RECEIVE: begin
                    rx_ready <= 1'b1;
                    if (rx_valid) begin
                        case (byte_cnt)
                            2'd0: pixel_build[7:0]   <= rx_data;
                            2'd1: pixel_build[15:8]  <= rx_data;
                            2'd2: pixel_build[23:16] <= rx_data;
                        endcase
                        
                        if (byte_cnt == 2'd2) begin
                            // Complete pixel, store it
                            frame_buffer[write_addr] <= {rx_data, pixel_build[15:0]};
                            byte_cnt <= 2'd0;
                            
                            if (write_addr == TOTAL_PIXELS - 1) begin
                                // Frame complete
                                rx_ready      <= 1'b0;
                                preproc_start <= 1'b1;
                                main_state    <= ST_PROCESS;
                                led           <= 1'b1;
                            end else begin
                                write_addr <= write_addr + 1;
                            end
                        end else begin
                            byte_cnt <= byte_cnt + 1;
                        end
                    end
                end
                
                ST_PROCESS: begin
                    rx_ready <= 1'b0;
                    // Capture output when valid
                    if (out_valid) begin
                        out_r_q <= out_r;
                        out_g_q <= out_g;
                        out_b_q <= out_b;
                        sending <= 1'b1;
                        tx_byte_cnt <= 3'd0;
                        tx_valid <= 1'b1;
                    end
                    
                    // Send 6 bytes per pixel (R,G,B as 16-bit)
                    if (sending && tx_ready) begin
                        case (tx_byte_cnt)
                            3'd0: tx_data <= out_r_q[7:0];
                            3'd1: tx_data <= out_r_q[15:8];
                            3'd2: tx_data <= out_g_q[7:0];
                            3'd3: tx_data <= out_g_q[15:8];
                            3'd4: tx_data <= out_b_q[7:0];
                            3'd5: tx_data <= out_b_q[15:8];
                        endcase
                        
                        if (tx_byte_cnt == 3'd5) begin
                            sending  <= 1'b0;
                            tx_valid <= 1'b0;
                        end else begin
                            tx_byte_cnt <= tx_byte_cnt + 1;
                        end
                    end
                    
                    if (preproc_done) begin
                        main_state <= ST_SEND;
                    end
                end
                
                ST_SEND: begin
                    // Finish sending remaining data
                    if (!sending) begin
                        led        <= 1'b0;
                        main_state <= ST_IDLE;
                    end
                end
            endcase
        end
    end
    
    // Frame buffer read
    always_ff @(posedge clk_12mhz) begin
        frame_rd_data_valid <= frame_rd_en;
        if (frame_rd_en)
            frame_rd_data <= frame_buffer[frame_rd_addr];
    end
    
    // Image preprocessor
    image_preprocessor #(
        .INPUT_WIDTH (IMG_WIDTH),
        .INPUT_HEIGHT(IMG_HEIGHT),
        .TARGET_SIZE (TARGET_SIZE)
    ) u_preproc (
        .clk                (clk_12mhz),
        .rst_n              (rst_n),
        .start              (preproc_start),
        .frame_rd_en        (frame_rd_en),
        .frame_rd_addr      (frame_rd_addr),
        .frame_rd_data      (frame_rd_data),
        .frame_rd_data_valid(frame_rd_data_valid),
        .out_valid          (out_valid),
        .out_r              (out_r),
        .out_g              (out_g),
        .out_b              (out_b),
        .done               (preproc_done)
    );

endmodule