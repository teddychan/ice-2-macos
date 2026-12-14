# Ice 2 Debug on a disposable macOS guest

## Build once on the host

From the checkout root, get the commit count with `git rev-list --count HEAD` and
the timestamp with `git log -1 --format=%cI`. Substitute both in this example.

```sh
bash scripts/build-vm-stage.sh 1468 2026-12-08T16:55:11+08:00
```

Start with a checkout outside Applications. Both `build/vm-stage` and
`build/VMDerivedData` must be absent. The script creates a private staging
folder and uses the same Debug identity, stamps and signing checks as the
local workflow. It never quits, installs or launches an app. Copy the stage
to private media before preparing another build. Use a fresh checkout for
a retry if either folder remains.

Record the absolute stage path, app path, zip path, binary SHA256, CDHash and
all three file hashes separately. Pin and verify the hashes before attaching
the input disk. A manifest on the same disk cannot authenticate its own runner.
Copy exactly `payload.zip`, `run.sh` and `SHA256SUMS` to the input root (2 GiB
maximum). The generated runner includes the expected version, build, binary
SHA256 and CDHash.

## Use the guest console

Use at most two simultaneous clones with separate disks. Start each offline
with no host shares, clipboard or remote login. Attach read-only QAINPUT and
a fresh writable QAOUTPUT. Choose a new label using only ASCII letters and
digits. Replace every occurrence of `Test1` with that label.

```sh
/bin/bash /Volumes/QAINPUT/run.sh /Volumes/QAOUTPUT/result Test1
```

Wait for exit 0 and a staged result. Detach QAINPUT before running the copy.

```sh
/bin/bash ~/QA/Test1/run.sh /Volumes/QAOUTPUT/result Test1 run
```

The runner rechecks the manifest, extracts into `~/QA/Test1`, checks the
signature and pinned identity, then asks LaunchServices to open that exact
app. Only relative links within the same embedded framework are supported.
Parent hops are refused. Use a fresh clone and disks after a failure.

## Evaluate results

Require exit 0 from both commands. Collect `/Volumes/QAOUTPUT/result` (1 GiB
limit). Require `stage.json`, `stage.log`, `run.log` and `result.json`. The final
JSON must report the matching label, launched status, zero exit code, PID,
app identity and matching hashes. The logs contain only phase, step and
outcome. Elapsed time is in milliseconds with one-second resolution.
Exit 2 indicates a preflight refusal. Any nonzero exit, missing evidence or
mismatch fails the run, even if an earlier result exists. Unsafe output paths
and reused state can be rejected before any report is written.

## Verification

Run `bash scripts/test-vm-debug.sh` at the checkout root to check host argument
refusals before any build. On the host, check the guest runner only with
`bash -n scripts/guest-install.sh` and ShellCheck when available.

Verify guest behavior in the first macOS VM lane rehearsal. Use both console
commands above, detach QAINPUT between them and compare the recorded identity,
hashes and launch evidence with the host build.
