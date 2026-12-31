#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef void (*halny_exit_cb)(int code);

/// Proces był lub jest debugowany, więc iOS pozwala na strony wykonywalne (JIT).
bool halny_is_debugged(void);
/// Debugger jest podłączony w tej chwili.
bool halny_is_traced(void);
bool halny_needs_jit_script(void);
/// Ładuje bibliotekę QEMU i uruchamia ją w osobnym wątku. Wolno wywołać raz na proces.
int halny_qemu_launch(const char *dylib, int argc, const char *const *argv,
                      halny_exit_cb on_exit, char *err, size_t errlen);
int halny_socketpair(int *host, int *guest);
/// Przekierowuje stderr do pliku (komunikaty błędów QEMU).
void halny_redirect_stderr(const char *path);
/// Pamięć używana przez proces, w bajtach.
uint64_t halny_footprint(void);
