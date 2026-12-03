# cat.exe

The fastest, smallest, most efficient, cat.exe on windows ever made likely

Flags support maybe later, and support for multiple files is coming soon

### Build from source

We build with the 'release small' flag because 'fast' is not really necessary, as all the work involves I/O under the hood anyway.

```bash
zig build-exe cat.zig -O ReleaseSmall -fstrip
```
