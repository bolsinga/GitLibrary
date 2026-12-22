Swift Library that wraps git in a concurrency aware API. It uses either Foundation's Process or Swift's Subprocess to run git, or [libgit2](https://libgit2.org) to work in process, without git installed.

libgit2 is a submodule, so clone this with `--recurse-submodules`, or run `git submodule update --init` in a clone. A package that depends on this one does not need to do anything. To update libgit2, check out its new tag in `Sources/libgit2/upstream`, and compare `Sources/libgit2/platform/git2_features.h` with its `src/util/git2_features.h.in`.
