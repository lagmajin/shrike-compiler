// sys_com.h - Phase 4 isolated real-system-API shim (COM init via ole32).
//
// The real Windows SDK header <objbase.h> and the ole32 import library are used
// ONLY by sys_com.c behind this boundary. Shrike imports this tiny, SDK-free C
// ABI and never reparses Windows/COM headers (the heavy-C++ isolation rule).
// Flat int functions, no opaque SDK types on the Shrike-facing surface.
#ifndef SYS_COM_H
#define SYS_COM_H

// CoInitializeEx(NULL, COINIT_MULTITHREADED). Returns 0 when COM is usable
// (S_OK or S_FALSE), or a negative HRESULT on failure.
int sys_com_init(void);

// CoUninitialize() balanced with a successful init. Returns 0.
int sys_com_shutdown(void);

#endif
