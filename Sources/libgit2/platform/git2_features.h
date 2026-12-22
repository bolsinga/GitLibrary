// What CMake would find out about the platform, for libgit2's own build. The names are those of
// upstream/src/util/git2_features.h.in, which is where to look when updating libgit2.

#ifndef INCLUDE_features_h__
#define INCLUDE_features_h__

#ifdef __APPLE__
# include <TargetConditionals.h>
#endif

#define GIT_THREADS 1

#if defined(__LP64__) && __LP64__
# define GIT_ARCH_64 1
#else
# define GIT_ARCH_32 1
#endif

#define GIT_USE_NSEC 1
#define GIT_USE_FUTIMENS 1
#define GIT_IO_POLL 1
#define GIT_IO_SELECT 1
#define GIT_RAND_GETLOADAVG 1

#define GIT_HTTPS 1
#define GIT_HTTPPARSER_BUILTIN 1
#define GIT_COMPRESSION_ZLIB 1
#define GIT_NTLM 1

#ifdef __APPLE__
# define GIT_USE_ICONV 1
# define GIT_USE_STAT_MTIMESPEC 1
# define GIT_QSORT_BSD
# define GIT_SECURE_TRANSPORT 1
# define GIT_SHA1_COMMON_CRYPTO 1
# define GIT_SHA256_COMMON_CRYPTO 1
#else
# define GIT_USE_STAT_MTIM 1
# define GIT_QSORT_GNU
# define GIT_RAND_GETENTROPY 1
// This loads OpenSSL when it is needed, so it is not needed to build.
# define GIT_OPENSSL 1
# define GIT_OPENSSL_DYNAMIC 1
# define GIT_SHA1_COLLISIONDETECT 1
# define GIT_SHA256_BUILTIN 1
#endif

// Of these, only macOS has regcomp_l, which upstream prefers since it does not depend on the locale.
#if defined(__APPLE__) && TARGET_OS_OSX
# define GIT_REGEX_REGCOMP_L
#else
# define GIT_REGEX_REGCOMP
#endif

// This runs `ssh`, and only these can run other programs.
#if !defined(__APPLE__) || TARGET_OS_OSX || TARGET_OS_MACCATALYST
# define GIT_SSH 1
# define GIT_SSH_EXEC 1
#endif

#endif
