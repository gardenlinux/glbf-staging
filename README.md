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
- `rootfs-<label>.yml` — one rootfs variant's shipped package set (`min`,
  `base`, `initrd`, `extra`, …, plus the generated Garden Linux flavor variants,
  see `tools/flavor-gen/`), with optional setup scripts in
  `rootfs-<label>.conf.d/`.
- `rootfs-deps.yml` — the resolved image-configuration-tooling lock (the reserved
  label `deps`).
- `images.yml`, `images.d/` — the image specs, the image types' assembly scripts
  and tooling locks, and the image-assembly tooling packages
  (`images.d/tooling/`).
- `legacy-builder/` — Garden Linux builder features built by glbx's
  legacy-builder compat mode: a mirror of the gardenlinux `features/`, the
  package map, dev signing keys, helpers and tooling locks. Its own
  `README.md` describes it; e.g.
  `glbx build --target legacy-builder-disk:kvm-gardener_prod:amd64`.
- `run-vm.sh` — boots a built disk (`image:disk:<arch>` or
  `legacy-builder-disk:<cname>:<arch>`) in qemu.
- `.github/` — the build pipeline (see below).

Everything here is regenerable from glbx and the upstream archive via glbx's
staging-preparation step; nothing in it is authoritative, non-regenerable state.

## The build pipeline

`.github/workflows/build.yml` builds the whole artifact graph on GitHub-hosted
runners with [glbx-ci](https://github.com/gardenlinux/glbx-ci), a distributed
coordinator for glbx. Every target is still built exactly as before — one node
at a time with recursion inhibited, every dependency already a cache hit, then
published to `ghcr.io/<owner>/<repo>/objstore`, the shared content-addressed
cache that is the only channel between machines — but targets are no longer
jobs. A small, static set of jobs runs the build:

| Job | Does |
| --- | --- |
| `build-glbx`, `build-glbx-ci` | compile glbx (from `glbx-ref`, inside glbx's devcontainer) and the glbx-ci binaries (from `glbx-ci-ref`) for both arches, cached by commit |
| `restore-inputs` | mirror the recorded inputs (source archives, tooling .debs) to the registry once |
| `setup` | evaluates the graph for every arch against the registry (`glbx graph --check-built`), writes the plan, sizes one worker matrix per runner type, and creates the run's session on the rendezvous service |
| `scheduler` | owns the run: assigns targets to workers as their dependencies complete, preferring workers whose local cache already holds the inputs; publishes the live view; writes the result |
| `workers-<type>` | one matrix per runner type of `.github/glbx-ci.json`; each worker takes assignments one at a time: `glbx build`, publish, reproducibility rebuild (`--check-reproducible`), then the alias publish that makes the target visible |
| `report` | turns the result into the run's status and step summary |

Adding or removing packages never touches the workflow: the graph is evaluated
at run time. Already-built targets are skipped by setup, and a failed target
blocks only its dependents — everything else still builds.

`.github/glbx-ci.json` configures the substrate: the arches, hard worker labels
(`labels`: the first matching key pattern wins; `debian-pkg-build:linux:*` needs
a `large` runner), and the runner types (`runners`: arch, label, `runs_on`, and
an optional `max` matrix size). Each runner type needs a matching
`workers-<id>` job in `build.yml`. Setup computes, per type, the maximum number of
targets *requiring* that type that could ever build concurrently (the graph's
widest antichain of them), P, and provisions ceil(sqrt(P)) workers, capped by
`max` and the GitHub matrix limit.
Unlabeled targets count towards the default (unlabeled) type of their arch;
labeled runners may still pick up unlabeled work while they wait, but are not
provisioned for it. A type with nothing to build is skipped.

The live view (graph, per-target state and logs) is served by the glbx-ci
frontend; the run summary links to it. Two repository variables point at the
services: `GLBX_CI_RDZV_URL` (rendezvous) and `GLBX_CI_UI_URL` (frontend). Jobs
authenticate with their GitHub OIDC identity, so no secret is configured here.

To re-run a build use **Re-run all jobs**; "Re-run failed jobs" is rejected (the
old run's coordinator is gone). Downstream jobs install the binaries onto `PATH`
(`.github/actions/glbx-bin`, `.github/actions/glbx-ci-bin`) and run glbx
directly on the host, needing only an unprivileged-user-namespace sysctl for
glbx's own sandbox.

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
opening PRs against another branch.

### Bot identities and permissions

`GITHUB_TOKEN` is read-only everywhere (`contents: read`, plus `packages:
write` / `packages: read` where the build pipeline touches the ghcr objstore).
Every other write is done by one of two GitHub Apps, each minted per job with
`actions/create-github-app-token`:

- **update App** (`GLBF_UPDATE_APP_ID` / `GLBF_UPDATE_APP_KEY`) — pushes
  staging branches, opens and comments on PRs, merges, deletes branches, and
  pushes canonical tags.
- **approval App** (`GL_APPROVAL_APP_ID` / `GL_APPROVAL_APP_KEY`) — only
  approves green, opted-in update PRs in `auto-merge.yml`, since the update App
  cannot approve its own PRs and approving with `GITHUB_TOKEN` is disabled.
