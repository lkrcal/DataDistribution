# DataDistribution development in containers on epn290 (EPN-592)

These files are in `docker/` of the DataDistribution repository. Everything runs as your own user, in a workspace: the directory that contains the DD checkout (`/data/lkrcal/alice` on epn290). The scripts find the workspace from their own location, and all commands below assume `cd` into it.

**Setting up a new workspace:**
```bash
mkdir -p /data/$USER/alice && cd /data/$USER/alice
git clone -b epn-592-presets git@github.com:lkrcal/DataDistribution.git      # these scripts
git clone -b dd-ucx git@github.com:lkrcal/alidist.git                       # alidist + UCX for DD
# optional: copy deps/mirror from an existing workspace, see "Source mirrors" below
```

| Path | What |
|---|---|
| `DataDistribution/` | your DD checkout, mounted into the containers; `docker/` holds the scripts in this README |
| `alidist/` | your alidist checkout, to work in |
| `alidist-<name>/` | alidist worktrees, one per base you build (`alidist-daily`, `alidist-6448`); `dd-deps` builds from one |
| `DataDistribution/build/<image>/` | DD CMake build trees, one per image (see [Developing DD](#3-developing-dd)) |
| `deps/<tag>/sw` | aliBuild installation behind the image `dd-deps:<tag>` |
| `deps/mirror/` | git mirrors of the sources, shared by all installations (see [Source mirrors](#source-mirrors)) |
| `fst/` | one directory per FST run |
| `logs/` | logs of plans, builds and image builds |

Every script prints each docker command, prefixed with `+`, before running it. With `-n` it only prints them, so you can review a step or run it yourself.

## Images

| Image | Contents | Made by |
|---|---|---|
| `dd-builder:slc10` | the ALICE slc10 builder, aliBuild 2.0.8, tmux, numactl, clangd | `docker build`, [step 1](#1-builder-image) |
| `dd-deps:alidist-<hash>` | builder + DD dependencies, O2DPG, QualityControl from alidist `<hash>`; O2 without GPU code, as published by the release builds | `DataDistribution/docker/dd-deps`, [step 2](#2-dependency-image-dd-deps) |
| `dd-deps:alidist-<hash>-hip` | the same, but O2 with HIP for MI50/MI100 (gfx906, gfx908) | `DataDistribution/docker/dd-deps --hip` |
| `dd:<dd-hash>-alidist-<hash>` | a `dd-deps` image plus DD built by aliBuild, as in production | `docker commit`, [step 3](#alibuild-build-of-dd-and-a-dd-image) |

`<hash>` is `git rev-parse --short` of the alidist commit; the image label `alidist.commit` has the full hash, and `dd-deps.flavour` says `cpu` or `hip`.

**Naming:** `dd-deps image` names an image by its alidist hash. Then give it one name that says what it is, and drop the hash name:

```bash
docker tag dd-deps:alidist-c36718dc9 dd-deps:alidist-o2-daily-20261211-cpu && docker rmi dd-deps:alidist-c36718dc9
```

- **Scheme:** `dd-deps:alidist-o2-daily-<date>-<flavour>` for an alidist base that is an O2 daily, `dd-deps:alidist-pr<number>-<flavour>` for an alidist pull request, `dd:<dd-hash>-<the dd-deps name without dd-deps:>` for a DD image.
- **`dd-deps status` finds the images of an installation by their labels,** whatever they are called.
- **`dd-run` keys the DD build tree on the image name** (`build/dd-deps_<name>`). After renaming an image, rename its build tree the same way; the path inside the container stays the same, so the build carries on.

## 1. Builder image

Rebuild it when you change `slc10-builder.alibuild.Dockerfile`: a new aliBuild version, a new upstream builder, or more OS packages.

```bash
docker build -t dd-builder:slc10 -f DataDistribution/docker/slc10-builder.alibuild.Dockerfile DataDistribution/docker/ \
  2>&1 | tee logs/$(date +%Y%m%d-%H%M)-dd-builder-image.log
```

- **The upstream builder is pinned by digest.** To move to a newer one, run `docker pull registry.cern.ch/alisw/slc10-builder:latest`, then put the digest from `docker inspect --format '{{index .RepoDigests 0}}' registry.cern.ch/alisw/slc10-builder:latest` into the `FROM` line.
- **Then rebuild the `dd-deps` images on top of it.** `DataDistribution/docker/dd-deps image` is enough: the installations in `deps/` stay valid as long as the OS packages they link against don't change.

## 2. Dependency image (dd-deps)

`DataDistribution/docker/dd-deps` installs, from one alidist commit, everything `DataDistribution`, `O2DPG` and `QualityControl` need. It uses the flags of the published slc10 release builds (`o2build`), so aliBuild downloads every package the release builds published and compiles only the rest. Run `DataDistribution/docker/dd-deps --help` for all options.

```
DataDistribution/docker/dd-deps plan   [-n] [--hip] [ALIDIST_DIR]   # what would be downloaded and what compiled; ~1 min
DataDistribution/docker/dd-deps build  [-n] [-q] [--hip] [ALIDIST_DIR]   # aliBuild in a detached container; resumable
DataDistribution/docker/dd-deps status      [--hip] [ALIDIST_DIR]
DataDistribution/docker/dd-deps image  [-n] [--hip] [ALIDIST_DIR]   # copy the finished installation into dd-deps:<tag>
DataDistribution/docker/dd-deps shell  [-n] [--hip] [ALIDIST_DIR]   # shell in the build environment, to debug a failure
```

`ALIDIST_DIR` is the alidist checkout to build from, a path or a directory name in the workspace; it defaults to `alidist`. It is mounted into the build as it is, and the tag comes from its `HEAD` commit. Give every base its own git worktree, so a build never sees you switch branches:

```bash
git -C alidist worktree add ../alidist-6448 dd-ucx-6448
DataDistribution/docker/dd-deps plan --hip alidist-6448
```

- **Keep the worktree still while its build runs.** Don't commit, switch branches or edit recipes in it. `build` and `image` refuse to start if it has uncommitted or untracked changes: aliBuild reads every recipe in the directory, and the tag only names `HEAD`. The build checks again at its end and fails if `HEAD` moved or files changed.
- **A new commit in the worktree means a new tag**, so a new installation in `deps/<tag>`. The old one stays as it was.
- **`plan` and `shell` accept changes, with a warning**, so you can try a recipe edit before committing it.
- **A branch can be checked out in only one worktree.** Before adding a worktree for the branch `alidist/` is on, move `alidist/` off it (`git -C alidist switch --detach`).

### 2a. Choose the alidist commit

**The current image** is `b5e91ff7d`: the alidist release commit `245e15347` plus our commit "Data Distribution: add UCX as dependency". DD needs UCX on top of every alidist base until that commit is merged.

**An alidist pull request**, for example David's PR 6448:
```bash
git -C alidist fetch upstream pull/6448/head:pr-6448      # git fetch -f ... to update it later
git -C alidist worktree add -b dd-ucx-6448 ../alidist-6448 pr-6448
git -C alidist-6448 cherry-pick b5e91ff7d                 # Data Distribution: add UCX as dependency
DataDistribution/docker/dd-deps plan --hip alidist-6448
```

**Another base,** a release tag or `upstream/master`: do the same with a branch and a worktree starting from it, for example `git -C alidist worktree add -b dd-ucx-daily ../alidist-daily upstream/master`.

**Updating a base** (a new push to the PR): fetch, then rebase or reset the branch in its worktree while no build of it runs. The new `HEAD` gets a new tag and installation.

### 2b. Plan

```bash
DataDistribution/docker/dd-deps plan --hip alidist-6448
```

The plan prints the `build` lines and a count; the full aliBuild plan goes to `logs/*-dd-deps-plan-<tag>.log`. `reuse` means downloaded from S3, or already installed. Everything else gets compiled, and the plan is the proof of what can't be downloaded. Results from 2026-12-11:

| alidist | CPU (default) | `--hip` |
|---|---|---|
| `b5e91ff7d` (release + UCX) | 111 downloaded, 2 compiled: ucx, DataDistribution | 108 downloaded, 6 compiled: ucx, gpu-system, ONNXRuntime, O2, QualityControl, DataDistribution |
| PR 6448 `9e1e668d0` + UCX (2026-12-08) | 11 downloaded, 104 compiled | 10 downloaded, 106 compiled (adds ROCm) |

- **`--hip` and the release builds:** `--hip` sets David's variables, `ALIBUILD_O2_FORCE_GPU=build ALIBUILD_O2_FORCE_GPU_CUDA=0 ALIBUILD_O2_FORCE_GPU_OPENCL=0`. These give `gpu-system` the version `build-from-alidist-rocm_arch_gfx906_gfx908-miopen-migraphx`. The release builds don't set these variables, so they build `gpu-system/auto`, without GPU code. Every package that depends on gpu-system gets a new hash, which nobody publishes.
- **PR 6448:** it moves to GCC 16, so almost everything has to be compiled, GPU or not.
- **Not checked:** slc10 pull request builds may also be in the content-addressed store `alibuild-cas`, but reading it needs S3 credentials.

### 2c. Build

```bash
DataDistribution/docker/dd-deps build --hip alidist-6448
docker logs -f dd-deps-build-alidist-<hash>-hip    # follow; Ctrl-C stops only the following
DataDistribution/docker/dd-deps status --hip alidist-6448
```

- **Where things go:** the build runs in the container `dd-deps-build-<tag>` (image `dd-builder:slc10`) with `deps/<tag>/sw` mounted as `/opt/alice/sw` and the worktree as `/opt/alice/alidist`. For a worktree it also mounts `alidist/.git` at its own path, because the worktree's `.git` file points there. The log goes to `logs/*-dd-deps-build-<tag>.log` and ends with `dd-deps build: done` or `FAILED`.
- **Following the build:** without a terminal, aliBuild shows a package's build output only with `--debug`, so `dd-deps build` passes it: `docker logs -f` and the build log show the compiler output of every package as it builds. `-q` leaves it out; each package's output is still in `deps/<tag>/sw/BUILD/<package>-latest/log` while it builds, and stays there only if it fails (aliBuild deletes the build directory of an installed package).
- **Progress:** the build container also runs `build-progress`, which writes to the build log a line when a package starts or stops compiling, and every 10 minutes while one compiles: `build-progress: compiling O2 (52 min, log 18234 lines); 87 packages installed`. You can run it on the host for any installation, also for a build started without it: `DataDistribution/docker/build-progress deps/<tag>/sw`.
- **`recc`:** `o2build` sets `USE_RECC=1` like the release builders, otherwise HepMC3, O2 and O2Physics would get other hashes and never be downloaded. Their recipes then compile through `recc`, which needs the builders' cache server at `localhost:8085` and fails without it: CMake reports that the compiler `is not able to compile a simple test program`. The `recc` in `docker/` just runs the compiler; it is mounted, and copied into the images, as `/usr/local/bin/recc`, ahead of the real `/usr/bin/recc`.
- **Resuming:** run the same `build` command again after a failure, a fix or a reboot; aliBuild skips the packages that are already installed. Stop a build with `docker stop dd-deps-build-<tag>`.
- **Debugging a failed package:** aliBuild prints the path of its log under `deps/<tag>/sw/BUILD/`. `DataDistribution/docker/dd-deps shell ...` opens a shell with the same mounts; run `o2build <package> -j 96 --debug` there.
- **`JOBS=128 DataDistribution/docker/dd-deps build ...`** changes the parallelism (default 96). epn290 has 192 cores and 1 TB of RAM.
- **CPU and HIP never mix.** The flavour is stored in `deps/<tag>/sw/o2build.env`, and `o2build` reads it for every build in that installation, inside the image too.
- **Builds of different worktrees can run in parallel**, each in its own container. Run their first plans one after the other: a plan clones the missing mirrors in the shared `deps/mirror`, and two clones of the same mirror would collide. Two builds at the default `JOBS=96` use all 192 cores.
- **Rough durations:** the CPU flavour of a release commit downloads about 37 GB in 15-30 min. `--hip` on a release commit adds O2 and ONNXRuntime from source, about 1-2 h. PR 6448 compiles the whole stack, GCC, ROOT, Geant4 and ROCm included: plan for most of a day.

### 2d. Image

```bash
DataDistribution/docker/dd-deps image --hip alidist-6448
docker builder prune -f      # the build cache keeps a copy of the installation (~40 GB)
```

- **What it does:** copies `deps/<tag>/sw` and the alidist commit into `dd-deps:<tag>` (`dd-deps.Dockerfile`). The image gets a standalone clone of the commit in `/opt/alice/alidist`, because a worktree's `.git` points outside the image; `ddbuild` in the image needs those recipes. It refuses to run unless the build finished and the worktree is still at that commit without changes.
- **Check:** `ddbuild --plan` in the new image must compile nothing but DataDistribution.
- **Keep `deps/<tag>/` as long as you might rebuild the image** (for example after a new builder image), or build more packages into it.

### 2e. Cleanup

```bash
docker images dd-deps; docker image rm dd-deps:<tag>
rm -rf deps/<tag>                    # the installation; the image does not need it
docker system df
```

Old leftovers you can delete:

| Leftover | Why it can go |
|---|---|
| `sw/` | old plan workspace; its git mirrors are already in `deps/mirror` |
| `plan-6448/` | the plan experiments of 2026-12-08 |
| `docker.bak-20261211/` | the scripts before `dd-deps` and `dd-run`, from before they moved into the DD repository |
| `dd-deps:alidist-245e15347` | an image without UCX |
| `deps/<tag>/alidist` | the alidist copies made by `dd-deps` before it built from worktrees |

### Source mirrors

**Why aliBuild contacts the source servers:** aliBuild computes the hash of every package in the graph, including those it only downloads from S3. For that it needs the git refs of each package's source repository: a branch tag (for example `master`) resolves to its tip, and a tag to its commit. It reads the refs from a bare mirror, `deps/mirror/<package>`.

**When it goes upstream:** only when a mirror is missing; it then clones it once from the upstream server. `o2build` never passes `-u/--fetch-repos`, so an existing mirror is never updated and its upstream is never contacted again.

**What still needs the network:**
- **A plan or download-only build:** with complete mirrors, only S3 (`s3.cern.ch`, the tarballs).
- **Every package aliBuild compiles:** it checks out from the upstream URL in the recipe (`git clone <source> --reference deps/mirror/<package>`; the mirror only saves the transfer). With `--hip` on `b5e91ff7d`: github.com for ucx, O2, ONNXRuntime, QualityControl and DataDistribution; gpu-system has no sources. Avoiding that would mean editing the recipes' `source` URLs in alidist, which can also change the package hashes.

**What a fresh mirror pulls from:** for the graph of `b5e91ff7d`, the 104 mirrors (~400 MB) come from github.com (91), gitlab.cern.ch (8), gitlab.com (2), gitlab.onelab.info, gitlab.gnome.org and git.code.sf.net (one each). Cloning them takes a few minutes.

**When a server is down:** the plan or build stops with `Error during git clone for reference repo for <package>`. On 2026-12-11, `gitlab.onelab.info` (gl2ps) was unreachable from epn290. The fix is to copy that mirror from another workspace, or from any bare clone of the repository: `cp -a OTHER/deps/mirror/gl2ps deps/mirror/`.

**To avoid these servers entirely,** keep `deps/mirror` and copy it to new workspaces. A newer alidist commit then only needs the mirrors of packages that are new to it.

**Caveat:** packages that follow a branch resolve it from the mirror as cloned. If the release builders saw a newer tip, the hash differs and the plan shows a `build` for that package. Updating that one mirror (`git -C deps/mirror/<package> fetch`) fixes it.

## 3. Developing DD

`DataDistribution/docker/dd-run` starts a container from a `dd-deps` (or `dd`) image, with the DD checkout mounted as `/opt/alice/DataDistribution` and the dependency environment loaded. Edit on the host, build in the container.

```bash
DataDistribution/docker/dd-run                                         # shell in the newest dd-deps image
DataDistribution/docker/dd-run --image dd-deps:alidist-<hash>-hip      # or DD_IMAGE=... DataDistribution/docker/dd-run
DataDistribution/docker/dd-run bash -c 'cmake --preset debug && cmake --build --preset debug && ctest --preset debug'
```

**Inside the container:**
```bash
cmake --preset debug                 # configure: Ninja, -O0, same options as the alidist recipe
cmake --build --preset debug         # build and install, incremental
ctest --preset debug
cmake --preset relwithdebinfo && cmake --build --preset relwithdebinfo   # optimized, like aliBuild
```

- **Presets:** they are in `DataDistribution/CMakePresets.json`, on branch `epn-592-presets`. They take every dependency path from the environment the image loads (`alice-dd.sh`).
- **One build tree per image:** `dd-run` mounts `DataDistribution/build/<image>` (`:` becomes `_`) over `build/` in the container. So `build/debug` inside is `build/dd-deps_alidist-<hash>/debug` on the host, and switching images never mixes two dependency sets in one CMake cache. Your earlier `build/debug` was moved to `build/dd-deps_alidist-b5e91ff7d/debug`.
- **`compile_commands.json`** is in the build tree and uses container paths, so clangd has to run in the container (the VS Code dev container is still to do).
- **Other mounts:** `$TOP/fst` as `/fst`, `/scratch/fst` read-only, and the GPU devices for `-hip` images. `-e VAR=VALUE` sets environment variables. `DataDistribution/docker/dd-run --help` lists all options.

### aliBuild build of DD and a dd image

This is the production build (RelWithDebInfo, the alidist recipe), installed into the image's `/opt/alice/sw`, and the container is then committed as an image:

```bash
DEPS=dd-deps:alidist-$(git -C alidist-daily rev-parse --short HEAD)-hip     # or any dd-deps image
DDREV=$(git -C DataDistribution rev-parse --short HEAD)
git -C DataDistribution diff --quiet HEAD || DDREV=$DDREV-dirty
TAG=$DDREV-${DEPS#dd-deps:}
docker run -it --name dd-build-$TAG --shm-size 64g \
  -v $PWD/DataDistribution:/opt/alice/DataDistribution \
  $DEPS ddbuild -j 128 2>&1 | tee logs/$(date +%Y%m%d-%H%M)-dd-build-$TAG.log
docker inspect --format 'exit code: {{.State.ExitCode}}' dd-build-$TAG
docker commit --change "LABEL dd.commit=$(git -C DataDistribution rev-parse HEAD)" dd-build-$TAG dd:$TAG
docker rm dd-build-$TAG
```

## 4. FST

```bash
DataDistribution/docker/dd-run --image dd-deps:<tag>-hip --fst -e GPUTYPE=HIP -e NTIMEFRAMES=10   # on the GPUs, as on an EPN
DataDistribution/docker/dd-run --fst                                         # CPU, 1 TF
DataDistribution/docker/dd-run --fst -e NTIMEFRAMES=3 -e TFDELAY=200         # CPU, more TFs
DataDistribution/docker/dd-run --fst -e DD_PRESET=debug                      # StfBuilder from build/debug
```

**Before the first run, build DD with the relwithdebinfo preset in the same image** (section 3): the FST takes `StfBuilder` from that image's build tree, optimized like the aliBuild package on the EPNs.

**GPU (`GPUTYPE=HIP`):** the configuration of `/tools/epn-tools/fst_run.sh`, the EPN software validation. `start_tmux.sh` runs in EPN mode with its own defaults, as on an EPN:
- 4 GPUs per NUMA domain, two reconstruction workflows, GPU memory pool `GPUMEMSIZE` 24 GiB, double pipeline, RTC (runtime compilation of the GPU code, the first minute of a run), CCDB `http://o2-ccdb.internal`;
- shared memory: on MI100 nodes (`EPN_NODE_MI100=1`, epn280 and up, set by the script) 168 GiB per reconstruction workflow and 168 GiB for StfBuilder, the same as the online `shm-manager.service`;
- from `fst_run.sh`: `TFDELAY` 2.3 s on MI100 (3.1 s on MI50), `FULL_MI100_SERIALIZATION=1`, the dataset `/scratch/fst/fst-2025-09-24`, `WORKFLOW_PARAMETERS=EVENT_DISPLAY,CALIB,CALIB_LOCAL_AGGREGATOR,CALIB_PROXIES`, `WORKFLOW_DETECTORS_EXCLUDE=PHS,CPV`, `SEVERITY=error`;
- `GPU_proc.amdMI100SerializationWorkaround=1` from `fst_run.sh` only when the O2 still has it: O2 removed it on 2025-12-03 (4b0f130b0) and aborts on an unknown key;
- differences to `fst_run.sh`: O2 from the image instead of `module load O2PDPSuite/epn-...`, StfBuilder from the DD build, and fewer TFs (`fst_run.sh` sends 1024).

**CPU (default):** `start_tmux.sh` outside EPN mode (`FST_TMUX_NO_EPN=1`), 128 GiB per workflow, 32 GiB for StfBuilder, one TF every 90 s.

**Variables** (set with `-e VAR=VALUE`):

| Variable | Default | Meaning |
|---|---|---|
| `GPUTYPE` | `CPU` | `HIP` with a `-hip` image |
| `NTIMEFRAMES` | `3` (GPU), `1` (CPU) | TFs StfBuilder sends; each goes to one of the GPUs |
| `TFDELAY` | `2.3` (MI100), `3.1` (MI50), `90` (CPU) | seconds between TFs. On CPU the reconstruction takes ~60 s per TF; with too short a delay the TF arrives after the end of stream |
| `DD_PRESET` / `DD_BUILD_DIR` | `relwithdebinfo` / `build/$DD_PRESET` | where `StfBuilder` comes from |
| `SEVERITY` | `error` (GPU), `info` (CPU) | GPU as `fst_run.sh`, which still prints the reconstruction times; on CPU `error` hides them |
| `FST_START_TIMEOUT`, `FST_DRAIN_TIMEOUT` | `600` | watchdog, below |
| `DATASET_PATH`, `WORKFLOW_PARAMETERS`, `WORKFLOW_DETECTORS_EXCLUDE`, `EPN_NODE_MI100`, and the O2 variables (`GPUMEMSIZE`, `SHMSIZE`, `CONFIG_EXTRA_PROCESS_o2_gpu_reco_workflow`, ...) | | passed on to `start_tmux.sh` |

**Results:**
- Each run writes `fst/<host>_<dataset>_<date>/`: `dpl_tasks_0.log` and `dpl_tasks_1.log` are the two reconstruction workflows (`NUMAID` 0 and 1), `dpl_tasks_2.log` is StfBuilder, `dpl_tasks_3_*.log` are the calibration aggregators.
- At the end the script prints the reconstruction time of every TF, the TFs sent and reconstructed, and the peak shared memory use, then `FST run OK`, or `FST run FAILED` with the reasons and the first errors (container exit code 1). A run is OK only with no crash or `SEVERE` error, all `NTIMEFRAMES` TFs sent, and every sent TF reconstructed.
- Reference, GPU, epn290 (MI100), O2 daily-20261211: **fails**, every TF: `Memory pool size exceeded (gpu) (TPCMergerRebuild: 36640220800 > 25264783360)`. The TPC track rebuild in the merger (`GPU_rec_tpc.rebuildTrackInFit`, on by default, also in synchronous mode) is new since O2 daily-20261116 (the EPN suite epn-20261113 has no `TPCMergerRebuild`) and needs 36.6 GB per TF of this dataset, more than the 24 GiB pool of an MI100. As a diagnostic only, with `-e 'CONFIG_EXTRA_PROCESS_o2_gpu_reco_workflow=GPU_rec_tpc.rebuildTrackInFit=0;'`, the runs pass: 14-20 s GPU reconstruction time per TF (wall), 505 GiB peak shared memory (2026-12-12).
- The same with `dd-deps:alidist-pr6448-hip` (alidist PR 6448, GCC 16.2, O2 daily-20261209): the same `TPCMergerRebuild` failure with the EPN configuration; the diagnostic runs pass (2026-12-12). DD builds with GCC 16 only with the jemalloc patch in `cmake/jemalloc.cmake` and without the three counters GCC 16 reports as set but never read.
- Reference, 1 TF on CPU: its-tracker 7.5 s, TPC reconstruction 54-65 s (2026-12-11/12, O2 daily-20261211).

**What `--fst` sets up, and why:**
- **`/dev/shm`:** the docker volume `fst-shm`, a tmpfs with transparent hugepages like the host's, 512 GiB (`FST_SHM_SIZE`). `--shm-size` and `--tmpfs` give 4 KB pages; the shared memory setup then takes minutes, and StfBuilder can time out before DPL is ready.
  - **Size:** on the GPUs the reconstruction workflows lock their whole segment and StfBuilder's region is registered with the GPUs, so all of it is written: 3 x 168 GiB on an MI100 node, 505 GiB measured. The CPU FST needs much less. 256 GiB was too small already with smaller segments (`Bus error` in StfBuilder, `Error registering memory for GPU`).
  - **RAM:** the volume uses RAM for what is in it. DPL leaves its segments behind, so `fst-dd.sh` deletes `/dev/shm/*fmq*` at the end of a run (`start_tmux.sh` also does at the start).
  - **Changing the size:** a volume keeps the size it was created with, and `dd-run` refuses to use one of another size: `docker volume rm fst-shm` with no FST running, and the next `--fst` creates it again.
- **No `--network host`:** it shares the abstract unix sockets between DD and DPL (`@stfb-to-dpl`) with the whole host. The 2026-12-08 run with it sent the TF, but the readout proxy never got it. The bridge network reaches `o2-ccdb.internal` fine.
- **`--ulimit memlock=-1`** and `seccomp=unconfined`, as FairMQ shared memory and `numactl` need.
- **One FST at a time:** the container is named `dd-fst`.
- **Stopping:** Ctrl-C in the terminal of the run, or `docker stop -t 180 dd-fst`, stops the DPL workflows and StfBuilder like the watchdog below (`fst-dd.sh` is the container's PID 1, which needs its own handler for that), and the run reports `stopped by Ctrl-C or docker stop`. Processes stopped in the middle of a TF can crash on the way out (a segfault in the GPU reconstruction, in FairMQ's `~TransportFactory`). Plain `docker stop` kills everything after 10 s; the next run cleans up the shared memory.
- **Watchdog, so that a broken run does not hang:** the run is stopped when a reconstruction workflow crashed, when StfBuilder did not start within `FST_START_TIMEOUT`, or when the workflows still run `FST_DRAIN_TIMEOUT` after StfBuilder ended. Stopping escalates: SIGINT to the DPL drivers, after 60 s SIGTERM to their processes, after 60 s more SIGKILL, and SIGKILL to a StfBuilder that has not ended 30 s later. Why each step:
  - after a reconstruction crash the calibration aggregators wait forever for its end of stream, and their DPL drivers stop on SIGINT only once their processes did; SIGTERM ends those processes;
  - StfBuilder sends to DPL without a timeout (`StfToDplAdapter::sendToDpl`, `mChan.Send(mMessages)`); when the receiving workflow is gone the send never returns, and `StfBuilderDevice::ResetTask()` waits for the output thread forever, on SIGINT and SIGTERM alike (seen with DD v1.6.11 on 2026-12-12);
  - `start_tmux.sh`'s own `FST_TMUX_KILLCHAINS` stops the workflows 60 s after StfBuilder ended, which can be before the GPUs have reconstructed the queued TFs.
- **`FST_HOST`:** `dd-run` passes the host's name for the run directory and the MI100 detection; the container's own hostname is its ID.

## 5. Checking an O2 build for GPU code

**In an image:**
```bash
DataDistribution/docker/dd-run --image dd-deps:alidist-<hash>-hip bash -c \
  'ls $O2_ROOT/lib | grep -E "GPUTracking(HIP|CUDA|OCL)"; strings -a $O2_ROOT/lib/libO2GPUTrackingHIP.so | grep -o "amdgcn-amd-amdhsa--gfx[0-9a-f]*" | sort -u'
```
A CPU-only O2, like the published daily, has no `libO2GPUTrackingHIP.so`.

**Without a container, for the published builds** (anyone can do this, no credentials): the release tarball in `alibuild-repo` is a small stub that names a file in the content-addressed store.
```bash
curl -s https://s3.cern.ch/swift/v1/alibuild-repo/TARS/slc10_x86-64/store/95/950e5a17d44ac8326392017add7cf6e0a321c25b/O2-daily-20261203-0000-1.slc10_x86-64.tar.gz
# -> cas/sha256/64/64299364b510b0c9f23f96ce74298ea0fc9e5d6fd168d9648131b92efeb20552
curl -s https://s3.cern.ch/swift/v1/alibuild-cas/cas/sha256/64/64299364b510b0c9f23f96ce74298ea0fc9e5d6fd168d9648131b92efeb20552 \
  | tar tzf - | grep 'lib/libO2GPU'          # 2.6 GB download; no HIP, CUDA or OpenCL library
```
The store path (`store/95/950e...`) is the package hash from `reuse O2/... <hash>` in a plan log.

## Files in docker/

| File | Role |
|---|---|
| `slc10-builder.alibuild.Dockerfile` | `dd-builder:slc10` |
| `dd-deps` | plan, build and image of the dependency images (host) |
| `dd-deps.Dockerfile` | `dd-deps:<tag>`, only used by `dd-deps image` |
| `dd-run` | dev and FST containers (host) |
| `fst-dd.sh` | the FST, in the container (`dd-run --fst`) |
| `build-progress` | progress lines for an aliBuild installation, run next to the build by `dd-deps build` |
| `recc` | replaces the remote-cache compiler launcher by a plain call of the compiler |
| `o2build` | aliBuild with the release flags, a clean environment and the GPU flavour of the installation |
| `ddbuild` | `o2build DataDistribution` |
| `alice-dd.sh` | environment of the dependencies (`/etc/profile.d`, loaded by `dd-entrypoint`) |
| `dd-entrypoint` | loads `alice-dd.sh`, then runs the command |
