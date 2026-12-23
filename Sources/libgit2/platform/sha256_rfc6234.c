#include "git2_features.h"

#ifdef GIT_SHA256_BUILTIN
# include "../upstream/src/util/hash/rfc6234/sha224-256.c"
#endif
