# PLT-0001: Shared ADR rules

**Date:** 2027-01-01
**Status:** Accepted
**Supersedes:** —
**Superseded by:** —

## Context

Six repositories keep ADRs: `repo-template`, `windows-runner-fleet` and `windows-runner-fleet-images` in `kothar-hq`, and `windows-nano-demos`, `windows-nano-baseimages` and `office-format-testing` in `zippy1981`. Three have a copy of one validator, and the copies have drifted. One has its own tests, and two check nothing but Markdown.

The rules differ too. The `kothar-hq` repositories and `office-format-testing` don't allow `Proposed` on `main`. The other two keep planned work `Proposed` until it lands, and nobody updates the status afterwards: on 2027-01-01 they had 24 `Proposed` ADRs on `main`, nearly all of them built.

The copied validators compare an ADR with `HEAD`. In CI the files are `HEAD`, so an edit to an accepted ADR is never caught, and locally a change from `Proposed` to `Accepted` is rejected.

## Decision

### Formats

Both formats stay, and each repository declares which one it uses.

- **Categorized:** `docs/adr/<category>/<PREFIX>-NNNN-kebab-title.md`, with `**Status:**` and `**Date:** YYYY-MM-DD` lines. Each repository lists its own categories and prefixes, because `office-format-testing` has `formats/` (`FMT`) and the others don't.
- **Numbered:** `docs/adr/NNNN-kebab-title.md`, with `- Status:` and `- Date: YYYY-MM-DD` list items.

### Status

- The statuses are `Proposed`, `Accepted` and `Superseded`. The status line holds that one word and nothing else. `Deprecated` is dropped: no ADR uses it.
- `Proposed` is for a branch. A pull request into `main` fails while it contains a `Proposed` ADR, and so does `main`. There is no opt-out.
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

### Move every repository to the categorized format

- Pros: one format to check.
- Cons: renames 40 ADRs that workflows, scripts and documents cite by number and path.
- Rejected because: the broken references cost more than a second pattern.

### Let each repository choose whether `Proposed` is allowed on `main`

- Pros: planned work can be recorded on `main` as planned.
- Cons: the status goes stale, as it did for the 24 ADRs above, and the same word means two things.
- Rejected because: an issue or a plan tracks unfinished work better than an ADR's status.

### Allow free text after the status

- Pros: no edits to the ADRs that do it today.
- Cons: a check can't tell "Accepted, amended by 0008" from a typo.
- Rejected because: an `Amended by` line says the same and can be checked.

## Consequences

- `windows-nano-demos` and `windows-nano-baseimages` correct their statuses in the pull request that adds the check, and change their `adr` agents, which describe the old meaning of `Proposed`.
- Decisions can no longer be amended in place. A change needs a new ADR, even a small one.
- Two pull requests can each add the same number and pass. The check on `main` after the second merge catches it.
- A relative link in a frozen ADR can't be repaired when its target moves.
