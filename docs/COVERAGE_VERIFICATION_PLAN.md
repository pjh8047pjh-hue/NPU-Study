# Coverage Verification Plan

## 목표

이 문서는 현재 NPU RTL의 line/function coverage를 높이기 위한 검증 계획과 결과 확인 절차를 정리한다.

Vivado XSIM 2023.2 기준으로 line coverage라는 단일 옵션은 없고 code coverage가 `statement`, `branch`, `condition`, `toggle`로 제공된다. 따라서 이 저장소에서는 다음 기준으로 본다.

- **Line coverage**: XSIM `statement coverage`로 대체 측정
- **Function coverage**: SystemVerilog `covergroup` 기반 functional coverage로 측정
- **보조 지표**: branch, condition, toggle coverage

## 현재 확인 결과

도구 지원 확인:

```bash
xelab -help | grep -ni "Coverage options" -A40
xcrg -help
```

확인된 XSIM 옵션:

```text
xelab --cc_type sbct
xelab --cc_dir <dir>
xelab --cc_db <db>
xcrg -cc_report <report_dir> -cc_db <db> -cc_dir <dir>
```

`--cc_type sbct` 의미:

| 문자 | 의미 | 목적 |
| --- | --- | --- |
| `s` | Statement | line coverage 대체 지표 |
| `b` | Branch | FSM/if/case 분기 실행 확인 |
| `c` | Condition | 복합 조건의 true/false 조합 확인 |
| `t` | Toggle | 주요 register/net activity 확인 |

현재 10,000-sample accuracy 결과:

```text
TOTAL=10000 | PASS=9632 | FAIL=368 | ACCURACY=96.32%
```

이 결과는 모델 label accuracy이며, line/function coverage 결과가 아니다. coverage는 별도 DB와 report로 확인해야 한다.

## Coverage 실행 절차

### 1. 통합 script로 coverage 수집

`sim/run_xsim.sh`에 `--coverage` 옵션을 추가했다. 이 옵션은 `xelab`에 code coverage와 functional coverage DB 옵션을 붙이고, simulation 완료 후 `xcrg`로 report를 생성한다.

```bash
bash sim/run_xsim.sh --coverage
bash sim/run_xsim.sh --accuracy --num-tests 16 --coverage
bash sim/run_xsim.sh --accuracy --num-tests 10000 --coverage
```

내부적으로 실행되는 핵심 옵션:

```text
xelab ... \
  --cov_db_dir coverage \
  --cov_db_name <db> \
  --cc_type sbct \
  --cc_dir coverage \
  --cc_db <db>
```

report 생성:

```text
sim/coverage/<db>_code_report/
sim/coverage/<db>_func_report/
```

현재 환경에서는 `xsim` frontend가 `unexpected exception`을 내므로, script는 기존과 동일하게 `xsimk` fallback으로 simulation을 완료한다. coverage DB는 fallback 경로에서도 생성되는 것을 확인했다.

### 2. Functional coverage 추가 결과

`TB_NPU_Top_Accuracy.sv`에 두 개의 covergroup을 추가했다.

| Covergroup | Coverpoint | 목표 |
| --- | --- | --- |
| `cg_dut_path` | state, layer, group, k boundary, read/write bank offset | DUT 내부 path hit |
| `cg_result_path` | lane, expected label, result class, active lane count, pass/fail | 4-lane 결과 path와 tail hit |

구현 형태:

```systemverilog
covergroup cg_dut_path;
    cp_state: coverpoint cov_state;
    cp_layer: coverpoint cov_layer;
    cp_group: coverpoint cov_group;
    cp_k_boundary: coverpoint cov_k;
    cp_read_offset: coverpoint cov_read_offset;
    cp_write_offset: coverpoint cov_write_offset;
endgroup

covergroup cg_result_path;
    cp_lane: coverpoint cov_lane;
    cp_expected: coverpoint cov_expected_label;
    cp_result: coverpoint cov_result_label;
    cp_active_lanes: coverpoint cov_active_lane_count;
    cp_match: coverpoint cov_match;
endgroup
```

`10000 % 4 == 0`이므로 전체 10,000개 run만으로는 active lane count 1/2/3 tail bin이 hit되지 않는다. 그래서 tail 전용 run도 수행했다.

```bash
bash sim/run_xsim.sh --accuracy --num-tests 1 --coverage
bash sim/run_xsim.sh --accuracy --num-tests 2 --coverage
bash sim/run_xsim.sh --accuracy --num-tests 3 --coverage
bash sim/run_xsim.sh --accuracy --num-tests 16 --coverage
bash sim/run_xsim.sh --accuracy --num-tests 10000 --coverage
```

## Coverage를 높이는 검증 전략

### 정상 경로 coverage

목표는 inference 정상 path의 line/statement coverage를 안정적으로 올리는 것이다.

실행:

```bash
bash sim/run_xsim.sh --coverage
bash sim/run_xsim.sh --accuracy --num-tests 10000 --coverage
```

기대 hit:

- `NPU_Top`: IDLE, CALC_L1, BUFFER_WR_L1, CALC_L2, BUFFER_WR_L2, CALC_L3, BUFFER_WR_L3, OUTPUT_SCAN, DONE
- `PE`: multiply, accumulate, saturation path 일부
- `Activation_Unit`: sigmoid path, bias add path, saturation path 일부
- `Global_Buffer`: read/write path
- `maxFinder`: scan/update path

