# cat.exe

The fastest, smallest, most efficient, cat.exe on windows ever made likely

### Flags support maybe later, and support for multiple files as well

### Build from source

We build with release small as fast is not really necessary as all the work does IO under the hood anyway

```bash
zig build-exe cat.zig -O ReleaseSmall -fstrip
```
