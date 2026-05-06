# RTL Issue Report

작성일: 2026-05-05

대상 범위:

- `rtl/*.sv`, `rtl/include.v`
- 참고용으로 `tb/TB_NPU_Top.sv`, `sim/run_xsim.sh`, `sim/*.log`, `docs/reference_verilog/*` 일부 확인

확인 방법:

- RTL 정적 리뷰
- `bash sim/run_xsim.sh` 재실행
- 기존/재실행 로그 확인: `sim/xsim.log`, `sim/tb_results.log`

재현된 주요 증상:

- Vivado `xvlog`/`xelab` 컴파일과 elaboration은 통과한다.
- `xsim` 프런트엔드는 `ERROR: unexpected exception when evaluating tcl command`로 실패하고, 스크립트의 `xsimk` fallback으로만 시뮬레이션이 완료된다.
- 테스트 결과는 `PASS=1 | FAIL=9`이다.
- Layer 2와 Layer 3 캡처 출력이 모든 digit에서 `x`로 나온다.
- 최종 결과가 대부분 `0`으로 고정된다.

## Critical

### 1. Layer 2/3 계산에서 unwritten buffer 주소를 읽어 `x`가 전파될 수 있음

위치:

- `rtl/NPU_Top.sv:274-280`
- `rtl/NPU_Top.sv:327-333`
- `rtl/Global_Buffer.sv:32-45`

내용:

- `cur_input_len`은 입력 개수인데, CALC 상태에서 `k_cnt <= cur_input_len`까지 `pe_en`을 켠다.
- Layer 2의 유효 입력 주소는 Layer 1 출력 `0..29`인데, `k_cnt == 30`까지 read/accumulate 경로에 걸릴 수 있다.
- Layer 3의 유효 입력 주소는 Layer 2 출력 `0..19`인데, `k_cnt == 20`까지 같은 문제가 생길 수 있다.
- `Global_Buffer`는 reset/초기화가 없으므로 쓰지 않은 주소 `30`, `20` 등을 읽으면 `x`가 나온다.

증거:

- `sim/xsim.log`에서 모든 digit의 Layer 2/3 캡처 출력이 `x`로 표시된다.

영향:

- PE 누산값이 `x`가 되고, Activation/Buffer/MaxFinder까지 전파된다.
- 현재 `PASS=1 | FAIL=9`의 직접 원인 후보이다.

### 2. `done_interrupt`가 `maxFinder` 결과 valid보다 먼저 올라감

위치:

- `rtl/NPU_Top.sv:381-385`
- `rtl/maxFinder.sv:33-37`
- `tb/TB_NPU_Top.sv:167-176`

내용:

- `OUTPUT_SCAN`에서 `mf_valid_pulse <= 1`로 `maxFinder` scan을 시작하는 같은 cycle에 `done_interrupt <= 1`도 함께 올라간다.
- `maxFinder`는 `i_valid` 이후 여러 cycle 동안 비교한 뒤 `o_data_valid`를 1 cycle만 올린다.
- `NPU_Top`은 `mf_out_valid`를 만들지만 사용하지 않는다.
- TB는 `done`을 본 뒤 `repeat(20)`으로 기다려 이 문제를 숨긴다.

영향:

- 실제 인터럽트 수신 측이 `done_interrupt` 시점에 `result_class_*`를 읽으면 이전 값, 초기값, 또는 아직 안정되지 않은 값을 읽을 수 있다.

### 3. Top FSM이 `DONE`에서 빠져나오지 않고 `done_interrupt`도 reset 전까지 유지됨

위치:

- `rtl/NPU_Top.sv:180-190`
- `rtl/NPU_Top.sv:391-393`
- `tb/TB_NPU_Top.sv:152-160`

내용:

- `DONE` 상태에는 다음 inference를 위한 전이 조건이 없다.
- `done_interrupt`는 reset에서만 0으로 내려간다.
- TB는 digit마다 DUT를 reset해서 이 제약을 우회한다.

