#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "$0")" && pwd)
export SCRIPT_DIR

oc() {
  case "$*" in
    *"get infrastructure.config.openshift.io cluster"*)
      printf 'demo'
      ;;
    *"get machinesets.machine.openshift.io -o name"*)
      if [[ "$SCENARIO" != no_worker ]]; then
        printf '%s\n' 'machineset.machine.openshift.io/demo-worker-us-east-2a'
      fi
      if [[ "$SCENARIO" == other_zone ]]; then
        printf '%s\n' 'machineset.machine.openshift.io/demo-g6e-us-east-2b'
      fi
      ;;
    *"jsonpath={.spec.template.spec.providerSpec.value.ami.id}"*)
      printf 'ami-123abc'
      ;;
    *"jsonpath={.spec.template.spec.providerSpec.value.placement.availabilityZone}"*)
      printf 'us-east-2a'
      ;;
    *"jsonpath={.spec.template.spec.providerSpec.value.placement.region}"*)
      if [[ "$SCENARIO" == wrong_region ]]; then printf 'us-east-1'; else printf 'us-east-2'; fi
      ;;
    *"get machinesets.machine.openshift.io demo-g6e-us-east-2a --ignore-not-found -o name"*)
      if [[ "$SCENARIO" == existing || "$SCENARIO" == changed || "$SCENARIO" == diff_error ]]; then
        printf 'machineset.machine.openshift.io/demo-g6e-us-east-2a'
      fi
      ;;
    *"create --save-config -f -"*)
      echo 'CREATED'
      cat
      ;;
    *"diff -f -"*)
      cat >/dev/null
      if [[ "$SCENARIO" == changed ]]; then return 1; fi
      if [[ "$SCENARIO" == diff_error ]]; then return 2; fi
      ;;
    *)
      echo "Unexpected oc call: $*" >&2
      return 2
      ;;
  esac
}
export -f oc

run_success() {
  local scenario=$1 output
  output=$(SCENARIO=$scenario bash "$SCRIPT_DIR/job.sh" 2>&1) || {
    echo "FAIL: $scenario: $output" >&2
    exit 1
  }
  case "$scenario" in
    fresh)
      [[ "$output" == *CREATED* &&
         "$output" == *'name: demo-g6e-us-east-2a'* &&
         "$output" == *'id: ami-123abc'* &&
         "$output" == *'instanceType: g6e.2xlarge'* &&
         "$output" == *'replicas: 3'* &&
         "$output" == *'volumeSize: 200'* &&
         "$output" == *'key: nvidia.com/gpu'* &&
         "$output" == *'effect: NoSchedule'* &&
         "$output" != *'${'* ]] || {
        echo "FAIL: fresh MachineSet was not rendered correctly: $output" >&2
        exit 1
      }
      ;;
    existing)
      [[ "$output" == *'already matches the template'* && "$output" != *CREATED* ]] || {
        echo "FAIL: matching MachineSet was not preserved: $output" >&2
        exit 1
      }
      ;;
  esac
  echo "PASS: $scenario"
}

run_failure() {
  local scenario=$1 expected=$2 output
  if output=$(SCENARIO=$scenario bash "$SCRIPT_DIR/job.sh" 2>&1); then
    echo "FAIL: $scenario unexpectedly succeeded" >&2
    exit 1
  fi
  [[ "$output" == *"$expected"* && "$output" != *CREATED* ]] || {
    echo "FAIL: $scenario: $output" >&2
    exit 1
  }
  echo "PASS: $scenario"
}

run_success fresh
run_success existing
run_failure no_worker 'No worker MachineSet'
run_failure wrong_region 'requires us-east-2'
run_failure other_zone 'already exists in another zone'
run_failure changed 'differs from the template'
run_failure diff_error 'Could not compare MachineSet'
