#ifdef CRYPT_COMMONCRYPTO
# include "../upstream/deps/ntlmclient/crypt_commoncrypto.c"
#else
# include "../upstream/deps/ntlmclient/crypt_openssl.c"
#endif