영향:

- 시스템 레벨에서 reset 없이 연속 inference를 실행할 수 없다.
- 인터럽트가 level 형태로 계속 유지되어 edge 기반 인터럽트 처리와 맞지 않을 수 있다.

### 4. `input_valid` 포트가 실제 제어에 사용되지 않음

위치:

- `rtl/NPU_Top.sv:28-30`
- `rtl/NPU_Top.sv:216-225`

내용:

- `input_valid`는 top 포트로 존재하지만 FSM 내부에서 사용되지 않는다.
- Layer 1은 `input_pixels`를 매 cycle 그대로 `sys_row_in`에 넣는다.
- 입력 source가 stall을 걸거나 invalid cycle을 삽입해도 RTL은 이를 무시한다.

영향:

- TB처럼 매 cycle 완벽하게 데이터를 공급하는 환경에서만 동작한다.
- 실제 입력 인터페이스와 연결하면 invalid pixel이 MAC에 포함될 수 있다.

## High

### 5. PE 누산 폭이 dot-product에 비해 작고 overflow가 truncate됨

위치:

- `rtl/PE.sv:22-32`
- `rtl/PE.sv:35-42`

내용:

- `sum`은 `2*dataWidth`, 현재 설정에서는 16 bit이다.
- Layer 1 dot-product는 최대 784개 항을 누산한다.
- 8 bit signed 곱 하나는 16 bit에 들어가지만, 784개 누산은 16 bit 범위를 쉽게 넘을 수 있다.
- `comboAdd`는 17 bit로 만들지만 `sum <= comboAdd[2*dataWidth-1:0]`로 하위 16 bit만 저장한다.
- 참고 RTL `docs/reference_verilog/neuron.v:118-151`에는 overflow saturation 로직이 있다.

영향:

- 누산값이 wrap-around되어 sigmoid/ReLU 입력이 완전히 다른 값이 될 수 있다.
- inference 정확도 저하의 큰 원인 후보이다.

### 6. Bias fixed-point scaling이 참고 RTL과 다름

위치:

- `rtl/Bias_Bank.sv:61-69`
- `docs/reference_verilog/neuron.v:84-92`

내용:

- 현재 `Bias_Bank`는 8 bit bias를 16 bit로 sign-extend한다.
- 참고 RTL은 pretrained bias를 `{bias, 8'b0}` 형태로 하위 `dataWidth` bit만큼 shift해서 `2*dataWidth` fixed-point 값으로 만든다.
- 예를 들어 `8'b11111000`은 현재 RTL에서는 `16'hfff8`이지만, 참고 RTL 방식이면 `16'hf800`이다.

영향:

- bias와 PE sum의 fixed-point scale이 다르면 activation 입력 전체가 틀어진다.
- 현재 모델 `.mif`가 참고 RTL 형식을 기준으로 만들어졌다면 결과가 크게 달라진다.

### 7. `Activation_Unit`의 `sum_saturated`가 실제로 saturation하지 않음

위치:

- `rtl/Activation_Unit.sv:21-31`

내용:

- 신호 이름은 `sum_saturated`지만 실제 동작은 `bias_add_res`의 하위 `2*dataWidth` bit만 유지한다.
- overflow 검사나 saturation이 없다.

영향:

- bias add overflow가 activation 입력에 wrap-around 형태로 들어갈 수 있다.
- PE overflow 문제와 합쳐져 최종 분류 결과를 크게 왜곡할 수 있다.

### 8. `Global_Buffer`가 초기화되지 않고 read address 범위 검사가 없음

위치:

- `rtl/Global_Buffer.sv:32-45`
- `rtl/NPU_Top.sv:109-112`
- `rtl/NPU_Top.sv:243`
- `rtl/NPU_Top.sv:297`
- `rtl/NPU_Top.sv:350`

내용:

- `mem[255:0]`은 reset/initial 값이 없다.
- read는 조합식이고, 주소가 유효한지 확인하지 않는다.
- write/read 주소는 32 bit인데 memory depth는 256이다.

