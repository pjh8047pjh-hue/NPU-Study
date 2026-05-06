`timescale 1ns / 1ps
/*
 * Global_Buffer는 NPU_Top 내부의 중간 activation 저장소이다.
 *
 * TB_NPU_Top 기준 연결:
 *   TB_NPU_Top -> NPU_Top -> Global_Buffer
 *
 * NPU_Top은 모든 레이어 출력에 대해 image_idx*32 + neuron_idx 주소 규칙을 사용한다.
 * write port는 BUFFER_WR_L1/L2/L3에서 사용되고, 4개 read port는 CALC_L2/L3와
 * OUTPUT_SCAN에서 네 image lane 값을 동시에 읽기 위해 사용된다.
 */
module Global_Buffer #(
    parameter dataWidth = 8
)(
    input clk,
    input wen,
    input [31:0] w_addr, 
    input [dataWidth-1:0] w_data,
    
    // 4 Read Ports for Systolic Array
    input [31:0] r_addr_0, 
    input [31:0] r_addr_1, 
    input [31:0] r_addr_2, 
    input [31:0] r_addr_3, 
    
    output [dataWidth-1:0] r_data_0,
    output [dataWidth-1:0] r_data_1,
    output [dataWidth-1:0] r_data_2,
    output [dataWidth-1:0] r_data_3
);

    reg [dataWidth-1:0] mem [255:0];

    always @(posedge clk) begin
        // 단일 동기식 write port.
        if (wen) begin
            mem[w_addr] <= w_data;
        end
    end

    // 4개 조합 read port. 각 port는 image lane 하나에 대응한다.
    assign r_data_0 = mem[r_addr_0];
    assign r_data_1 = mem[r_addr_1];
    assign r_data_2 = mem[r_addr_2];
    assign r_data_3 = mem[r_addr_3];

endmodule
