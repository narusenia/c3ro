# broken

A project that does not compile, to show c3ro's error output.

```sh
c3ro build             # ERROR badge, file:line:col, source excerpt with carets
NO_COLOR=1 c3ro build  # the same without colors
c3ro -v build          # also the c3c command line and its raw output
c3ro --strict build    # c3ro.json asks for c3c 0.8.5: a warning becomes an error
```

Fix it by changing `io::println` to `io::printfn`.
