---
name: darling-submodule-changes
description: Change code that lives in one of Darling's submodules, such as cocotron, darlingserver or xnu - finding the repository and the right base, building and testing the change inside the main Darling tree, splitting work that needs changes in several repositories so that master always builds, adding CMake targets, and what happens to the submodule pin. Use when a fix belongs under src/external, or when a change needs both a submodule and the main repository.
---

# Changing a submodule

Most of `src/external` in the Darling repository consists of submodules, each with its own repository and its own pull requests. The main repository pins a commit of each. Most of them use the CMake functions and variables of the main repository, so a change is built and tested in a full Darling tree.

Building, installing and running tests is in **darling-guest-testing**.

## 1. Find the repository and the base
```
git config -f .gitmodules --get-regexp '\.(path|url|branch)$' | grep 'src/external/<name>\.'
git -C src/external/<name> remote -v
gh repo view darlinghq/<repo> --json defaultBranchRef -q .defaultBranchRef.name
```
- **The base** is the branch that `.gitmodules` names, or the default branch if it names none. The default branch is `master` in some repositories and `main` in others.
- The pin in the main repository can be behind that branch. Fetch, and look for your change there first. It may already be merged and only wait for the pin to move.
- Make your branch from the base, not from the pin.
- Look at the submodule's open pull requests as well as those of the main repository.

## 2. Build and test it in the main tree
- Work in the checkout under `src/external/<name>`.
- **Build the target through CMake.** Don't repeat a compile or link command from an earlier build by hand to save time: that tests your source, but not your change to `CMakeLists.txt`.
- **Run the submodule's own host tests as well.** xnu has `darling/tests/run-*.sh`, which CI doesn't run. darlingserver has `tests/run-host.sh <test>` and `tests/run-*.sh`. Its repository has no CI, and the main repository's CI runs most of these tests only after the pin has moved. None of them needs a Darling build, but some only run on one architecture. Say in the pull request which ones you ran.
- **Review generated files before you commit them.** They may have been edited by hand since. In xnu, `darling/scripts/generate_bsd_syscalls.sh` rewrites everything in `gen/bsdsyscalls`. That undoes Darling's changes to stubs such as `___fork.S` and `___vfork.S`, and puts the paths of your machine into `stubs.list`. Keep only the system calls that you meant to change.
- If the base is ahead of the pin, the main tree may lack something the newer code needs from another submodule. Then update that one locally too, and mention it in the pull request.
- Before you commit in the main repository, check `git status` there. It shows the submodule as modified, and that must not go into your commit.

## 3. When two repositories have to change
Someone will build each of your pull requests without the other one. Decide which can be merged first without breaking master:

1. **The side that provides something goes first:** the CMake variable, the function, the new RPC call. It must build on its own, with nothing using it yet.
2. **The side that uses it goes second,** after the first is merged. If the first one is in a submodule, its pin has to move too.
3. **Link each pull request to the other,** and write in the second one what it waits for.

- **An undefined CMake variable is empty, not an error.** A `foreach` over a list that the main repository doesn't define yet runs zero times, and the configure step reports nothing. After configuring, check in the generated commands that your setting arrived.
- **Where a submodule repository has CI,** it builds master of the main repository with only that submodule replaced. A change that needs another one is red there until the other is merged and, for a submodule, its pin has moved. Say so in the pull request. A new darlingserver call that xnu uses, for example, shows as undefined `_dserver_rpc_...` symbols in [the CI run of darling-xnu#394](https://github.com/darlinghq/darling-xnu/actions/runs/50797426228), which needed [darlingserver#269](https://github.com/darlinghq/darlingserver/pull/269).

## 4. New CMake targets
- Build every slice that the library has. `add_darling_library` and `make_fat` in `cmake/` handle them.
- **A shared library with only assembly sources needs `LINKER_LANGUAGE`:** without it CMake has no link rule for the target. Set it with `set_target_properties(<target> PROPERTIES LINKER_LANGUAGE C)`.
- Install it, and check that the file is in the installed tree and not only in the build directory.

## 5. The pin
A fix that is merged in a submodule is not in Darling until the pin has moved past it. Check that before you report an issue as fixed. After `git fetch origin`, `git ls-tree origin/master src/external/<name>` prints the pinned commit. Then run `gh api repos/darlinghq/<repo>/compare/<pin>...<fix> -q .status`, where `<fix>` is the commit on the submodule's branch, not the head of the pull request. `behind` or `identical` means that the pin contains the fix, `ahead` or `diverged` that it doesn't.

Don't change the pin in a pull request to the main repository. The maintainer's "Update submodules" action moves the pins after the submodule changes are merged, to the branch that `.gitmodules` names, or the default branch if it names none. If your change in the main repository needs a newer pin, say so, and wait until it has moved. Exceptions are a submodule that the action skips and a pin that breaks master. Then move only that pin, to a commit already merged in the submodule's repository, and explain why ([darling#4362](https://github.com/darlinghq/darling/pull/4362)).

## Worked examples
- **The using side was merged first.** [darling-security#17](https://github.com/darlinghq/darling-security/pull/17) applied an export list in a loop over a list of architectures that the main repository was going to define. The main repository's side was never opened, so the list was applied to no slice and the build failed to link. It was reverted within the hour ([darling-security#18](https://github.com/darlinghq/darling-security/pull/18)), and the maintainer asked for the change in the main repository to come first.
- **A target that was never built.** [darling-libffi#5](https://github.com/darlinghq/darling-libffi/pull/5) added a library with one assembly source. The library was tested by repeating the compile and link commands of another target, and it worked. The CMake target itself didn't: it had no linker language. That was fixed on top before the merge ([darling-libffi#6](https://github.com/darlinghq/darling-libffi/pull/6)).
