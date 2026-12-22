#include "git2_features.h"

#ifdef GIT_SHA1_COLLISIONDETECT
# define SHA1DC_NO_STANDARD_INCLUDES 1
# define SHA1DC_CUSTOM_INCLUDE_SHA1_C "git2_util.h"
# define SHA1DC_CUSTOM_INCLUDE_UBC_CHECK_C "git2_util.h"
# include "../upstream/src/util/hash/sha1dc/ubc_check.c"
#endif
