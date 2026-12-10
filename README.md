# glbf-staging

A proof-of-concept configuration repository glbx builds an image from. It holds a
small build recipe and the GitHub Actions pipeline that builds it, to exercise the
whole fan-out end to end. The real Garden Linux configuration will be far more
elaborate; this is a deliberately minimal stand-in.

## Layout

- `pkgs/<name>/` — one source package: `build.yml` (build options and runtime
  dependency declarations), `build-deps.yml` (the resolved build-tooling lock),
  `sources.yml` (the upstream source archives, by hash and URL), and `src/` (the
  imported, patched source tree).
- `rootfs.yml` — the image's shipped package set.
- `rootfs-deps.yml` — the resolved image-configuration-tooling lock.
- `.github/` — the build pipeline (see below).

Everything here is regenerable from glbx and the upstream archive via glbx's
staging-preparation step; nothing in it is authoritative, non-regenerable state.

## The build pipeline

`.github/workflows/build.yml` builds the whole artifact graph on GitHub-hosted
runners: **one graph node per matrix entry**. Each entry calls `build-node.yml`,
which builds exactly its one node with recursion inhibited (every dependency
must already be a cache hit) and then publishes that node to
`ghcr.io/<owner>/<repo>/objstore`, the shared content-addressed cache that is the
only channel between jobs.

GitHub refuses workflow files over 500 KB or 50000 YAML nodes (the node limit
is undocumented; it lives in actions/runner's `YamlObjectReader.cs`), so nodes
are not one job each. They
are aggregated into a fixed budget of **blocks**: sets of mutually independent
nodes that one matrix job builds in parallel. Block edges become job `needs:`.
Batching makes a node wait for whole upstream blocks, not just its own
dependencies, so the partition is optimized to keep that false wait small,
measured as each node's relative growth in effective dependencies. A short
chain like the kernel's signing-module dependencies therefore stays in its own
blocks instead of queueing behind the whole first layer.

The block structure is generated, not hand-written:

    pkgs/ --(glbx graph)--> graph per arch
          --(.github/optimize-blocks.py)--> .github/blocks.json
          --(.github/generate-build-yml.py)--> .github/workflows/build.yml

`.github/generate-workflow.sh` runs this end to end. It requires `glbx`, its
sandbox stub, and `python3`, and it pins the block budget (sized to the 500 KB
limit) and the 256-entry matrix cap. Both `blocks.json` and `build.yml` are
committed, and both steps are deterministic. Regenerate with:

    GLBX=path/to/glbx STUB=path/to/exec_env_stub .github/generate-workflow.sh

What a block's matrix holds is decided at run time. The `plan` job
(`.github/plan-matrix.py`) combines `blocks.json` with the registry state from
`glbx graph --check-built`, and puts into each block only the nodes that are
not yet built. Already-built nodes never show up as jobs, and a block with
nothing to build is skipped. If a job fails, each downstream block's `replan`
gate (otherwise skipped at no cost) recomputes that block's matrix and drops the
nodes whose dependencies did not get built. Unrelated nodes still build, and
every red job is a real failure. The dropped nodes are listed in the gate's step
summary.

A run's first job (`build-glbx`) compiles glbx from a chosen ref
(`glbx-ref` dispatch input, default `main`) and shares the binaries as run-scoped
artifacts; it builds **inside glbx's own devcontainer** (`.devcontainer`, via
rootless podman, mirroring glbx's own CI) so the build-time toolchain is the
pinned, well-defined set the devcontainer ships rather than whatever the runner
happens to have. Downstream jobs install those binaries onto `PATH`
(`.github/actions/glbx-bin` drops them in `/usr/local/bin`) and run glbx directly
on the host — no container layer — needing only an unprivileged-user-namespace
sysctl for glbx's own sandbox. The run then **gates** on the graph: `check-graph`
regenerates `blocks.json` and `build.yml` from the current sources and fails if
either differs from the committed copy. So a stale committed workflow can never
silently build the wrong thing — adding or removing a package means regenerating
and committing both.

All build logic lives in hand-authored **reusable workflows**
(`.github/workflows/{build-glbx,check-graph,restore-inputs,plan,replan,build-node}.yml`).
The generated `build.yml` is thin and minified: one matrix job per block that
`uses:` `build-node.yml`, plus the block's replan gate carrying its `needs:`
edges. That is the structural wiring `check-graph` validates. Editing the
per-node build logic is a one-file edit, and regeneration only re-runs when the
graph *shape* changes.

## The update pipeline

`.github/workflows/update-packages.yml` (manual dispatch; a daily cron is committed
commented-out) opens one pull request per package whose newest Debian version is
higher than the version currently pinned on its lineage. It builds glbx, runs
`glbx check-updates` once over the selected packages, and fans out one
`update-one-package.yml` call per updatable package.

Each package job imports the new version as a pristine commit (`glbx import
--no-merge`) and opens a staging branch `update-staging/<target>/<pkg>-<version>`:

- **clean** — the import three-way-merges into the target; the branch is that
  merge and the PR is a normal one.
- **conflict** — the branch is just the pristine import; the PR is a draft
  carrying the conflicting paths, resolution instructions, and a greppable state
  block. A maintainer merges the target in locally, pushes, and comments
  `/continue-update`; `resolve-continue.yml` re-checks mergeability, optionally
  bumps the lockfile, and marks the PR ready for review.

The target branch is passed as data, so the workflow can run from `main` while
opening PRs against another branch. A branch pushed by the automatic
`GITHUB_TOKEN` does not trigger the build pipeline, so CI runs once a maintainer
pushes to or approves the update PR.
