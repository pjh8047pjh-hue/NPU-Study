`timescale 1ns / 1ps
/*
 * ReLU는 Activation_Unit의 ReLU activation 경로이다.
 *
 * x를 signed fixed-point 값으로 보고, 음수는 0으로 clip한다. 양수는 integer/sign
 * 영역 overflow를 검사해서 saturation하거나 dataWidth 크기로 slicing한다.
 */
module ReLU  #(parameter dataWidth=16,weightIntWidth=4) (
    input           clk,
    input   [2*dataWidth-1:0]   x,
    output  reg [dataWidth-1:0]  out
);


always @(posedge clk)
begin
    // 음수 입력은 ReLU 정의에 따라 0으로 만든다.
    if($signed(x) >= 0)
    begin
        // integer/sign 영역에 overflow가 있으면 최대 양수로 포화한다.
        if(|x[2*dataWidth-1-:weightIntWidth+1]) //over flow to sign bit of integer part
            out <= {1'b0,{(dataWidth-1){1'b1}}}; //positive saturate
        else
            // overflow가 없으면 fixed-point 위치에 맞는 dataWidth bit를 선택한다.
            out <= x[2*dataWidth-1-weightIntWidth-:dataWidth];
    end
    else 
        out <= 0;      
end

endmodule
