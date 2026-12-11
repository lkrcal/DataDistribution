#!/bin/bash
# FST with DataDistribution as input, inside a dd-deps container: run it with docker/dd-run --fst.
# Writes one directory per run into the current directory (/fst in the container).
#
# GPUTYPE=HIP (needs a dd-deps:...-hip image and the GPU devices, which dd-run passes for it):
#   the configuration of /tools/epn-tools/fst_run.sh, the EPN software validation. start_tmux.sh runs
#   in EPN mode with its own defaults: 4 GPUs per NUMA domain, GPU memory pool GPUMEMSIZE=24 GiB,
#   SHMSIZE and DDSHMSIZE 112 GiB (x 3/2 on MI100 nodes: the same 3 x 168 GiB as the online
#   shm-manager), double pipeline, RTC, EPN CCDB. MI100 settings and TFDELAY as in fst_run.sh.
# GPUTYPE=CPU (default): start_tmux.sh outside EPN mode (FST_TMUX_NO_EPN=1), smaller shared memory,
#   one TF every 90 s (CPU reconstruction takes ~60 s per TF).
#
# Both: same dataset, workflow parameters and excluded detectors as fst_run.sh. start_tmux.sh runs
# two reconstruction workflows (NUMAID 0 and 1, logs dpl_tasks_0/1; a TF goes to one of them),
# StfBuilder (dpl_tasks_2) and the calibration aggregators (dpl_tasks_3_*).
# StfBuilder comes from the DD CMake build: build/$DD_PRESET (default debug), or DD_BUILD_DIR
# relative to the DD checkout.
export PATH=/opt/alice/DataDistribution/${DD_BUILD_DIR:-build/${DD_PRESET:-debug}}/bin:$PATH
echo "StfBuilder: $(which StfBuilder)"

DATASET_PATH=${DATASET_PATH:-/scratch/fst/fst-2025-09-24}
# FST_HOST: the host's name, from dd-run (the container's own hostname is its ID)
host=${FST_HOST:-$(hostname -s)}
WORKDIR=$PWD/${host}_$(basename $DATASET_PATH)_$(date +%FT%T)
mkdir -p $WORKDIR/gen_topo && cd $WORKDIR
echo "Working and logging directory: $WORKDIR"