영향:

- 쓰지 않은 주소나 범위를 벗어난 주소 접근 시 시뮬레이션에서 `x`가 전파된다.
- 합성 후 하드웨어에서는 초기값이 타깃에 따라 달라질 수 있다.

### 9. `maxFinder` 내부 상태와 결과가 reset되지 않음

위치:

- `rtl/maxFinder.sv:17-31`

내용:

- `counter`, `maxValue`, `inDataBuffer`, `o_data`가 reset되지 않는다.
- `i_valid` 전까지 `o_data`는 의미 있는 값이 아니다.
- Top이 `o_data_valid`를 사용하지 않아 이 문제가 외부로 드러날 수 있다.

영향:

- reset 직후 또는 첫 valid 전 결과 버스가 `x`/이전값일 수 있다.
- `done_interrupt` 조기 assert 문제와 결합하면 잘못된 class가 관찰된다.

### 10. `Sig_ROM` 주소 register `y`가 reset되지 않음

위치:

- `rtl/Sig_ROM.sv:14-33`

내용:

- `y` 초기값이 없다.
- `out = mem[y]`는 조합식이므로 첫 clock 전후의 `out`은 `x`가 될 수 있다.
- `NPU_Top`은 Activation latency를 `write_seq_cnt - 1`로 맞추며 첫 cycle을 버리는 방식에 의존한다.

영향:

- activation pipeline 타이밍이 조금만 바뀌어도 초기 `x`가 buffer에 기록될 수 있다.
- 현재도 L2/L3 `x` 전파 분석을 어렵게 만든다.

## Medium

### 11. Weight read pipeline, input read pipeline, PE enable 사이에 명시적인 valid 정렬이 없음

위치:

- `rtl/NPU_Top.sv:216-233`
- `rtl/NPU_Top.sv:271-288`
- `rtl/NPU_Top.sv:325-341`
- `rtl/Weight_Bank.sv:41-63`

내용:

- `Weight_Bank`는 synchronous read처럼 한 clock 늦게 `w_l*`를 갱신한다.
- `Global_Buffer`는 조합 read이다.
- `NPU_Top`은 `k_cnt == 0`일 때 `pe_en`을 한 번 끄는 방식으로 정렬을 맞춘다.
- data valid pipeline이 별도 신호로 표현되어 있지 않아 off-by-one 오류가 발생하기 쉽다.

영향:

- 현재 L2/L3의 `x` 전파와 연결된 구조적 위험이다.
- 향후 memory latency가 바뀌면 계산 항이 한 칸 밀릴 수 있다.

### 12. `Weight_Bank`가 매 clock 모든 layer의 모든 neuron weight를 읽음

위치:

- `rtl/Weight_Bank.sv:26-31`
- `rtl/Weight_Bank.sv:41-63`

내용:

- 현재 layer에서 필요한 것은 neuron group의 4개 weight뿐이다.
- 하지만 매 clock Layer1 30개, Layer2 20개, Layer3 10개 weight를 모두 읽어 register array에 저장한다.
- FPGA BRAM 기준으로는 다중 read port가 과도하게 필요하거나 LUT RAM/분산 mux로 커질 수 있다.

영향:

- 합성 resource, timing, memory inference가 나빠질 가능성이 높다.
- 시뮬레이션은 통과해도 실제 구현에서 큰 문제가 될 수 있다.

### 13. Global buffer address stride `32`가 하드코딩되어 있음

위치:

- `rtl/NPU_Top.sv:70`
- `rtl/NPU_Top.sv:109-112`
- `rtl/NPU_Top.sv:243`
- `rtl/NPU_Top.sv:297`
- `rtl/NPU_Top.sv:350`

내용:

