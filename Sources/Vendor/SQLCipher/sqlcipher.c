/* The one compiled file: SQLCipher's options for AmpX, then its amalgamation. See VENDOR.md. */
#define SQLITE_HAS_CODEC 1
#define SQLCIPHER_CRYPTO_CC 1
#define SQLITE_TEMP_STORE 2
#define SQLITE_THREADSAFE 1
#define SQLITE_EXTRA_INIT sqlcipher_extra_init
#define SQLITE_EXTRA_SHUTDOWN sqlcipher_extra_shutdown
#define SQLCIPHER_OMIT_LOG 1
/* Hidden, so nothing that expects the system's SQLite can bind to these. */
#define SQLITE_API __attribute__((visibility("hidden")))

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Weverything"
#include "sqlite3.c"
#pragma clang diagnostic pop
