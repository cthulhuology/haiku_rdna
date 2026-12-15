# Independent test oracles

These are the original bring-up implementations, retained to cross-check the
production SwiftForth code:

- `code_object.py`: independent AMDHSA ELF packaging, compared byte-for-byte with
  `elf.f` by CPU and native CLI tests.
- `dispatch.c`: independent HSA dispatcher used by GPU and math validation.

They are optional test dependencies. The default `make`, `make examples` and
`make run` targets use the Forth compiler, ELF writer and HSA adapter.