- 주소 규칙이 `image_idx*32 + neuron_idx`로 고정되어 있다.
- 현재 layer 크기 `30/20/10`에는 맞지만, `include.v` parameter가 바뀌면 32를 넘는 neuron에서 주소 충돌/범위 초과가 생긴다.
- `Global_Buffer` depth 256도 이 stride와 lane 수에 암묵적으로 묶여 있다.

영향:

- network shape 변경에 취약하다.
- parameterized RTL처럼 보이지만 실제로는 일부 값에 고정되어 있다.

### 14. `buf_r_addr`의 OUTPUT_SCAN ternary가 양쪽 모두 같은 식임

위치:

- `rtl/NPU_Top.sv:109-112`

내용:

- `(state == OUTPUT_SCAN) ? A : A` 형태로 두 branch가 동일하다.
- 기능적으로는 현재 영향이 없지만, 원래 CALC 상태와 OUTPUT_SCAN 상태에서 다른 주소 정책을 의도했을 가능성이 있다.

영향:

- 코드 의도와 실제 구현이 불명확하다.
- 추후 수정 중 잘못된 주소 정책을 놓치기 쉽다.

### 15. Reset coverage가 불완전함

위치:

- `rtl/NPU_Top.sv:180-194`
- `rtl/Bias_Bank.sv:61-69`
- `rtl/Weight_Bank.sv:41-63`
- `rtl/Global_Buffer.sv:32-45`
- `rtl/maxFinder.sv:17-31`
- `rtl/Sig_ROM.sv:14-33`

내용:

- `cur_layer_num`, `cur_input_len`, `cur_neuron_total`, `cur_act_sel`, `buf_w_addr`, `buf_w_data`, `mf_in_data` 등 일부 top 내부 register가 reset되지 않는다.
- 하위 모듈의 memory/register도 상당수 reset이 없다.

영향:

- reset 직후 관찰 가능한 출력이 `x`가 될 수 있다.
- 시뮬레이션에서 X-propagation 디버깅이 어려워진다.
- target별 power-up 값 차이에 취약하다.

### 16. `Weight_Memory.sv`가 현재 구조와 맞지 않는 legacy module로 남아 있음

위치:

- `rtl/Weight_Memory.sv:3-8`
- `rtl/Weight_Memory.sv:21-45`
- `sim/filelist.f:10`
- `rtl/Weight_Bank.sv:24-39`

내용:

- `Weight_Memory` 주석은 `Weight_Bank`가 neuron별 memory를 생성한다고 설명하지만, 현재 `Weight_Bank`는 flat file array를 직접 읽는다.
- `Weight_Memory`는 filelist에 포함되어 컴파일되지만 현재 인스턴스되지 않는다.
- 기본 `weightFile` 경로도 현재 `data/model/weights/*` 구조와 맞지 않는다.

영향:

- 유지보수자가 실제 사용 경로를 오해할 수 있다.
- 나중에 `Weight_Memory`를 다시 연결하면 파일 경로/동작 차이로 문제가 생길 수 있다.

## Low / Verification / Environment

### 17. RTL 내부 `$readmemb` 경로가 실행 위치에 강하게 의존함

위치:

- `rtl/Weight_Bank.sv:35-39`
- `rtl/Bias_Bank.sv:28-31`
- `rtl/Sig_ROM.sv:17-20`
- `sim/run_xsim.sh`

내용:

- RTL이 `../data/...` 상대경로를 직접 사용한다.
- `sim/`에서 실행하는 현재 스크립트에는 맞지만, root나 다른 simulator working directory에서는 깨질 수 있다.

영향:

- 시뮬레이션 재현성이 실행 위치에 의존한다.
- 합성/검증 환경 분리 시 asset path 관리가 어려워진다.

### 18. `initial` + `$readmemb` 기반 memory 초기화의 합성 이식성이 제한적임

위치:

- `rtl/Weight_Bank.sv:35-39`
- `rtl/Bias_Bank.sv:28-31`
- `rtl/Sig_ROM.sv:17-20`

내용:

