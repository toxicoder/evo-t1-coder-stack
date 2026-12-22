---
title: Monitoring and alerts
description: "Running the observability bundle day to day: where the 30 alerts live, what Alertmanager pages on and off, why its UI stays on loopback, where a silence belongs, and how the three DGX Sparks become Prometheus targets."
tags: [operate, observability, prometheus, alertmanager, spark]
---

# Monitoring and alerts

**What's on this page**

- The alerts the bundle ships, and the two pages that show them
- What an empty `ALERTMANAGER_WEBHOOK_URL` means for who gets paged
- Why Alertmanager's UI is loopback-only, and where a silence belongs
- Making the three DGX Sparks Prometheus targets with `//scripts:spark-monitor`

**What this enables**

- Telling a firing alert from a missing exporter before you restart anything
- Enrolling the Sparks without hand-editing a Prometheus config

Every command here is a Bazel target run from a **host** shell. Inside a Coder workspace
the `docker` CLI only reaches that workspace's own DinD sidecar, so a check aimed at the
stack's own containers has to be run where the stack lives.

## Alerts

Three rule files arrive with Prometheus and need no second registration:

- `observability/prometheus/rules/stack.rules.yml` carries the twelve host alerts
- `spark.rules.yml` the eight Spark alerts
- `inference.rules.yml` the ten inference alerts - 30 in all

Prometheus evaluates them. The bundle now also runs Alertmanager
(`prom/alertmanager:v0.35.1`) to group them, hold them, and decide who hears about them.

### The alert rules

Every rule the bundle ships, with its meaning and its first check. Five Spark
alerts share one runbook: `bazelisk run //scripts:spark-monitor -- --status --box <n>`.

| Rule | Meaning | First check |
| --- | --- | --- |
| `HostCpuPegged` | Host CPU over 90% of its cores for 10m | A workspace agent or a local model run that took the box |
| `HostMemoryNearExhaustion` | Host memory over 95% for 5m; the OOM killer picks next | What is holding memory on the host |
| `HostMemoryPressureStall` | Tasks waited on memory for over 20% of wall time | Memory reclaiming faster than it frees |
| `HostFilesystemNearFull` | A mountpoint under 10% free for 15m | Compact or prune before the writer fails |
| `HostFilesystemInodesNearFull` | Inodes under 10% free for 30m; writes fail with ENOSPC before space runs out | The mountpoint's inode count |
| `HostDiskIoSaturated` | A device busy over 90% of every second for 15m | What is writing to that device |
| `HostConntrackNearLimit` | Conntrack table over 80% in use for 10m | Raise `net.netfilter.nf_conntrack_max`, or find the connection leak |
| `HostNodeExporterGap` | node_exporter silent 10m while cAdvisor answers | The node_exporter service on :9101 |
| `HostCadvisorGap` | cAdvisor silent 10m while node_exporter answers | The cAdvisor service on :9290 |
| `HostExportersSilent` | Both host exporters gone for 10m; the box is dark | The host from the LAN, then `bazelisk run //scripts:dev-stack -- status` |
| `BlackboxProbeGap` | The blackbox prober down while the host is up | The blackbox_exporter service on :9115 - restart it |
| `AlertmanagerGap` | Alertmanager unreachable; fired alerts land nowhere | The alertmanager service; its UI is loopback-only on :9093 |
| `SparkDown` | The node_exporter scrape and the blackbox probe both fail | The runbook; it is the box, not one exporter |
| `SparkHostMetricsSilent` | The probe answers but `spark:box_up` never reaches 1 | The runbook; then the stamped `exporter` label's spelling |
| `SparkGpuTempNearSlowdown` | A GPU within 8 C of the 95 C slowdown point | The room's airflow, and what saturates the fleet |
| `SparkGpuVramPressure` | Framebuffer above 95% used for 15m | The model that needs more fails to load, not slows down |
| `SparkGpuEccUncorrectable` | Uncorrectable ECC row remaps: data was lost | The runbook; then take the box out of rotation |
| `SparkGpuRowRemapFailure` | Spare rows exhausted; the card is at end of service | The DCGM remap report for that GPU |
| `SparkGpuThrottling` | SM clock below 60% of its peak while the GPU stays busy | The runbook; then the power cap, a thermal hold, or a PCIe link |
| `SparkGpuSeriesSilent` | The box answers node_exporter but its DCGM rows are gone | The runbook; then the DCGM container, or a card the driver lost |
| `LiteLLMModelErrorRatioSustained` | A model group losing traffic to failed fallbacks, 15m | The serving box behind it, before the model alias |
| `LiteLLMFallbacksFailing` | Fallbacks failing; no working path for the model | The failing fallback's exception class |
| `LiteLLMDeploymentUnhealthy` | A deployment left the healthy state; the router skips it | Whether the model group still has a backend |
| `LiteLLMDeploymentCoolingDownRepeatedly` | A deployment keeps recovering and failing again | The upstream's own log, rather than LiteLLM |
| `LiteLLMQueueWaitGrowing` | Queue wait tripling hour over hour, above 0.1s | Add capacity, not a timeout raise |
| `LiteLLMQueueWaitHigh` | Queue wait above 0.5s, sustained 10m | Every deployment staying busy |
| `LiteLLMAdmissionRejections` | Admission is rejecting requests | The rejection reason: a budget reason is the binding constraint |
| `LiteLLMAdmissionQueueSaturated` | The admission queue is holding requests | Queue depth, not the serving box, sets the latency |
| `LiteLLMBackendSeriesGone` | A listed deployment recorded no request for 10m | Whether its box answers, or it left the model group |
| `LiteLLMMetricsAbsent` | LiteLLM publishes no metrics at all | The scrape target and its bearer credential, before anything else |

