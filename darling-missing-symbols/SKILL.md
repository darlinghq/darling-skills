---
name: darling-missing-symbols
description: Get from a dyld "Symbol not found" in Darling to the right fix - reading the error, checking whether current master already has the symbol, finding which library owns it on macOS with a small public-API probe, choosing between implementing, moving and re-exporting it, and testing the result per architecture. Use when dyld stops a program in the guest because of a missing symbol, or when adding or moving an exported symbol.
---

# From a missing symbol to the right fix

A missing symbol has three possible fixes: implement it, move it to the library that should have it, or re-export it from another library. Adding a definition wherever the error message points is often the wrong one. This skill finds out which one applies.

It builds on **darling-guest-testing** (building and running guest programs). To list everything an application lacks, use **darling-app-compat-scan** first, then come here for each symbol. What is allowed, in particular about Apple binaries, is in `AGENTS.md` in the Darling repository.

## 1. Read the error
```
dyld: Symbol not found: _TickCount
  Referenced from: <the image that needs it>
  Expected in: <the library it was linked against>
```
- **Referenced from** is the program or library with the import. It may be a bundled framework and not the application itself.
- **Expected in** is the library the import is bound to. Mach-O imports name a library as well as a symbol, so the symbol has to be found through *that* library. A definition somewhere else in Darling does not help.
- The leading underscore belongs to the Mach-O name: C `TickCount` is `_TickCount`, and C `_LSCompareASNs` is `__LSCompareASNs`. Search for the right spelling, or you will conclude that an existing symbol is absent.

A function that is bound lazily is only looked up when it is first called. The program then starts normally and stops later, with `dyld: lazy symbol binding failed: Symbol not found: ...`.

dyld stops at the first missing symbol. To get all of them from one run, set `DARLING_DYLD_COLLECT_MISSING` to a guest path:
```
timeout -s KILL 120 darling shell env DARLING_DYLD_COLLECT_MISSING=/tmp/missing.tsv <program> </dev/null > out.txt 2>&1
```
Each line of the file has the referring image, the symbol, the expected library and whether the import is strong or weak, among other fields. Lines starting with `#` are comments. The program keeps running until it calls a missing function or reads missing data. This is for diagnosis only.

## 2. Is it still missing?
Your install may be older than master. Update your checkout and its submodules, then search all of it, not only the framework named in the error:
```
git grep --recurse-submodules -nw 'TickCount' -- '*.c' '*.m' '*.mm' '*.cc' '*.cpp' '*.h' '*.S' '*.s' '*.exp' '*.tbd' '*.swift'
```
- **Defined in the expected library:** your install is old. Update, rebuild that library and run again.
- **Defined in another library:** go on with step 3. Don't add a second copy.
- **No match:** this is not proof. darling-swift ships prebuilt dylibs, and some definitions come from macros or generated files, so check the symbols of the built library too (`llvm-nm -gU --arch=all <library>`). If it isn't there either, go on with step 3 to find where it belongs. Search the open and closed pull requests for the name too.
- **SwiftUI symbols (`$s7SwiftUI...`)** mostly come from `src/external/OpenSwiftUI`. Extensions that other frameworks add to SwiftUI types start the same way: those of `_QuickLook_SwiftUI` are in `overlays/` in `src/external/swift`. OpenSwiftUI's targets `OpenSwiftUICore` and `OpenSwiftUI` are compiled as one module named `SwiftUI`, so search both, and test a change in Darling's build and not only as a Swift package. `overlays/OpenSwiftUI/README.md` in `src/external/swift` describes the setup.

## 3. Which library has it on macOS?
Ask a real Mac through public API. A probe loads the library named in the error, looks the symbol up, and prints the image that the address belongs to:
```
#include <dlfcn.h>
#include <stdio.h>
int main(int argc, char **argv)     /* probe <library path> <C name> */
{
	Dl_info info;
	void *lib = argc == 3 ? dlopen(argv[1], RTLD_LAZY) : NULL;
	void *sym = lib ? dlsym(lib, argv[2]) : NULL;
	if (!lib) printf("not loaded\n");
	else if (!sym) printf("not found through this library\n");
	else if (dladdr(sym, &info)) printf("%s\n", info.dli_fname);
	return 0;
}
```
- `dlsym` takes the C name, without the Mach-O underscore. For an Objective-C class use `'OBJC_CLASS_$_<Name>'`, in single quotes because of the `$`. That works on 64-bit only; on i386 use `objc_getClass` and `class_getImageName`, which finds the class in any loaded image, so load only that library.
- `dlsym` on a handle also searches the libraries that the loaded one depends on, so a result alone does not prove that the library exports or re-exports the symbol. Confirm it by linking a small program against only that library, with autolinking off (`-fno-autolink`), and checking that it links.
- Record the macOS version and architecture. Where you can, ask an old macOS as well as a current one, because symbols move between versions.
- If you have no Mac, use the public headers and documentation, and say in the pull request that the location was not checked.

