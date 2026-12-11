#!/bin/bash
# FST with DataDistribution as input, inside a dd-deps container: run it with docker/dd-run --fst.
# Writes one directory per run into the current directory (/fst in the container).
# Mirrors /tools/epn-tools/fst_run.sh (dataset, workflow parameters, excluded detectors, CCDB),
# but one DPL workflow, CPU by default (GPUTYPE=HIP needs a dd-deps:...-hip image and the GPU devices),
# and StfBuilder from the DD CMake build: build/$DD_PRESET (default debug), or DD_BUILD_DIR relative to the DD checkout.
export PATH=/opt/alice/DataDistribution/${DD_BUILD_DIR:-build/${DD_PRESET:-debug}}/bin:$PATH
echo "StfBuilder: $(which StfBuilder)"

DATASET_PATH=${DATASET_PATH:-/scratch/fst/fst-2025-09-24}
WORKDIR=$PWD/$(hostname -s)_$(basename $DATASET_PATH)_$(date +%FT%T)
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

export FST_TMUX_BATCH_MODE=1 FST_TMUX_NOWAIT=1 FST_TMUX_LOGPREFIX=$WORKDIR/dpl_tasks
$O2_ROOT/prodtests/full-system-test/start_tmux.sh dd && echo "FST run done" || echo "FST run failed"
grep -h -E "Reconstruction time for this TF|Tracker summary" dpl_tasks_0.log || echo "no reconstruction time found"
