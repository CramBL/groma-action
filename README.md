# groma-action

GitHub Action to install and run [groma](https://github.com/CramBL/groma) for AST-aware pull request summaries and smart labels in Rust, Python, TypeScript and JavaScript repositories.

- **Fast direct download**: fetches the prebuilt release archive directly from GitHub Releases for Linux (`x86_64`, `aarch64`), macOS (`aarch64`, `x86_64`), and Windows (`x86_64`), caches it in the runner tool cache, and verifies `SHA256SUMS` (with optional `gh attestation verify`).
- **All-in-one or setup-only**: run `groma run`, fork-safe two-phase `analyze` + `publish`, `validate-config`, or just `setup` to put `groma` on `PATH`.

## Usage

### Single-workflow (`run`)

For repositories that only receive pull requests from branches in the same repository (not forks):

```yaml
name: groma

on:
  pull_request:
    types: [opened, synchronize, reopened, edited, stacked]

permissions: {}

concurrency:
  group: groma-${{ github.event.pull_request.number }}
  cancel-in-progress: true

jobs:
  run:
    name: Label and summarize pull request
    if: github.event.pull_request.head.repo.full_name == github.repository
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: read
      issues: write
      pull-requests: write
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          ref: ${{ github.event.pull_request.head.sha }}
          fetch-depth: 0
          persist-credentials: false

      - uses: CramBL/groma-action@v1
        with:
          version: "0.7.0"
```

### Fork-safe two-workflow (`analyze` + `publish`)

For repositories that accept pull requests from forks:

**`.github/workflows/groma-analyze.yml`** (read-only):

```yaml
name: groma analyze

on:
  pull_request:
    types: [opened, synchronize, reopened, edited, stacked]

permissions: {}

concurrency:
  group: groma-analyze-${{ github.event.pull_request.number }}
  cancel-in-progress: true

jobs:
  analyze:
    name: Analyze pull request
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          ref: ${{ github.event.pull_request.head.sha }}
          fetch-depth: 0
          persist-credentials: false

      - uses: CramBL/groma-action@v1
        with:
          command: analyze
          version: "0.7.0"
```

**`.github/workflows/groma-publish.yml`** (runs on default branch with write access):

```yaml
name: groma publish

on:
  workflow_run: # zizmor: ignore[dangerous-triggers]
    workflows: [groma analyze]
    types: [completed]

permissions: {}

concurrency:
  group: groma-publish-${{ github.event.workflow_run.head_repository.full_name }}-${{ github.event.workflow_run.head_branch }}
  cancel-in-progress: true

jobs:
  publish:
    name: Publish labels and summary comment
    if: >-
      github.event.workflow_run.event == 'pull_request' &&
      github.event.workflow_run.conclusion == 'success'
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      actions: read
      contents: read
      issues: write
      pull-requests: write
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
          sparse-checkout: |
            .groma.toml
            .github/groma.toml
          sparse-checkout-cone-mode: false

      - uses: CramBL/groma-action@v1
        with:
          command: publish
          version: "0.7.0"
```

### Setup only (`setup`)

Install `groma` onto `PATH` without running a subcommand:

```yaml
- uses: CramBL/groma-action@v1
  with:
    command: setup
    version: "0.7.0"
```

## Inputs

| Input                | Default                  | Description                                                                           |
| -------------------- | ------------------------ | ------------------------------------------------------------------------------------- |
| `command`            | `run`                    | `run`, `analyze`, `publish`, `validate-config`, or `setup`.                           |
| `version`            | `latest`                 | Release version (`0.7.0`, `v0.7.0`, or `latest`).                                     |
| `token`              | `${{ github.token }}`    | GitHub token for release API lookups, artifact downloads, and `run`/`publish`.        |
| `config`             | `""`                     | Path to config file (defaults to `.github/groma.toml` or `.groma.toml`).              |
| `dry-run`            | `"false"`                | Print planned changes without applying them (`run`, `publish`).                       |
| `format`             | `pretty`                 | Output format (`pretty` or `json`) for `run` and `publish`.                           |
| `color`              | `auto`                   | Terminal color output (`auto`, `always`, `never`).                                    |
| `log-format`         | `pretty`                 | Diagnostic log format (`pretty` or `json`).                                           |
| `artifact-name`      | `groma-analysis`         | Artifact name for `analyze` upload and `publish` download.                            |
| `artifact-path`      | `""`                     | Override analysis JSON path; in `publish`, skips automatic artifact download.         |
| `upload-artifact`    | `"true"`                 | Automatically upload the analysis artifact in `analyze`.                              |
| `download-artifact`  | `"true"`                 | Automatically download the analysis artifact in `publish` when `artifact-path` empty. |
| `review-number`      | PR number from event     | Pull request number override.                                                         |
| `base-ref`           | PR base ref from event   | Base revision override for `analyze`.                                                 |
| `head-sha`           | Event head SHA           | Head commit for `analyze`, or `--expected-head` for `publish`.                        |
| `workflow-run-id`    | `workflow_run.id`        | Workflow run ID to download the artifact from in `publish`.                           |
| `verify-attestation` | `"false"`                | Also verify GitHub artifact attestation via `gh attestation verify`.                  |

## Outputs

| Output          | Description                                               |
| --------------- | --------------------------------------------------------- |
| `version`       | Resolved `groma` version that was installed.              |
| `binary-path`   | Path to the installed `groma` executable.                 |
| `artifact-path` | Path to the analysis JSON file (set in `analyze` mode).   |

## License

Licensed under either of [MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE), at your option.
