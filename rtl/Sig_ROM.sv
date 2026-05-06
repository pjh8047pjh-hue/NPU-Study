`timescale 1ns / 1ps
/*
 * Sig_ROM은 Activation_Unit의 sigmoid lookup table이다.
 *
 * x를 signed fixed-point 입력 window로 보고, y로 unsigned ROM 주소를 만든다.
 * mem은 sigContent.mif에서 읽고, out은 등록된 주소 y에 대한 table 값이다.
 */
module Sig_ROM #(parameter inWidth=10, dataWidth=16) (
    input           clk,
    input   [inWidth-1:0]   x,
    output  [dataWidth-1:0]  out
    );
    
    reg [dataWidth-1:0] mem [2**inWidth-1:0];
    reg [inWidth-1:0] y;
	
	initial
	begin
        // run_xsim.sh 기준으로 sim/에서 실행하므로 lut 파일은 data/model/lut 아래에 둔다.
		$readmemb("../data/model/lut/sigContent.mif",mem);
	end
    
    always @(posedge clk)
    begin
        // signed 입력 범위를 ROM 주소 0~2^inWidth-1 범위로 이동한다.
        if($signed(x) >= 0)
            y <= x+(2**(inWidth-1));
        else 
            y <= x-(2**(inWidth-1));      
    end
    
    // y는 clk에서 갱신되고, mem read는 조합 출력이다.
    assign out = mem[y];
    
endmodule
