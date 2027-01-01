# adr-governance

One shared check for Architecture Decision Records (ADRs), that any repository can use. It keeps accepted ADRs from being rewritten, keeps `Proposed` ones off the main branch, and keeps the index complete. The rules, and the reasons for them, are in [PLT-0001](docs/adr/platform/PLT-0001-shared-adr-rules.md).

## Use it in a workflow

Add `.github/workflows/adr-governance.yml`. Replace `<commit>` and `<version>` with a [release](https://github.com/kothar-hq/adr-governance/releases) and its commit SHA. Dependabot then keeps them current.

```yaml
name: ADR governance

on:
  pull_request:
    # edited: a stacked pull request gets the rules for main when its base changes to main
    types: [opened, synchronize, reopened, edited]
  push:
    branches: [main]

permissions:
  contents: read

jobs:
  adr:
    runs-on: ubuntu-latest
    timeout-minutes: 5
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          fetch-depth: 0
          persist-credentials: false
      - uses: kothar-hq/adr-governance@<commit> # <version>
        with:
          format: categorized
          categories: |
            operational=OP
            platform=PLT
```

- **Don't add a `paths` filter.** The action validates only when `docs/adr` or this workflow file changed, and passes at once otherwise. With a filter, a required check would stay pending and block the merge.
- **`fetch-depth: 0` is needed**, because the action compares the ADRs with the pull request's base.

| Input | Default | What it is |
| --- | --- | --- |
| `format` | none, required | `categorized` for `docs/adr/<category>/<PREFIX>-NNNN-title.md`, or `numbered` for `docs/adr/NNNN-title.md` |
| `categories` | operational=OP, business=BIZ, product=PRD, security=SEC, platform=PLT, data-governance=DAT | The `categorized` format's folders and prefixes |
| `ignored-folders` | `templates` | Folders under `docs/adr` that hold no ADRs |

## Use it before a commit

With [pre-commit](https://pre-commit.com) and PowerShell 7.4 or later, give the hook the same settings as the workflow:

```yaml
- repo: https://github.com/kothar-hq/adr-governance
  rev: <version>
  hooks:
    - id: adr-governance
      args: [-Format, categorized, -Category, 'operational=OP,platform=PLT']
```

A `Proposed` ADR passes on a branch and fails in the pull request into `main`. To see locally what that pull request will say, run `scripts/Test-Adr.ps1` from a clone of this repository with `-RepositoryRoot <your repository> -TargetBranch main` and the same settings.

## Work on it

Tests need [Pester](https://pester.dev) 5 and git: `Invoke-Pester -Path ./tests`.
