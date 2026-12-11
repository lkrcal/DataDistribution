#!/bin/bash
# FST with DataDistribution as input, inside a dd-deps container: run it with docker/dd-run --fst.
# Writes one directory per run into the current directory (/fst in the container).
# Mirrors /tools/epn-tools/fst_run.sh (dataset, workflow parameters, excluded detectors, CCDB),
# but CPU by default (GPUTYPE=HIP needs a dd-deps:...-hip image and the GPU devices), and StfBuilder
# from the DD CMake build: build/$DD_PRESET (default debug), or DD_BUILD_DIR relative to the DD checkout.
# start_tmux.sh runs two reconstruction workflows (NUMAID 0 and 1, logs dpl_tasks_0/1; a TF goes to
# one of them), StfBuilder (dpl_tasks_2) and the calibration aggregators (dpl_tasks_3_*).
export PATH=/opt/alice/DataDistribution/${DD_BUILD_DIR:-build/${DD_PRESET:-debug}}/bin:$PATH
echo "StfBuilder: $(which StfBuilder)"

DATASET_PATH=${DATASET_PATH:-/scratch/fst/fst-2025-09-24}
# FST_HOST: the host's name, from dd-run (the container's own hostname is its ID)
WORKDIR=$PWD/${FST_HOST:-$(hostname -s)}_$(basename $DATASET_PATH)_$(date +%FT%T)
mkdir -p $WORKDIR/gen_topo && cd $WORKDIR
echo "Working and logging directory: $WORKDIR"

# as in fst_run.sh
export FILEWORKDIR=$DATASET_PATH
export SEVERITY=${SEVERITY:-info}   # fst_run.sh uses error, which hides the reconstruction time lines
export GEN_TOPO_WORKDIR=$WORKDIR/gen_topo
export ARGS_EXTRA_PROCESS_o2_eve_export_workflow="--disable-write"
export WORKFLOW_PARAMETERS=${WORKFLOW_PARAMETERS-EVENT_DISPLAY,CALIB,CALIB_LOCAL_AGGREGATOR,CALIB_PROXIES}
export WORKFLOW_DETECTORS_EXCLUDE=${WORKFLOW_DETECTORS_EXCLUDE-PHS,CPV}
# DD sends end-of-stream TFDELAY after the last TF; CPU reconstruction takes ~60 s per TF
export NTIMEFRAMES=${NTIMEFRAMES:-1} TFDELAY=${TFDELAY:-90}
# only for the MI100 safety check in start_tmux.sh
export EPN_NODE_MI100=$(lspci | grep -q MI100 && echo 1 || echo 0)

# differences: one workflow, CPU by default, EPN-internal CCDB set here (start_tmux.sh sets it only in EPN mode)
export FST_TMUX_NO_EPN=1 GPUTYPE=${GPUTYPE:-CPU}
echo "GPUTYPE=$GPUTYPE NTIMEFRAMES=$NTIMEFRAMES TFDELAY=$TFDELAY"
export SHMSIZE=${SHMSIZE:-$((128 << 30))} DDSHMSIZE=${DDSHMSIZE:-$((32 << 10))}
export DPL_CONDITION_BACKEND=${DPL_CONDITION_BACKEND:-http://o2-ccdb.internal}
export ALL_EXTRA_CONFIG="${ALL_EXTRA_CONFIG:-};NameConf.mCCDBServer=${DPL_CONDITION_BACKEND};"
export GEN_TOPO_QC_OVERRIDE_CCDB_SERVER=${DPL_CONDITION_BACKEND}

# FST_TMUX_KILLCHAINS: 60 s after StfBuilder ends, send SIGINT to every DPL workflow. Without it the
# calibration aggregators wait forever for an end of stream when the reconstruction or StfBuilder crashed.
export FST_TMUX_BATCH_MODE=1 FST_TMUX_NOWAIT=1 FST_TMUX_KILLCHAINS=1 FST_TMUX_LOGPREFIX=$WORKDIR/dpl_tasks

# This script is PID 1 of the container, which ignores SIGINT and SIGTERM without a handler:
# on Ctrl-C or docker stop, stop the workflows and StfBuilder, then let start_tmux.sh finish.
stop() {
  echo "fst-dd: stopping the DPL workflows and StfBuilder"
  pkill -INT -f 'o2-dpl-run --session'
  pkill -INT -x StfBuilder
}
trap stop INT TERM
$O2_ROOT/prodtests/full-system-test/start_tmux.sh dd &
fst=$!
while kill -0 $fst 2>/dev/null; do wait $fst; done   # wait returns early when a signal arrives

# DPL leaves its shared memory behind; in the tmpfs volume it would hold the RAM until the next run
rm -f /dev/shm/*fmq*

echo "Reconstruction times (both workflows):"
grep -h -E "Reconstruction time for this TF|Tracker summary" dpl_tasks_0.log dpl_tasks_1.log || echo "  none found"
failed=$(grep -lE "SEVERE|Workflow crashed|Bus error|Segmentation fault|core dumped" dpl_tasks_*.log)
if [ -n "$failed" ]; then
  echo "FST run FAILED, errors in: $failed"
  grep -h -m3 -E "First error|Bus error|Segmentation fault" $failed
  exit 1
fi
echo "FST run OK: $WORKDIR"