- FPGA flow에서는 ROM/RAM 초기화로 처리될 수 있지만, ASIC flow나 일부 합성 flow에서는 그대로 사용할 수 없다.

영향:

- target flow가 바뀌면 RTL 수정이나 별도 memory initialization flow가 필요할 수 있다.

### 19. 현재 TB는 lane 0만 의미 있게 검증함

위치:

- `tb/TB_NPU_Top.sv:43-47`
- `tb/TB_NPU_Top.sv:113-144`
- `tb/TB_NPU_Top.sv:177-196`
- `tb/TB_NPU_Top.sv:248-260`

내용:

- DUT는 4개 image lane을 병렬 처리하지만, TB는 `img_mem_1..3`을 0으로 유지한다.
- PASS/FAIL도 `result_class_0`만 비교한다.

영향:

- lane 1/2/3의 주소 packing, PE row mapping, 결과 mapping 문제는 현재 테스트로 잡히지 않는다.

### 20. TB가 DUT 내부 signal을 계층 참조로 관찰함

위치:

- `tb/TB_NPU_Top.sv:265-312`

내용:

- `dut.state`, `dut.buf_wen`, `dut.buf_w_addr`, `dut.buf_w_data` 등을 직접 참조한다.

영향:

- DUT 내부 구현이 바뀌면 TB가 쉽게 깨진다.
- black-box/top-level interface 검증과 거리가 있다.

### 21. TB의 `repeat(20)`이 `done_interrupt` 타이밍 문제를 숨김

위치:

- `tb/TB_NPU_Top.sv:167-176`

내용:

- TB는 `done`을 기다린 뒤 추가로 20 cycle을 기다리고 결과를 비교한다.
- 실제 시스템에서는 interrupt 직후 결과를 읽을 가능성이 크다.

영향:

- `done_interrupt`와 `result_class_*` 사이의 계약 위반이 테스트에서 PASS처럼 보일 수 있다.

### 22. 문서와 현재 model asset 상태가 맞지 않음

위치:

- `docs/TOP_DOWN_CODE_GUIDE.md:103-106`
- `data/model/weights/*`
- `data/model/bias/*`
- `data/model/lut/sigContent.mif`

내용:

- 문서에는 `data/model/` 아래 pretrained `.mif` 파일이 비어 있다고 되어 있다.
- 현재 repository에는 flat weight/bias/LUT 파일이 존재하고 시뮬레이션도 이를 읽는다.

영향:

- 현재 `PASS=1 | FAIL=9`가 RTL 문제인지, model asset 문제인지, 둘의 조합인지 판단하기 어려워진다.
- 재현/디버깅 기준이 흐려진다.

### 23. `xsim` 프런트엔드가 실패하고 fallback 경로에 의존함

위치:

- `sim/run_xsim.sh`
- `sim/xsim.log`

내용:

- 재실행 시 `xsim tb_npu_top_sim -tclbatch run_all.tcl`가 `unexpected exception`으로 실패했다.
- 스크립트는 `xsimk`를 직접 실행하는 fallback으로 시뮬레이션을 완료한다.

영향:

- 표준 xsim flow에서 wave/debug/automation이 불안정할 수 있다.
- CI나 다른 PC에서 동일하게 재현되지 않을 수 있다.

## 우선순위 요약

가장 먼저 확인해야 할 항목:

1. Layer 2/3 `x` 전파: `k_cnt`, `pe_en`, `buf_r_addr`, `Global_Buffer` read/write 타이밍
2. `done_interrupt`와 `mf_out_valid`의 타이밍 계약
3. PE accumulator overflow/truncation
4. Bias fixed-point scaling
5. `input_valid` 미사용

현재 결과를 신뢰하기 어려운 이유:

- L2/L3 출력이 `x`로 전파되고 있다.
- 최종 `done`이 결과 valid보다 빠르다.
- 누산/바이어스 fixed-point 처리에서 reference RTL과 차이가 있다.
- TB가 일부 문제를 reset과 추가 wait로 숨기고 있다.
