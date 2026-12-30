# SQLCipher (vendored)

- **Version:** 4.22.0 (SQLite 3.55.0)
- **Source:** https://github.com/sqlcipher/sqlcipher/archive/refs/tags/v4.22.0.tar.gz
  (SHA-256 `da37fa00352b7f95fbea49edbe564bceb6279ba780fe011caf6c3bf4d9807089`)
- **Licence:** BSD 3-clause (`LICENSE.md`), shown in AmpX's About panel.
- **Used for:** reading and writing ratings in rekordbox's encrypted database.

`sqlite3.c` and `sqlite3.h` are the unmodified output of:

```bash
./configure --with-tempstore=yes CFLAGS="-DSQLITE_HAS_CODEC -DSQLITE_EXTRA_INIT=sqlcipher_extra_init -DSQLITE_EXTRA_SHUTDOWN=sqlcipher_extra_shutdown" LDFLAGS="-framework Security"
make sqlite3.c
```

`sqlcipher.c` is AmpX's: it sets the options and includes `sqlite3.c`, which is left out of the target's membership.
It is compiled with `-fno-modules`: with clang modules, SQLite cannot turn off `assert`, and does not compile.

It is built from source because AmpX is signed ad hoc: the release build's hardened runtime refuses to load the official
prebuilt framework ("different Team IDs"). SwiftData keeps using the system's SQLite.
