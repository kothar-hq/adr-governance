# PLT-0001: Shared ADR rules

**Date:** 2027-01-01
**Status:** Accepted
**Supersedes:** —
**Superseded by:** —

## Context

This repository holds ADR rules, and the check that enforces them, for any repository that wants to use them. A rule here has to work for repositories that differ in size, language and ADR format.

Repositories that each keep their own copy of a validator drift apart: the copies get different fixes, and some repositories check nothing. Three problems come up in practice:

- **`Proposed` goes stale.** Where planned work stays `Proposed` on `main` until it lands, nobody updates the status afterwards, so it no longer tells a reader anything.
- **Edits to accepted ADRs pass.** A validator that compares an ADR with `HEAD` can't see a committed edit in CI, because there the files are `HEAD`. Run locally, it also rejects a legitimate change from `Proposed` to `Accepted`.
- **Misnamed files are skipped.** A validator that only looks at files matching its name pattern never reports the ones that don't.

## Decision

### Formats

Two formats are supported, and each repository declares which one it uses.

- **Categorized:** `docs/adr/<category>/<PREFIX>-NNNN-kebab-title.md`, with `**Status:**` and `**Date:** YYYY-MM-DD` lines. Each repository lists its own categories and prefixes, because they depend on its subject.
- **Numbered:** `docs/adr/NNNN-kebab-title.md`, with `- Status:` and `- Date: YYYY-MM-DD` list items.

### Status

- The statuses are `Proposed`, `Accepted` and `Superseded`. The status line holds that one word and nothing else. There is no `Deprecated`: an ADR that no longer applies is superseded by the one that says so.
- `Proposed` is for a branch. A pull request into `main` fails while it contains a `Proposed` ADR, and so does `main`. No setting turns this off.
- `Accepted` means the decision is made. It doesn't mean the work is finished. Unfinished work is tracked in an issue or a plan.
- `Superseded` needs a `Superseded by` line that links the ADR replacing it.
- An ADR that is only partly replaced or changed stays `Accepted` and gets an `Amended by` line that links the newer ADR and may say which part changed.

### What may change

The check compares each ADR with the pull request's merge base.

- An ADR that is `Proposed` in the base can be edited, accepted or deleted.
- An ADR that is `Accepted` or `Superseded` in the base is frozen. Only its `Status`, `Superseded by` and `Amended by` lines may change, and it can't be deleted or renamed.
- The status may go from `Proposed` to `Accepted`, and from either to `Superseded`. It never goes back.

### Names and index

- Every Markdown file under `docs/adr/` must match the format's name pattern, except `README.md` and the folders a repository lists as ignored, such as `templates/` and `history/`. A misnamed file fails instead of being skipped.
- Numbers are unique within a category, or within the repository for the numbered format. Gaps are allowed, because a number can belong to an open pull request or to one that was closed.
- `docs/adr/README.md` lists every ADR once, with the status in the file, and links no ADR that doesn't exist.

## Alternatives Considered

### Support only the categorized format

- Pros: one format to check.
- Cons: a repository with numbered ADRs would have to rename files that its workflows, scripts and documents cite by number and path.
- Rejected because: the broken references cost more than a second pattern.

### Let each repository choose whether `Proposed` is allowed on `main`

- Pros: planned work can be recorded on `main` as planned.
- Cons: the status goes stale, and the same word means different things in different repositories.
- Rejected because: an issue or a plan tracks unfinished work better than an ADR's status.

### Allow free text after the status

- Pros: a repository that already does it can adopt the check without editing its ADRs.
- Cons: a check can't tell "Accepted, amended by 0008" from a typo.
- Rejected because: an `Amended by` line says the same and can be checked.

## Consequences

- A repository that adopts the check first corrects the statuses, names and index entries that break these rules, in the same pull request. Its own ADR instructions have to match them too.
- A change to these rules affects every repository that uses them, so it needs a new ADR here and a new release. Each repository takes it when it updates its pinned version.
- Decisions can no longer be amended in place. A change needs a new ADR, even a small one.
- Two pull requests can each add the same number and pass. The check on `main` after the second merge catches it.
- A relative link in a frozen ADR can't be repaired when its target moves.
