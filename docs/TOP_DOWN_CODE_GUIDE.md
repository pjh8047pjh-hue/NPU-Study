# Top Down Code Reading Guide

## 0. 디렉터리 구조

이제 프로젝트는 역할별로 나뉜다.

```text
rtl/
  Activation_Unit.sv
  Bias_Bank.sv
  Global_Buffer.sv
  NPU_Top.sv
  PE.sv
  ReLU.sv
  Sig_ROM.sv
  Systolic_Array.sv
  Weight_Bank.sv
  Weight_Memory.sv
  include.v
  maxFinder.sv

tb/
  TB_NPU_Top.sv

data/
  mnist_digits_0_to_9/
    digit_0_binary.txt
    ...
    digit_9_binary.txt
    manifest.csv
  model/
    bias/
    lut/
    weights/

sim/
  filelist.f
  run_xsim.sh
  legacy_root_run/

docs/
  TOP_DOWN_CODE_GUIDE.md
  reference_verilog/
```

## 1. 읽기 순서

권장 순서는 아래와 같다.

1. `tb/TB_NPU_Top.sv`
2. `rtl/NPU_Top.sv`
3. `rtl/Weight_Bank.sv`, `rtl/Bias_Bank.sv`, `rtl/Systolic_Array.sv`, `rtl/Activation_Unit.sv`, `rtl/Global_Buffer.sv`, `rtl/maxFinder.sv`
4. `rtl/Weight_Memory.sv`, `rtl/PE.sv`, `rtl/Sig_ROM.sv`, `rtl/ReLU.sv`
5. `rtl/include.v`

## 2. 현재 시뮬레이션 흐름

시뮬레이션 top은 `tb/TB_NPU_Top.sv`다.

테스트벤치는 아래 순서로 동작한다.

1. `data/mnist_digits_0_to_9/digit_0_binary.txt`부터 `digit_9_binary.txt`까지 순차 로드
2. 각 파일의 0~783 엔트리를 입력 픽셀로 사용
3. 각 파일의 784번 엔트리를 기대 label로 사용
4. `NPU_Top`을 한 번씩 reset 후 inference 실행
5. `result_class_0`와 기대 label을 비교해 PASS/FAIL 출력

즉, 지금 TB는 단일 샘플 1개가 아니라 MNIST digit 10개를 한 번에 순회한다.

## 3. 데이터 경로

입력 dataset 경로:

- `data/mnist_digits_0_to_9/digit_<0-9>_binary.txt`

모델 파일 경로:

- `data/model/lut/sigContent.mif`
- `data/model/weights/w_<layer>_<neuron>.mif`
- `data/model/bias/b_<layer>_<neuron>.mif`

`rtl/Weight_Bank.sv`, `rtl/Bias_Bank.sv`, `rtl/Sig_ROM.sv`는 `sim/`에서 실행된다는 가정으로 위 경로를 참조한다.

## 4. 실행 방법

권장 실행 위치는 `sim/`이다.

```bash
cd sim
./run_xsim.sh
```

GUI가 필요하면:

```bash
cd sim
./run_xsim.sh --gui
```

`run_xsim.sh`는 `filelist.f`를 사용해 `rtl/`과 `tb/`를 컴파일하고, `TB_NPU_Top`을 elaboration한 뒤 `xsim`을 실행한다.

## 5. 참고 사항

- 루트에 있던 이전 `xsim` 결과물은 `sim/legacy_root_run/`으로 옮겨 두었다.
- 현재 repo에는 `data/model/` 아래 pretrained `.mif` 파일이 비어 있다.
- 따라서 dataset 연결은 완료됐지만, 실제 inference가 의미 있게 돌려면 model 파일을 채워야 한다.
