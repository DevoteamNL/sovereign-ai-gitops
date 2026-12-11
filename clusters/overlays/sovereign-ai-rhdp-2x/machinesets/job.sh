#!/usr/bin/env bash
set -euo pipefail

script_dir=${SCRIPT_DIR:-/scripts}
namespace=openshift-machine-api

cluster_id=$(oc get infrastructure.config.openshift.io cluster -o jsonpath='{.status.infrastructureName}')
machine_sets=$(oc -n "$namespace" get machinesets.machine.openshift.io -o name)
worker_set=
while IFS= read -r machine_set; do
  case "$machine_set" in
    */*-worker-*)
      worker_set=$machine_set
      break
      ;;
  esac
done <<< "$machine_sets"

if [[ -z "$worker_set" ]]; then
  echo "ERROR: No worker MachineSet found in $namespace" >&2
  exit 1
fi

ami_id=$(oc -n "$namespace" get "$worker_set" -o jsonpath='{.spec.template.spec.providerSpec.value.ami.id}')
az=$(oc -n "$namespace" get "$worker_set" -o jsonpath='{.spec.template.spec.providerSpec.value.placement.availabilityZone}')
region=$(oc -n "$namespace" get "$worker_set" -o jsonpath='{.spec.template.spec.providerSpec.value.placement.region}')

if [[ ! "$cluster_id" =~ ^[a-z0-9]([-a-z0-9]*[a-z0-9])?$ ||
      ! "$ami_id" =~ ^ami-[a-f0-9]+$ ||
      ! "$az" =~ ^us-east-2[a-z]$ || "$region" != us-east-2 ]]; then
  echo "ERROR: Invalid cluster ID, worker AMI, or AWS placement; the RHDP template requires us-east-2" >&2
  exit 1
fi

name="${cluster_id}-g6e-${az}"
while IFS= read -r machine_set; do
  case "$machine_set" in
    "machineset.machine.openshift.io/${cluster_id}-g6e-"*)
      if [[ "$machine_set" != "machineset.machine.openshift.io/$name" ]]; then
        echo "ERROR: GPU MachineSet $machine_set already exists in another zone; refusing to create $name" >&2
        exit 1
      fi
      ;;
  esac
done <<< "$machine_sets"

template=$(< "$script_dir/g6e-machineset.yaml")
template=${template//'${CLUSTER_ID}'/$cluster_id}
template=${template//'${AMI_ID}'/$ami_id}
template=${template//'${AZ}'/$az}

if [[ -n "$(oc -n "$namespace" get machinesets.machine.openshift.io "$name" --ignore-not-found -o name)" ]]; then
  if printf '%s\n' "$template" | oc -n "$namespace" diff -f -; then
    echo "MachineSet $name already matches the template; leaving it unchanged"
  else
    status=$?
    if [[ "$status" -eq 1 ]]; then
      echo "ERROR: MachineSet $name differs from the template; leaving it unchanged" >&2
    else
      echo "ERROR: Could not compare MachineSet $name (oc diff exit $status)" >&2
    fi
    exit "$status"
  fi
else
  printf '%s\n' "$template" | oc -n "$namespace" create --save-config -f -
  echo "Created MachineSet $name from the RHDP template"
fi
