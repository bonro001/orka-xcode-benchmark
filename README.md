# Orka Xcode benchmark

Each job compiles the public [XcodeBenchmark workload at c1a951a](https://github.com/devMEremenko/XcodeBenchmark/tree/c1a951ac67aaaf05b558851de94c1f7dba2fa20f), builds a local simulator fixture, then runs that fixture's unit and UI tests. The stock MIT-licensed upstream framework build uses the checked-in CocoaPods workspace and generic iOS device destination. The simulator fixture is a separate project with 12 XCTest cases and 30 XCUITests. It uses original inventory screens and seeded local data with no network services. Each top-level tab has an independent navigation stack. Explore has nested category tabs, and detail views have Overview and Activity tabs.

The fixture tests search, sort, empty states, independent tab state, nested tabs, push/back navigation, saved items and cart changes across tabs. The timings report the stock native compile, fixture build, unit suite and UI suite individually.

## Jenkins branch setup

Use a Multibranch Pipeline pointed at this repository. Its branch source needs repository read access and should discover the `benchmark/orka-xcode` branch. If the server does not index new branches automatically, scan the job after the first push. The root Jenkinsfile discovers a branch without allocating a Mac until the agent label and simulator are supplied. [Jenkins multibranch setup](https://www.jenkins.io/doc/book/pipeline/multibranch/)

Use the agent's exact label for the first qualification and a dedicated simulator on that node. The agent needs Apple silicon, Xcode with a compatible iOS simulator runtime, Python 3.9 or newer, Git, and read access to public GitHub for the pinned upstream checkout. A shared label that can select more than one node requires the simulator parameter to map correctly to the selected node. Jenkins uses its ordinary repository checkout credentials for this repo. The benchmark uses no app signing, release credentials, product source, or service endpoints.

| Parameter | First run | Stress run |
| --- | --- | --- |
| `MAC_AGENT_LABEL` | Verified exact label for the Mac | Same label |
| `SIMULATOR_UDID` | Dedicated simulator on that Mac | Same simulator |
| `SPLIT_UI` | Off for a single VM | On to run UI tests on a separate VM |
| `UI_AGENT_LABEL` | Required when split is on | Exact label for the UI VM |
| `UI_SIMULATOR_UDID` | Required when split is on | Dedicated simulator on the UI VM |
| `UI_ITERATIONS` | 1 | 5 |
| `UI_WORKERS` | 1 | Keep fixed for comparable runs |

With split mode enabled, the build agent runs the native compile, builds the fixture and runs unit tests. Jenkins transfers the built fixture products to the UI agent, which runs the UI suite without rebuilding. Both agents need matching macOS, Xcode and Simulator runtime builds, the same simulator model and the same architecture. Select agents attached to VMs with the vCPU and memory allocations you want to compare. The pipeline records actual vCPU and memory for each timed stage.

Jenkins archives stage timings, logs, execution counts and xcresults. The source cache stays available between builds, and each build gets fresh DerivedData. Use the two-guest runner below for the overlapping two-job Orka comparison.

## Host comparison

Each trial submits two identical jobs on the same physical Mac. Record the physical node ID for each guest before each trial.

| Trial | Guests on the node | Work schedule |
| --- | --- | --- |
| A | One guest with the full CPU and RAM budget | Two jobs in succession |
| B | Two guests with equal CPU and RAM | A complete job per guest, submitted together |
| B-split | Same equal guests as B | Native and fixture builds plus unit tests on guest 1, UI on guest 2 |
| C | Two guests with CPU and RAM sized for their roles | Same split schedule as B-split |

If the host allows a 12-vCPU, 32-GiB guest budget, try **12/32** for A, **6/16 + 6/16** for B and B-split, and **8/20 build + 4/12 UI** for C. Verify host reservations and Orka constraints first. Keep the total guest allocation fixed across rows. Compare B with B-split to isolate scheduling and B-split with C to isolate sizing. [Orka VM sizing](https://docs.macstadium.com/orka/orka-best-practices/size-vms-explicitly.md) · [Orka node placement](https://docs.macstadium.com/orka/orka-overview/how-orka-manages-vms)

## Guest setup

1. Use a versioned Apple silicon guest image with the same macOS build, Xcode build, simulator model and runtime build on both VMs. Use dedicated test simulators. Record the two UDIDs, since these differ by guest.
2. Copy `benchmark.py`, `run-pair.py`, `hooks/pre-push` and all of `TestFixture/` to the same absolute workspace path on both guests. Supply Python 3.9+, Git and rsync. On guests that compile, run `python3 benchmark.py fetch` to stage the pinned checkout. The upstream CocoaPods sources are checked in.
3. For the two-guest modes, configure a noninteractive SSH alias for the peer with host-key verification. Use the same absolute trial root on the guests. Preserve enough disk for clean build products and xcresults.
4. Use comparable load and thermal conditions across trials. For timed Orka comparisons, invoke the first guest from a separate controller. Upstream observed that an agent actively running on the benchmark host could affect timing. [Upstream running instructions](https://github.com/devMEremenko/XcodeBenchmark/blob/c1a951ac67aaaf05b558851de94c1f7dba2fa20f/ReadMe.md#running-a-test)

## Qualify the workload

Run all stages once before the measured matrix. For the split route, keep the entire fixture `DerivedData/Build/Products/` tree together and run the UI stage on the peer at the same job path. This verifies the actual cross-guest handoff.

```sh
python3 benchmark.py build --job "$QUALIFY"
python3 benchmark.py fixture --device "$BUILD_SIM" --job "$QUALIFY"
python3 benchmark.py boot --device "$BUILD_SIM"
python3 benchmark.py unit --device "$BUILD_SIM" --job "$QUALIFY"
python3 benchmark.py ui --device "$BUILD_SIM" --job "$QUALIFY"
```

## Run the matrix

On the first VM in each deployment, set `TRIALS` to an absolute path without spaces, `BUILD_SIM` and `PEER_SIM` to the guest simulator UDIDs, and `orka-peer` to the configured SSH alias. Each trial directory must be new on both guests.

```sh
python3 run-pair.py serial "$TRIALS/A-01" --device "$BUILD_SIM"
python3 run-pair.py independent "$TRIALS/B-01" --device "$BUILD_SIM" --peer orka-peer --peer-device "$PEER_SIM"
python3 run-pair.py split "$TRIALS/B-split-01" --device "$BUILD_SIM" --peer orka-peer --peer-device "$PEER_SIM"
python3 run-pair.py split "$TRIALS/C-01" --device "$BUILD_SIM" --peer orka-peer --peer-device "$PEER_SIM"
```

The split schedule overlaps the second job's build stages with the first job's UI tests. The matrix defaults to five executions of each UI case, for 150 executions per job, with one UI worker. Set `--ui-iterations 10` for 300 executions per job when a longer stress test is useful. Use the same iterations and worker count across all rows. Xcode relaunches the test runner between repetitions and the benchmark checks the pass count for every case. Run at least three successful measured trials per row and rotate configuration order where practical.

## Read the results

- `pair.json` gives the two-job makespan and time to completion of each job. Report median makespan and range. Two successful jobs divided by makespan in hours gives jobs per host-hour.
- Compare per-stage `timing.json` files and verify test counts and failures in `tests.json`. Repeated runs also write `executions.json` with the per-case execution counts. Keep failed attempts and collect logs, xcresults, memory snapshots and actual node placements.
- Compare compile and execution directly. Split handoff time is recorded separately and included in real pipeline makespan. Provisioning and simulator boot happen before the timed pair.

## Local qualification on December 4, 2026

Xcode 27.2 (27B52) and an iPhone 17 simulator running iOS 27.2 (24B8117) were used for qualification.

| Stage | Xcode wall time | Result |
| --- | ---: | --- |
| Clean upstream native build | 4m 15s | Passed |
| Final fixture build | 7.5s | Passed |
| Final unit suite | 3.1s | 12 passed |
| First full UI pass from relocated products | 7m 59s | 29 passed, one cart empty-state failure |
| Final empty-cart and last-item removal tests, three repetitions each | 2m 14s | Six executions passed |

The fixture now renders an explicit empty cart after the final item is removed. The two affected cases passed after that change.

## Local baseline on December 18, 2026

The native build and simulator fixture used fresh DerivedData on an Apple silicon Mac with macOS 27.2.1 (26B131) and Xcode 27.3 (27C47). The fixture tests used an iPhone 18 Pro simulator running iOS 27.3 (24C64).

| Stage | Xcode wall time | Result |
| --- | ---: | --- |
| Clean upstream native build | 186.2 s | Passed |
| Fixture build for testing | 4.4 s | Passed |
| Unit suite | 19.5 s | 12 passed |
| Full UI suite | 252.6 s | 30 passed |

One UI worker ran each case once. The individual case durations in the XCTest result bundle totaled **234.2 s (3m 54s)**, excluding simulator boot and Xcode overhead outside the cases. Both suites finished with zero failures and zero skips. The five-iteration stress run and the live Orka handoff remain to be measured.

## Run matrix trials from Jenkins

Select `BENCHMARK_MODE=serial`, `independent`, or `split` to run one two-job trial per Jenkins build. Repeat each configuration with a fresh Jenkins build number. Set `UI_ITERATIONS=5` and `UI_WORKERS=1` for the measured matrix. Select `qualification` for the original single-job pipeline.

Before deploying benchmark guests, run `orka imagecache info` for the versioned image and verify that the target node reports `Ready`. On a cache miss, start `orka imagecache add` on the target node and wait for `Ready` before provisioning. Record provisioning time separately. Run an untimed qualification on newly prepared guests and use fresh DerivedData for measured runs.

The primary Jenkins agent needs authenticated Orka CLI read access. Supply `ORKA_IMAGE`, `ORKA_NODE`, and, if needed, `ORKA_NAMESPACE` in Jenkins. The matrix stage rechecks that the image is ready on that node. Verify guest placement and image identity at provisioning. Keep infrastructure values and authentication in private Jenkins configuration.

Set `PRIMARY_CPU` and `PRIMARY_MEMORY_GIB` to the expected guest resources. Two-guest trials also require `PEER_CPU`, `PEER_MEMORY_GIB`, `PEER_SSH_ALIAS`, and `UI_SIMULATOR_UDID`. The peer needs a dedicated simulator, a host-key-verified SSH connection, and a clean checkout of the identical commit at the same absolute workspace path. Use a dedicated peer for a trial. The matrix checks guest sizing before timing. To change sizing between trials, provision fresh benchmark guests with the desired allocation and select their agent, simulator, and SSH parameters in Jenkins.

The matrix archives the pair makespan, stage reports and test results, including the peer reports. Retain the Jenkins results before recycling trial guests.

## Compare Orka with bare metal

Measure completed two-job batches on both platforms. Compare **jobs per physical Mac-hour** at the best stable configuration on each platform. Also report each job's latency, each UI suite's duration, and all failures. For a successful two-job batch, jobs per host-hour is `7200 / makespan_seconds`.

### Match the workload

- Record the benchmark commit, pinned upstream commit, Xcode build, macOS build, simulator model and runtime build. Use the same commits and toolchain across the comparison.
- Match the physical Macs by model, SoC, performance and efficiency core counts, RAM and storage class. Record the host configuration and the actual guest allocations separately. Record the node placements privately.
- Run two complete jobs per trial. Use the same iteration and worker counts on both platforms. A qualification run uses one iteration and one worker. The measured matrix uses five iterations and one worker unless the comparison explicitly uses another fixed workload.
- Start with the same pinned source staged, a dedicated booted simulator for each UI worker, and fresh DerivedData for every job. For two concurrent jobs on bare metal, give each job its own simulator UDID, job directory and DerivedData. Keep source checkout state constant.
- Verify cache readiness before provisioning each Orka guest. Capture image-cache wait, guest boot, agent connection, simulator boot and any untimed warm-up separately. Use the same warm-up procedure for each measured configuration. If cold startup represents production, publish a second end-to-end result with those costs included.

### Measure and report

1. Qualify the complete workflow on every runner. Check that each job passes its native build, fixture build, 12 unit cases and all 30 UI cases. For repeated UI runs check every case ran the requested number of times. Save failures and skips with the results.
2. Run bare-metal serial and concurrent schedules, and the Orka single-VM, concurrent complete-job and split schedules. Compare equal allocations first, then change CPU or memory distribution independently within the same total guest budget. Repeat each configuration for at least three successful trials and rotate trial order where practical.
3. Start the batch timer immediately before dispatching the first measured build. Stop when the second successful job completes. Include split transfers and waits for a busy UI worker. Record split transfer time separately and confirm job 1 UI overlapped job 2 build from their timestamps.
4. Save `pair.json`, stage `timing.json`, `tests.json`, `executions.json` when present, xcresults, Xcode logs and before/after memory and swap snapshots. Preserve raw trial results, including failures, on internal storage. Record summed XCTest case durations separately from Xcode wall time. For parallel test workers, label summed durations as case-seconds because they can overlap.
5. Report per configuration the median and range of batch makespan, jobs per host-hour, both job completion times and UI wall time. Keep failed attempts visible and report the successful-trial count alongside the total attempts. A throughput win requires comparable hardware and workload plus acceptable per-job latency and test reliability.

Use the local baseline above to qualify the workload. A platform comparison needs a measured bare-metal batch on comparable hardware.
