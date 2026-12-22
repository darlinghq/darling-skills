---
name: darling-ci-triage
description: Find out why a CI run in a darlinghq repository is red and whether your change caused it - getting the first real error out of a very long log, comparing with master for the same workflow, telling cancelled from failed, failures hidden behind an earlier build error, and submodule CI that fails because another submodule's pin is behind. Use when a check on a Darling pull request or on master is red, before changing anything to fix it.
---

# Triaging a red CI run

The first question is whether your change caused the failure. Master is sometimes red itself, and the submodule repositories build against master of the main repository, so a red check is not proof either way.

## 1. Find the first real error
```
gh run view <run id> -R darlinghq/<repo> --json jobs \
   -q '.jobs[] | select(.conclusion=="failure") | "\(.name): \([.steps[] | select(.conclusion=="failure") | .name])"'
gh run view <run id> -R darlinghq/<repo> --log-failed > ci.log
grep -nE ':[0-9]+: (fatal )?error: |CMake Error|Undefined symbols|ld: [0-9]+ duplicate|ld: .*not found|\*\*\* No rule|\*\*\*Failed|tests FAILED|has timed out' ci.log | head -40
```
- **Save the log to a file.** The log of a package build has hundreds of thousands of lines, and the end of it only repeats that `make` or `dpkg-buildpackage` failed.
- **Don't grep for `error:` alone.** Warnings quote source lines, and `error:` is part of many Objective-C selectors. The line number in front (`:[0-9]+: error: `) picks out the compiler's own errors.
- **If nothing matches,** search for `##\[error\]` and `\*\*\* \[`, which mark the failed step and the failed make target.
- The build is parallel, so other output is mixed in after the first error. Read around the first match, not the last.
- For `Undefined symbols`, note the architecture. A failure on i386 only is common.

## 2. Is master red in the same way?
Compare with the same workflow on master:
```
gh run list -R darlinghq/darling -w <workflow file> -b master -L 10 --json databaseId,conclusion,headSha,createdAt,event
```
- **Name the workflow with `-w`.** Several workflows run only when certain paths change (`webkit.yaml` and `swiftui.yaml`, for example), so their last run on master can be days old and does not show up in a general list.
- **`cancelled` on master is not a failure.** The `concurrency` group of these workflows allows one waiting run per branch. When several pushes land close together, the waiting run is replaced by the newer one and shows as cancelled. Look at the next completed run.
- **A job can fail only because others were skipped.** Look at the whole list of jobs, not only at the red one. In "Darling subrepo CI", the build jobs are skipped whenever the `approval` job is, which is always the case on master and for pull requests from forks. The package job then fails with `not built and not in the store`. That says nothing about your change, and [darling#3662](https://github.com/darlinghq/darling/pull/3662) is meant to fix it (as of December 2026).
- **Compare the error, not the color.** Master and your branch can be red for different reasons. Run step 1 on the master run too.
- **Check which master your run was built on.** A pull request run uses a merge of your branch into master at the time the run was created. Master may have been broken or fixed since.

| Master, same workflow | Your run | Conclusion |
|---|---|---|
| green | red | Probably yours. Check first whether master moved in between |
| red, same error | red | Not yours. Go to step 5 |
| red, different error | red | Look at yours: master's failure may hide it, or the other way round (step 3) |
| no recent run | red | Look at what changed since the last run, in master as well as in your branch |

## 3. One failure can hide another
The package build runs the tests only after everything has compiled. While master doesn't compile, nobody sees a test failure that landed in the meantime, and the first pull request that fixes the build gets a red check for it.

If your change fixes a build error and a test now fails, find out when the test last ran on master and what was merged since, before you suspect your change.

## 4. Submodule repositories
The "Darling CI (Submodule)" check checks out master of `darlinghq/darling`, with every submodule at the commit that master pins, replaces **one** submodule with the commit under test, and builds the packages. So it can fail for reasons outside your repository:
- **Master is broken:** compare as in step 2, with the runs of `actions.yaml` in `darlinghq/darling`.
- **A change that spans two submodules:** your branch uses something from another submodule, whose change is merged but whose pin in the main repository has not moved yet. The build uses the old version. Compare the time of your run with the last time the pin moved:
  ```
  gh api 'repos/darlinghq/darling/commits?path=src/external/<other submodule>&per_page=3' -q '.[] | "\(.commit.committer.date) \(.commit.message | split("\n")[0])"'
  ```
  Say so in the pull request, with a link to the other one. Normally the maintainer's "Update submodules" action moves the pin. After that, re-run the job, or close and reopen the pull request if you can't: the new run checks out current master of the main repository.

**No checks is not a pass.** Most submodule repositories have no CI, darlingserver and darling-swift among them, and a workflow that exists may not have run for a long time. See what ran for your commit, and when the workflow last ran:
```
gh pr checks <N> -R darlinghq/<repo>
gh run list -R darlinghq/<repo> -L 5
```
Without checks, the first command prints `no checks reported` and exits with 1. In the second one, read the workflow name: only "Darling CI (Submodule)" builds Darling.

If nothing ran, build and test the change in a Darling tree yourself, and say in the pull request what you ran. darlingserver also has host tests that need no Darling build: `tests/run-host.sh <test>`.

A submodule run takes hours. A cancelled second run on the same commit does not undo an earlier result, but that result only holds for the master it was built on. If master has changed since in something your change depends on, run it again. Link the earlier run in the pull request.

## 5. Before you fix something that isn't yours
- Search the open and the recently merged pull requests for the file or the error text. Someone may already have the fix.
- If nobody has, send it as its own pull request, with a link to the failing run. Don't put it into an unrelated one.
- Never weaken or skip the failing test to get a green check (AGENTS.md section 8).
- In your own pull request, say which check is red on master as well and link the master run. Report a failure as unrelated only after you have compared the errors.

## Worked examples
- **A hidden test failure.** Run [50186238094](https://github.com/darlinghq/darling/actions/runs/50186238094) belonged to a pull request that fixed a compile error in `WebView.m`. The build now got through, and `cfm_callbacks_fresh` failed, 1 test of 237. The pull request had nothing to do with it: an earlier commit had declared a new Accelerate function without regenerating a table, and master had not reached its tests since. The fix was one line in a pull request of its own, [darling#4282](https://github.com/darlinghq/darling/pull/4282).
- **A pin that was behind.** Run [50534611243](https://github.com/darlinghq/darling-xnu/actions/runs/50534611243) on darling-xnu, for a push to its `main`, failed with `Undefined symbols for architecture i386: "_dserver_rpc_iosurface_create_port"`. The function came with [darlingserver#260](https://github.com/darlinghq/darlingserver/pull/260), merged seconds before the run started, while the darlingserver pin in the main repository had last moved 47 minutes earlier.
- **The same fix twice.** [darling#4436](https://github.com/darlinghq/darling/pull/4436) fixed a test that did not compile on aarch64, and was closed as a duplicate of [darling#4434](https://github.com/darlinghq/darling/pull/4434), which made the same change. A search for the test's file name would have found it.
