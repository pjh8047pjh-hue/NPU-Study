`timescale 1ns / 1ps
//debug point1
/*
 * PE는 Systolic_Array 내부의 기본 MAC cell이다.
 *
 * NPU_Top이 Systolic_Array를 통해 rst/en을 제어한다. rst가 1이면 누산값을 0으로
 * 지우고, en이 1인 동안 매 cycle a*b를 sum에 더한다. sum은 array_out의 한 칸으로
 * 나가고, 이후 NPU_Top이 Activation_Unit에 순차적으로 넣는다.
 */
module PE #(
    parameter dataWidth = 8
)(
    input                   clk,
    input                   rst, 
    input                   en,  
    input signed [dataWidth-1:0]   a,   
    input signed [dataWidth-1:0]   b,   
    output signed [2*dataWidth-1:0] psum,
    output signed [2*dataWidth-1:0] debug_mul 
);

    reg signed [2*dataWidth-1:0] sum;
    wire signed [2*dataWidth-1:0] a_ext;
    wire signed [2*dataWidth-1:0] b_ext;
    wire signed [2*dataWidth-1:0] mul;
    wire signed [2*dataWidth:0]   comboAdd; 

    // Sign-extend before multiply so the signed 8x8 product keeps its full 16-bit value.
    assign a_ext = {{dataWidth{a[dataWidth-1]}}, a};
    assign b_ext = {{dataWidth{b[dataWidth-1]}}, b};
    assign mul = a_ext * b_ext;
    assign comboAdd = $signed({sum[2*dataWidth-1], sum}) + $signed({mul[2*dataWidth-1], mul});
    assign debug_mul = mul;
    
    always @(posedge clk) begin
        // 새 neuron group 계산 시작 시 PE 누산기를 reset한다.
        if (rst) begin
            sum <= '0;
        end else if (en) begin
            // k_cnt가 진행되는 동안 한 항씩 dot-product를 누산한다.
            sum <= comboAdd[2*dataWidth-1:0]; 
        end
    end


    assign psum = sum;

endmodule