## 4. Choose the fix

| On macOS | In Darling | Fix |
|---|---|---|
| The expected library defines it | Not defined | Implement it there |
| The expected library defines it | Defined in another library | Move it to the expected library. If the other one has it on macOS too, re-export it there |
| A lower library defines it, and the expected one re-exports that library | Defined in a higher or unrelated library | Move it to the library that has it on macOS |
| A lower library defines it, and the expected one re-exports that library | Not defined | Implement it in the lower library, and add the re-export if Darling lacks it |
| The expected library re-exports the other library | Defined there, no re-export | Re-export the whole library: `reexport(<this target> <other target> <path of the built library>)`, from `cmake/use_ld64.cmake` |
| The expected library re-exports only some symbols of the other one | Defined there, no re-export | Re-export those symbols: `-Wl,-reexported_symbols_list,<file>` |
| Not there either | | Not a gap in Darling. Check the program's minimum and maximum macOS version, and look at the error again |

- **Objective-C classes have different symbols on i386.** The class is `_OBJC_CLASS_$_Name` (and `_OBJC_METACLASS_$_Name`) on x86_64 and arm64, and `.objc_class_name_Name` on i386. ld64 fails on a listed symbol that a slice lacks, so a re-export list for a class needs one file per kind of slice, passed with `-Xarch_<arch>`. See `src/frameworks/CoreServices/src/LaunchServices/CMakeLists.txt`.
- **Check the layering** (AGENTS.md section 2). A re-export or a move must not make a lower library depend on a higher one.
- **Implementing it** follows AGENTS.md. A definition that only makes the program load moves the failure somewhere less visible, so say in the pull request what it does and doesn't do.

## 5. Test it
- Link the test against **only** the library named in the error, and add `-fno-autolink`, so that the import has to be found the same way as in the failing program. With other frameworks on the command line, the test can bind to the wrong one and pass for the wrong reason.
- Don't use `-undefined dynamic_lookup`: the symbol is then found in any loaded library.
- `guest-cc.sh` links against the installed Darling, so before the change the test may fail to link instead of failing to load. Either one is a valid "before". Build the test against the fixed library and run it on the unfixed install to see the load failure itself.
- Call the symbol and check its result. For a function whose location matters, check it with `dladdr` too.
- Run it on every architecture the library is built for, i386 included.

## Worked example: `TickCount`
[darling#3305](https://github.com/darlinghq/darling/pull/3305). A program linked against ApplicationServices, not Carbon, failed with `Symbol not found: _TickCount`, expected in ApplicationServices.

1. **Is it missing?** No. Darling had `TickCount` in HIToolbox, which is part of Carbon. ApplicationServices re-exports CoreServices but not Carbon, so the program could not find it.
2. **Where is it on macOS?** A `dlopen`/`dlsym`/`dladdr` probe on macOS 26.7.3 and 10.14.4 placed it in CarbonCore, inside CoreServices. The probe went through all 939 symbols that Darling's Carbon subframeworks export and found no other one that was misplaced.
3. **Fix:** the function moved to CarbonCore. HIToolbox, the higher layer, now calls it through CoreServices. A second definition in ApplicationServices would have made the program load, and left the layering wrong.
4. **Test:** one source, linked once with only ApplicationServices and once with only CoreServices, on x86_64 and i386. All four programs aborted with `Symbol not found` before the change. After it they pass, and `dladdr` reports CarbonCore.

For a re-export of selected symbols, see `NSUserActivity` in [darling#3025](https://github.com/darlinghq/darling/pull/3025): the first version had one symbol list for all slices, and the universal link failed on i386 because of the different class symbol.
