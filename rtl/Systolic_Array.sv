`timescale 1ns / 1ps
/*
 * Systolic_Array는 NPU_Top 내부에서 인스턴스된다.
 *
 * TB_NPU_Top 기준 연결:
 *   TB_NPU_Top -> NPU_Top -> Systolic_Array -> PE 16개
 *
 * 구조는 4개 image/input lane(row)과 4개 neuron weight column의 4x4 MAC 배열이다.
 * row_in은 네 activation을, col_in은 네 weight를 packed bus로 받는다.
 * 각 PE(i,j)는 image lane i와 neuron column j의 dot-product partial sum을 누산한다.
 */
module Systolic_Array #(
    parameter dataWidth = 8
)(
    input                           clk,
    input                           rst,       
    input                           en,        
    input [4*dataWidth-1:0]         row_in,    
    input [4*dataWidth-1:0]         col_in,    
    output [4*4*2*dataWidth-1:0]    array_out,
    output [2*dataWidth-1:0]        debug_pe00_mul
);

    // packed bus를 lane별 신호로 풀어 PE 배열에 fan-out한다.
    wire [dataWidth-1:0] img_data [3:0];
    wire [dataWidth-1:0] w_data [3:0];
    wire [2*dataWidth-1:0] mul_internal [3:0][3:0];
    
    genvar i, j;
    generate
        for (i=0; i<4; i=i+1) begin
            // img_data[i]는 row i의 모든 PE에, w_data[i]는 column i의 모든 PE에 들어간다.
            assign img_data[i] = row_in[(i+1)*dataWidth-1 : i*dataWidth];
            assign w_data[i]   = col_in[(i+1)*dataWidth-1 : i*dataWidth];
        end
    endgenerate

    generate
        for (i=0; i<4; i=i+1) begin : ROWS 
            for (j=0; j<4; j=j+1) begin : COLS 
                // PE(i,j): image lane i와 neuron column j의 MAC 결과를 array_out에 저장한다.
                PE #(.dataWidth(dataWidth)) pe_inst (
                    .clk(clk),
                    .rst(rst),
                    .en(en),
                    .a(img_data[i]), 
                    .b(w_data[j]),   
                    .psum(array_out[((i*4+j)+1)*2*dataWidth-1 : (i*4+j)*2*dataWidth]),
                    .debug_mul(mul_internal[i][j])
                );
            end
        end
    endgenerate
    
    // NPU_Top의 DEBUG display에서 PE(0,0) 곱셈값을 확인하기 위한 tap이다.
    assign debug_pe00_mul = mul_internal[0][0];

endmodule
