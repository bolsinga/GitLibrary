// This names a struct `entry`, as does the system's <search.h>, which is visible since Swift packages
// build C with modules.
#define entry git_indexer_entry
#include "../upstream/src/libgit2/indexer.c"
