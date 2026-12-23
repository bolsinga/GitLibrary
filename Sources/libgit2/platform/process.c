#include "git2_features.h"

// Only running `ssh` uses this, and it does not build for tvOS.
#ifdef GIT_SSH_EXEC
# include "../upstream/src/util/unix/process.c"
#endif