# as in fst_run.sh
export FILEWORKDIR=$DATASET_PATH
export SEVERITY=${SEVERITY:-error}
export GEN_TOPO_WORKDIR=$WORKDIR/gen_topo
export ARGS_EXTRA_PROCESS_o2_eve_export_workflow="--disable-write"
export WORKFLOW_PARAMETERS=${WORKFLOW_PARAMETERS-EVENT_DISPLAY,CALIB,CALIB_LOCAL_AGGREGATOR,CALIB_PROXIES}
export WORKFLOW_DETECTORS_EXCLUDE=${WORKFLOW_DETECTORS_EXCLUDE-PHS,CPV}
export NTIMEFRAMES=${NTIMEFRAMES:-3}
# fst_run.sh: EPNs above epn279 are MI100 nodes; elsewhere ask lspci (start_tmux.sh refuses to run
# on an MI100 without EPN_NODE_MI100=1)
if [ -z "${EPN_NODE_MI100:-}" ]; then
  if [[ $host =~ ^epn[0-9]+$ ]]; then
    EPN_NODE_MI100=$(( 10#${host#epn} > 279 ))
  else
    EPN_NODE_MI100=$(lspci | grep -q MI100 && echo 1 || echo 0)
  fi
fi
export EPN_NODE_MI100

export GPUTYPE=${GPUTYPE:-CPU}
if [ "$GPUTYPE" = CPU ]; then
  export FST_TMUX_NO_EPN=1 TFDELAY=${TFDELAY:-90}
  export SHMSIZE=${SHMSIZE:-$((128 << 30))} DDSHMSIZE=${DDSHMSIZE:-$((32 << 10))}
  # in EPN mode start_tmux.sh sets the CCDB itself
  export DPL_CONDITION_BACKEND=${DPL_CONDITION_BACKEND:-http://o2-ccdb.internal}
  export ALL_EXTRA_CONFIG="${ALL_EXTRA_CONFIG:-};NameConf.mCCDBServer=${DPL_CONDITION_BACKEND};"
  export GEN_TOPO_QC_OVERRIDE_CCDB_SERVER=${DPL_CONDITION_BACKEND}
else
  export FULL_MI100_SERIALIZATION=1
  if [ "$EPN_NODE_MI100" = 1 ]; then
    export TFDELAY=${TFDELAY:-2.3}
    # fst_run.sh sets GPU_proc.amdMI100SerializationWorkaround=1 for its O2PDPSuite; O2 removed the
    # option on 2025-12-03 (4b0f130b0, "Remove non-working MI100 serialization workaround") and
    # aborts on unknown keys: set it only when this O2 still has it
    if grep -qa amdMI100SerializationWorkaround $O2_ROOT/lib/libO2GPUTracking.so; then
      export CONFIG_EXTRA_PROCESS_o2_gpu_reco_workflow="GPU_proc.amdMI100SerializationWorkaround=1;${CONFIG_EXTRA_PROCESS_o2_gpu_reco_workflow:-}"
    fi
  else
    export TFDELAY=${TFDELAY:-3.1}
  fi
fi
echo "GPUTYPE=$GPUTYPE EPN_NODE_MI100=$EPN_NODE_MI100 NTIMEFRAMES=$NTIMEFRAMES TFDELAY=$TFDELAY SEVERITY=$SEVERITY"
echo "shared memory: $(df -h --output=size,used,avail /dev/shm | tail -1)"

export FST_TMUX_BATCH_MODE=1 FST_TMUX_NOWAIT=1 FST_TMUX_LOGPREFIX=$WORKDIR/dpl_tasks

# This script is PID 1 of the container, which ignores SIGINT and SIGTERM without a handler:
# on Ctrl-C or docker stop, stop the workflows and StfBuilder, then let start_tmux.sh finish.
stop() {
  pkill -INT -f 'o2-dpl-run --session'
  pkill -INT -x StfBuilder
}
# A DPL driver stops on SIGINT only after its processes did; a process waiting for an end of stream
# that will not come (the calibration proxies after a reconstruction crash) does not. SIGTERM to the
# processes of the workflows ends them, and their drivers with them; SIGKILL what is left after that.
stop_hard() {
  stop
  local t
  for t in $(seq 12); do pgrep -f 'o2-dpl-run --session' > /dev/null || return; sleep 5; done
  echo "fst-dd: SIGTERM to the processes of the DPL workflows"
  for p in $(pgrep -f 'o2-dpl-run --session'); do pkill -TERM -P $p; done
  for t in $(seq 12); do pgrep -f 'o2-dpl-run --session' > /dev/null || return; sleep 5; done
  echo "fst-dd: SIGKILL to the DPL workflows"
  for p in $(pgrep -f 'o2-dpl-run --session'); do pkill -KILL -P $p; kill -KILL $p; done
}
trap 'echo "fst-dd: stopping the DPL workflows and StfBuilder"; stop' INT TERM

$O2_ROOT/prodtests/full-system-test/start_tmux.sh dd &
fst=$!

# Watchdog. Normally the workflows end by themselves, after the end of stream from StfBuilder. When a
# process crashed they may wait forever (the calibration aggregators wait for the end of stream of
# every reconstruction workflow). start_tmux.sh's FST_TMUX_KILLCHAINS stops them 60 s after StfBuilder
# ends, which can be before the GPUs have worked off the queued TFs; here: FST_DRAIN_TIMEOUT
# (default 600 s) after StfBuilder ended, or FST_START_TIMEOUT (default 600 s) when it never started.
# The peak of the shared memory use is recorded on the way.
peak=0
watchdog() {
  local t=0 used
  sample() { used=$(df -B1M --output=used /dev/shm | tail -1); [ $used -gt $peak ] && peak=$used; echo $peak > $WORKDIR/.shm_peak_mb; }
  while ! pgrep -x StfBuilder > /dev/null; do
    kill -0 $fst 2> /dev/null || return
    [ $t -ge ${FST_START_TIMEOUT:-600} ] && { echo "fst-dd: StfBuilder did not start in $t s, stopping" | tee $WORKDIR/.watchdog; stop_hard; return; }
    sample; sleep 5; t=$((t + 5))
  done
  while pgrep -x StfBuilder > /dev/null; do sample; sleep 5; done
  t=0
  while pgrep -f 'o2-dpl-run --session' > /dev/null; do
    [ $t -ge ${FST_DRAIN_TIMEOUT:-600} ] && { echo "fst-dd: DPL workflows still running $t s after StfBuilder ended, stopping them" | tee $WORKDIR/.watchdog; stop_hard; return; }
    sample; sleep 5; t=$((t + 5))
  done
}
watchdog &
wd=$!
while kill -0 $fst 2> /dev/null; do wait $fst; done   # wait returns early when a signal arrives
kill $wd 2> /dev/null; wait $wd 2> /dev/null

# DPL leaves its shared memory behind; in the tmpfs volume it would hold the RAM until the next run
rm -f /dev/shm/*fmq*

echo "TPC reconstruction times (both workflows):"
grep -h "gpu-reconstruction.*Reconstruction time for this TF" dpl_tasks_0.log dpl_tasks_1.log || echo "  none found"
grep -h "its-tracker.*Tracker summary" dpl_tasks_0.log dpl_tasks_1.log
sent=$(grep -o "sent_total=[0-9]*" dpl_tasks_2.log | tail -1 | cut -d= -f2)
reco=$(cat dpl_tasks_0.log dpl_tasks_1.log | grep -c "gpu-reconstruction.*Reconstruction time for this TF")
echo "TFs sent by StfBuilder: ${sent:-none}, reconstructed: $reco; peak shared memory use: $(( $(cat .shm_peak_mb 2> /dev/null || echo 0) >> 10 )) GiB"

failed=$(grep -lE "SEVERE|Workflow crashed|Bus error|Segmentation fault|core dumped" dpl_tasks_*.log)
problems=()
[ -n "$failed" ] && problems+=("errors in: $(echo $failed)")
[ -e .watchdog ] && problems+=("$(cat .watchdog)")
[ "${sent:-0}" -eq "$NTIMEFRAMES" ] || problems+=("StfBuilder sent ${sent:-no} TFs of $NTIMEFRAMES")
[ "$reco" -eq "${sent:-0}" ] || problems+=("$reco TFs reconstructed of ${sent:-0} sent")
if [ ${#problems[@]} -gt 0 ]; then
  echo "FST run FAILED:"
  printf '  %s\n' "${problems[@]}"
  [ -n "$failed" ] && grep -h -m3 -E "First error|Bus error|Segmentation fault|Memory pool size exceeded" $failed
  exit 1
fi
echo "FST run OK: $WORKDIR"
