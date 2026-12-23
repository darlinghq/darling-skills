---
name: darling-macos-probe
description: Find out what macOS really does, by calling its API from a small program on a real Mac, and turn the result into a Darling test, a QUIRK comment and a Provenance note. Covers choosing the cases, writing a probe that is also the test, comparing macOS versions, and what to do without a Mac. Use when documentation is silent or ambiguous about a return value, an error code, an initial value or an order of calls, or when a pull request has to show that its behavior matches macOS.
---

# Probing macOS behavior

A probe calls an API from the outside and records what comes back. It is the usual evidence for behavior that isn't documented. `AGENTS.md` in the Darling repository says what counts as evidence (section 3) and what is off limits (sections 5 and 7), and wins over this file. In short: call the API and look at the results. Never disassemble Apple's code.

Building and running programs in Darling is in **darling-guest-testing**, which also describes how to probe an old Mac that has no compiler, with Python and `ctypes`.

## 1. Write down the question
- Read the public documentation and headers first. Probe only what they leave open, or what you have a reason to doubt.
- Turn the question into inputs and expected outputs: "what does X return for a directory that isn't a bundle?" can be probed, "how does X work?" can't.
- List the edge cases now: NULL and empty arguments, zero and maximum sizes, a wrong format, calling it twice, calling it in the wrong state.
- The documentation often leaves questions like these open. The maintainer settled each of them on a Mac before merging the pull request:
  - When a preference is left at "default", does the property that reports the value in effect return "default", or what it resolves to? ([darling-cocotron#2149](https://github.com/darlinghq/darling-cocotron/pull/2149))
  - Does attaching an object to a second owner detach it from the first? (the same pull request)
  - Does one invalid item fail only itself or the whole batch, and are the completion handlers still called? ([darling#4897](https://github.com/darlinghq/darling/pull/4897))
  - What does a completion handler get when there was nothing to do? ([darling#4898](https://github.com/darlinghq/darling/pull/4898))
  - If the API takes a seed, which exact values follow from it, even when the documentation names the algorithm? ([darling#4899](https://github.com/darlinghq/darling/pull/4899))

## 2. Make the probe the test
Write one source file that runs on macOS and in Darling. On the Mac it finds the answers, and afterwards it is the regression test.
- **Print the observed value next to the expected one,** so that a failed check on the Mac shows you the right answer.
- **Change one thing at a time.** Build the input by hand where you can, instead of only using what the system happens to have.
- **Use several different inputs before you call a value fixed.** A 0 or -1 that comes back for one object can belong to that object. In [darling#4720](https://github.com/darlinghq/darling/pull/4720#issuecomment-7961334173) three encoded fields were set to constants after probing one location. The maintainer asked to keep writing the real values unless several locations show the same constant.
- **Check what a call must not do:** put known bytes behind an output buffer and check that they're unchanged. This also shows the real size of an output parameter.
- **Record initial values.** Create a new object and read its properties before setting anything.
- **Don't trust a check that something is absent** until a similar check for something present has passed in the same program.
- **A function without a public declaration:** find it with `dlsym`. Its argument types are part of the question, so begin with a buffer that is larger than you expect to need.
- For a method, `respondsToSelector:` and `method_getTypeEncoding` tell you whether it exists and what types it takes.
- **Probe private symbols and methods only when an application is known to use them.** Don't list the private symbols or methods of Apple's frameworks to find things to add, and don't read a function's code or step through it in a debugger. In the pull request, say that applications import it, so that the maintainer can decide whether it belongs in Darling (AGENTS.md section 7, **darling-contrib-prs**).

## 3. Run it on the Mac
- Run `sw_vers` and `uname -m` first, and keep the output with the results.
- Use a temporary directory per probe and remove it afterwards. Leave settings and user data alone, and play no sound.
- Keep user names, host names and serial numbers out of the results.
- Run it on an old macOS as well as on a current one if you can. If they differ, note both and follow the widest behavior, usually that of the oldest version (see **darling-contrib-prs**).

**Without a Mac:** write the probe anyway, and put it in the pull request with the list of values it should settle. Say clearly which behavior is not checked. A maintainer or another contributor can run it.

The maintainer also accepts the result of running Apple's own library in a Darling guest as evidence ([darling#4756](https://github.com/darlinghq/darling/pull/4756#issuecomment-7969723668)). Say that it was done this way, and on which architecture, and don't assume that the others match: there, a later check on an x86_64 Mac changed a few behaviors that had been based on an arm64 guest, and at least one, the handling of NaN pixels, differs between the architectures ([darling#4857](https://github.com/darlinghq/darling/pull/4857)).

## 4. Turn the result into a change
1. **If the test fails on the Mac,** find out why. Correct the expectation only when the Mac's answer shows that it was wrong. Change Darling after the test passes there.
2. **Look for a rule that explains all results,** and test the rule on inputs you haven't used yet. A table of special cases usually means that something was missed.
3. **Run the test in Darling** before and after the change, on x86_64 and i386.
4. **Behavior that isn't documented** gets a `QUIRK:` comment as in AGENTS.md section 3: what was observed, the macOS versions, the evidence tier and the name of the test. Put one at each place where the code follows such behavior. A comment at the top of the file that only names your probe isn't enough, because nobody else can look the probe up.
5. **In the Provenance note,** say what was called, on which macOS versions and architectures, and what you didn't check.

If the results contradict the documentation, say so in the pull request instead of choosing one silently.

## Worked example: `UCKeyboardLayoutStringMax`
Applications import this function, and no public header declares it.

- **The guess.** [darling#3546](https://github.com/darlinghq/darling/pull/3546) returned the `maxOutputStringLength` value that the keyboard layout declares, through a 32-bit output parameter. A probe on macOS 26.7.3 showed both parts to be wrong: the ABC layout declares 2 and the answer is 4, and on x86_64 the function writes 64 bits, over whatever is next to a 32-bit variable.
- **The probe.** For [darling#3580](https://github.com/darlinghq/darling/pull/3580) the function was found with `dlsym` and called with the data of all 251 installed layouts, and with layouts built by hand that change one table at a time.
- **The rule.** The largest of 2, the declared value plus one, and the longest sequence of each keyboard type, doubled in some cases. It predicts the result for all 251 layouts.
- **The test.** `tests/src/uckeyboardlayoutstringmax.c` has 37 cases, with the error cases and a check that nothing is written past the output parameter. The same source passes on macOS 26.7.3, and in Darling on x86_64 and i386.
- **The comment.** The rule is in a `QUIRK:` comment at the function, with a table of the evidence.