### Corner path coverage

정상 accuracy만으로는 branch coverage가 낮을 수 있다. 다음 전용 test mode를 추가한다.

| Test | 목적 | 기대 coverage 증가 |
| --- | --- | --- |
| `--num-tests 1/2/3` | tail lane 처리 | lane/tail branch |
| reset during CALC | mid-run reset | reset branch |
| start while busy | busy 중 start 무시 여부 | IDLE/start branch |
| forced small timeout | timeout handling | TB timeout branch |
| done immediate read | maxFinder timing 확인 | done/result branch |

이 중 RTL 기능 coverage에 가장 직접적인 것은 reset during CALC와 start while busy이다. 현재 `TB_NPU_Top_Accuracy`는 매 batch마다 reset 후 정상 start만 수행하므로 이 branch들은 hit되지 않는다.

## 결과 기록 형식

coverage 실행 결과:

| Run | Command | Statement | Branch | Condition | Toggle | Functional | Result |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| debug_10 | `bash sim/run_xsim.sh --coverage` | 98.4211 | 87.3134 | 70.6667 | 43.38 | N/A | PASS=9 FAIL=1 |
| acc_1 | `bash sim/run_xsim.sh --accuracy --num-tests 1 --coverage` | 96.3043 | 83.0508 | 55.7143 | 40.96 | DUT=100.00, RESULT=23.82 | PASS=1 FAIL=0 |
| acc_2 | `bash sim/run_xsim.sh --accuracy --num-tests 2 --coverage` | 96.3043 | 83.0508 | 55.7143 | 41.03 | DUT=100.00, RESULT=32.64 | PASS=2 FAIL=0 |
| acc_3 | `bash sim/run_xsim.sh --accuracy --num-tests 3 --coverage` | 96.3043 | 83.0508 | 55.7143 | 41.09 | DUT=100.00, RESULT=41.45 | PASS=3 FAIL=0 |
| acc_16 | `bash sim/run_xsim.sh --accuracy --num-tests 16 --coverage` | 95.8696 | 81.3559 | 52.8571 | 43.54 | DUT=100.00, RESULT=65.55 | PASS=16 FAIL=0 |
| acc_10000 | `bash sim/run_xsim.sh --accuracy --num-tests 10000 --coverage` | 97.1739 | 83.8983 | 52.8571 | 49.11 | DUT=100.00, RESULT=83.18 | PASS=9632 FAIL=368 |

report 위치:

```text
sim/coverage/tb_npu_top_debug_code_report/
sim/coverage/tb_npu_top_accuracy_16_code_report/
sim/coverage/tb_npu_top_accuracy_16_func_report/
sim/coverage/tb_npu_top_accuracy_10000_code_report/
sim/coverage/tb_npu_top_accuracy_10000_func_report/
```

XCRG code coverage merge도 시도했다.

```bash
cd sim
xcrg -merge_cc \
  -cc_dir coverage/xsim.codeCov \
  -cc_db tb_npu_top_accuracy_1 \
  -cc_db tb_npu_top_accuracy_2 \
  -cc_db tb_npu_top_accuracy_3 \
  -cc_db tb_npu_top_accuracy_16 \
  -cc_db tb_npu_top_accuracy_10000 \
  -cc_merge_dir coverage \
  -cc_merge_db tb_npu_top_accuracy_merged \
  -cc_report coverage/tb_npu_top_accuracy_merged_code_report \
  -report_format all
```

결과는 생성됐지만, `TB_NUM_TESTS` parameter가 다른 TB instance는 XCRG가 일부 merge를 거부했다. RTL module file은 merge되지만 최종 기준값은 개별 `acc_10000` report를 사용한다.

## Acceptance 기준

1차 기준:

- code coverage DB가 생성된다.
- `xcrg` report가 text/html로 생성된다.
- `NPU_Top`, `PE`, `Activation_Unit`, `Global_Buffer`, `maxFinder`가 report에 포함된다.
- 기존 기능 결과가 유지된다.
- accuracy TB functional coverage report가 생성된다.

```text
debug_10: PASS=9 FAIL=1
accuracy_10000: TOTAL=10000 PASS=9632 FAIL=368 ACCURACY=96.32%
accuracy_10000 functional: DUT_PATH=100.00% RESULT_PATH=83.18%
```

2차 기준:

- statement coverage 목표: 95% 이상
- branch coverage 목표: 80% 이상
- `cg_dut_path` functional coverage 목표: 100%
- `cg_result_path` functional coverage 목표: 80% 이상
- uncovered branch는 `docs/MODIFICATIONS.md` 또는 별도 issue에 사유를 기록한다.

현재 기준은 충족했다.

## 다음 개선 순서

1. `reset during CALC` 전용 TB/mode를 추가해 reset branch coverage를 올린다.
2. `start while busy` 전용 TB/mode를 추가해 busy-start branch를 확인한다.
3. `done` 즉시 result read와 `done+20` result read를 비교하는 protocol coverage를 추가한다.
4. `xcrg` HTML에서 module별 coverage를 자동 추출하는 script를 추가한다.
5. `TB_NUM_TESTS`가 다른 DB merge 경고를 피하려면 tail suite를 하나의 TB run 안에서 여러 scenario로 실행하는 전용 coverage TB를 만든다.
