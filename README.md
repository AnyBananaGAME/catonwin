# cat.exe

The fastest, smallest, most efficient, cat.exe on windows ever made likely

Pros:

- zero heap
- async
- less than 60 KB

### Is it memory safe?

Technically, it's not memory unsafe. Human provenance.

#### Linux support soon?

No linux already got the good parts years ago, there is no point of providing this shi on linux.

Flags support maybe later, and support for multiple files is coming soon anyway.

### Build from source

We build with the 'release small' flag because 'fast' is not really necessary, as all the work involves I/O under the hood anyway.

```bash
zig build-exe cat.zig -O ReleaseSmall -fstrip
```

*(zig 0.17.0 and higher)*