### The alerts that cover the blind spots

Three of the host alerts exist because the obvious design has a blind spot:

- The two single-exporter gap alerts each wait for the *other* exporter to vouch for the
  box, so both exporters dying at once - a powered-off host, a restarted Docker - was
  silent; `HostExportersSilent` asks no second opinion and fires on the double absence.
- A dead blackbox prober produces no probe series at all, so nothing it probes can report
  it; `BlackboxProbeGap` reads `up{job="blackbox"}`, which is why Prometheus scrapes the
  prober as a service of its own.
- The same argument one layer up: every rule pages *through* Alertmanager, and an
  Alertmanager that is gone loses no series that any other rule reads, so the bundle keeps
  evaluating and firing into nothing.

`AlertmanagerGap` is critical where those two are warning, and asks both shapes of the
fault - `absent()` for the service being gone and `up == 0` for a container that runs
without answering.

### The Spark alert that closes the same shape

One Spark alert closes the same shape on the other side.

`SparkDown` needs the probe to fail as well as the scrape, so a box that is genuinely up
and simply not reporting host metrics pages nothing, and `SparkGpuSeriesSilent` asks only
the DCGM family.

`SparkHostMetricsSilent` is the one that reads a box whose health probe succeeds while
`spark:box_up` has never been 1 - the usual cause being a hand-edited file where the
stamped `exporter` label lost its exact spelling, which drops that box's group out of
every job's keep filter.

### What that means day to day

- **An empty `ALERTMANAGER_WEBHOOK_URL` is the shipped state, and it pages nobody.**
  The rules still fire and stay readable on Prometheus's `/alerts` page and on Grafana's
  Alerting page; only the delivery step is silent. Set the key to a webhook URL when you
  want a person told, and never put a URL that carries a credential in `.env`.
- **Alertmanager's UI is published on loopback only** (`OBS_ALERTMANAGER_PORT`, 9093),
  for the same reason Coder's `:2112` metrics port is: that UI can silence a firing
  alert, so an unauthenticated silencer on the LAN is a way to make a real fault
  invisible. Read it from a shell on the stack host.
- **Make silences in Alertmanager, not in Grafana.** Alertmanager owns grouping,
  silences and the repeat interval, so a silence created anywhere else does not stop the
  route - and the two views then disagree about why nobody was paged.

### The three exporters

The three exporters feeding those rules sit beside the bundle on the same
`observability` profile, all published to `127.0.0.1` only:

- node_exporter (`quay.io/prometheus/node-exporter:v1.13.1`) on `OBS_NODE_EXPORTER_PORT` (9101)
- cAdvisor (`ghcr.io/google/cadvisor:v0.61.1`) on `OBS_CADVISOR_PORT` (9290)
- blackbox_exporter (`prom/blackbox-exporter:v0.30.0`) on `OBS_BLACKBOX_PORT` (9115)

The data path behind them, and what each config file costs to change, is
[observability.md](../observability.md).

## The Spark exporters

The three DGX Sparks are not scrape targets until you make them one.

Each box needs two containers - node_exporter on `SPARK_NODE_EXPORTER_PORT` (9100) and the
NVIDIA DCGM exporter on `SPARK_DCGM_EXPORTER_PORT` (9400) - and neither exists on a box
until `--apply` creates it:

```sh
bazelisk run //scripts:spark-monitor
```

```sh
bazelisk run //scripts:spark-monitor -- --status
```

```sh
bazelisk run //scripts:spark-monitor -- --apply
```

### The three modes

Plan is the default and opens no ssh session and no docker call, so the first two are
safe to run before anything is decided.

`SPARK_MONITOR_ENABLED` (false as shipped) is the opt-in that decides whether `--targets`
prints the three boxes or an empty array, and the DCGM image comes from
`SPARK_DCGM_EXPORTER_IMAGE`.

That one tag - `nvcr.io/nvidia/k8s/dcgm-exporter:4.4.2-4.7.0-ubuntu22.04` - is the pin
this stack could not verify upstream, so `--apply` is what proves it:

- it surfaces whatever the registry answers when the pull fails
- `--status` prints the tag a box actually runs

### The targets file and the walkthrough

`--targets` prints the `sparks.json` that Prometheus reads through `file_sd_configs`; the
redirect that writes it on the host, the refresh interval, and what an absent file mean
are in `observability/spark-targets/README.md`.

The box-by-box walkthrough, the counter file the DCGM container is handed, and the failure
modes are [spark-monitoring.md](../spark-monitoring.md).

## Where to look next

- [Observability bundle](../observability.md) - the ten profile-gated services, the path
  a metric takes, the retention, and what the bundle costs on disk
- [Spark monitoring](../spark-monitoring.md) - enrolling the three DGX Sparks: the two
  exporter containers, the `SPARK_MONITOR_ENABLED` opt-in, and what `--apply` does to a
  box.
- [Rotate a credential](secrets.md) - what to re-check after a key the bundle reads moves
