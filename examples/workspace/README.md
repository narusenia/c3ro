# workspace

A workspace (REQ-WS): one library and two programs that use it, with one `c3ro.lock` and one `.c3ro/` at the root.

```text
c3ro.json        "workspace": { "members": [...] }
libs/greeting    source-lib: tgreet, tshout
apps/hello       prints greeting::tgreet(name)
apps/shout       prints greeting::tshout(name)
```

```sh
c3ro build                  # every member, greeting first
c3ro test                   # the tests of every member
c3ro run -p hello -- Ada    # Hello, Ada!
c3ro run -p shout -- Ada    # HELLO, ADA!
cd apps/hello && c3ro run   # inside a member: only that member
```

The programs depend on the library through a path dependency (`c3ro add ../../libs/greeting`). Add another member with `c3ro new apps/<name>` here.
