/////////////////////////////////////////////////////////////////////
// FTDI FT232H/FT2232H Synchronous FIFO Interface
// Supports up to 40 MB/s transfer rate
// 
// Connect to FTDI in synchronous FIFO mode (0x40)
/////////////////////////////////////////////////////////////////////

module ftdi_fifo (
    input  logic        clk,           // System clock
    input  logic        rst_n,         // Active low reset
    
    // FTDI FIFO pins
    inout  wire  [7:0]  ftdi_data,     // Bidirectional data bus
    input  logic        ftdi_rxf_n,    // RX FIFO not empty (active low)
    input  logic        ftdi_txe_n,    // TX FIFO not full (active low)
    output logic        ftdi_rd_n,     // Read strobe (active low)
    output logic        ftdi_wr_n,     // Write strobe (active low)
    output logic        ftdi_oe_n,     // Output enable (active low)
    output logic        ftdi_siwu_n,   // Send immediate (active low, directly connected to tx)
    
    // RX interface (FTDI -> FPGA)
    output logic [7:0]  rx_data,       // Received byte
    output logic        rx_valid,      // Data valid pulse
    input  logic        rx_ready,      // Ready to receive
    
    // TX interface (FPGA -> FTDI)
    input  logic [7:0]  tx_data,       // Data to send
    input  logic        tx_valid,      // Data valid
    output logic        tx_ready       // Ready to accept data
);

    // State machine
    typedef enum logic [2:0] {
        S_IDLE,
        S_RX_OE,        // Assert OE, wait 1 cycle
        S_RX_READ,      // Assert RD, capture data
        S_RX_DONE,      // Deassert RD
        S_TX_WRITE,     // Assert WR with data
        S_TX_DONE       // Deassert WR
    } state_e;
    
    state_e state_q, state_next;
    
    // Data direction control
    logic       data_oe;        // 1 = output, 0 = input
    logic [7:0] data_out;
    logic [7:0] data_in_q;
    
    // Bidirectional data bus
    assign ftdi_data = data_oe ? data_out : 8'bz;
    
    // Directly connect SIWU to WR (send data immediately)
    assign ftdi_siwu_n = ftdi_wr_n;
    
    // State register
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q <= S_IDLE;
        end else begin
            state_q <= state_next;
        end
    end
    
    // Capture input data
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_in_q <= 8'd0;
        end else if (state_q == S_RX_READ) begin
            data_in_q <= ftdi_data;
        end
    end
    
    // State machine logic
    always_comb begin
        state_next = state_q;
        ftdi_rd_n  = 1'b1;
        ftdi_wr_n  = 1'b1;
        ftdi_oe_n  = 1'b1;
        data_oe    = 1'b0;
        data_out   = 8'd0;
        rx_valid   = 1'b0;
        rx_data    = data_in_q;
        tx_ready   = 1'b0;
        
        case (state_q)
            S_IDLE: begin
                // Priority: RX over TX
                if (!ftdi_rxf_n && rx_ready) begin
                    // Data available from FTDI
                    state_next = S_RX_OE;
                end else if (!ftdi_txe_n && tx_valid) begin
                    // Ready to send and we have data
                    state_next = S_TX_WRITE;
                end
            end
            
            S_RX_OE: begin
                // Assert OE, wait one cycle for bus turnaround
                ftdi_oe_n  = 1'b0;
                state_next = S_RX_READ;
            end
            
            S_RX_READ: begin
                // Assert RD to read data
                ftdi_oe_n  = 1'b0;
                ftdi_rd_n  = 1'b0;
                state_next = S_RX_DONE;
            end
            
            S_RX_DONE: begin
                // Data captured, signal valid
                rx_valid   = 1'b1;
                rx_data    = data_in_q;
                state_next = S_IDLE;
            end
            
            S_TX_WRITE: begin
                // Drive data and assert WR
                data_oe    = 1'b1;
                data_out   = tx_data;
                ftdi_wr_n  = 1'b0;
                tx_ready   = 1'b1;
                state_next = S_TX_DONE;
            end
            
            S_TX_DONE: begin
                // Deassert WR, return to idle
                data_oe    = 1'b1;
                data_out   = tx_data;
                state_next = S_IDLE;
            end
            
            default: state_next = S_IDLE;
        endcase
    end

endmodule