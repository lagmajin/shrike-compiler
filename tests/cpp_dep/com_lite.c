// com_lite.c - implementation of the isolated Phase 4 COM-lite C ABI shim.
// Self-contained (mirrors gpu_shim.c / handles.c): the real COM/d3d12/dxgi or
// Vulkan SDK would be included and wrapped ONLY here. This template models the
// COM object/refcount/QueryInterface lifecycle with no external dependencies so
// the Shrike-facing ABI and the zig-cc link path stay buildable in CI.
#include <stdlib.h>

struct ComLiteObject_T {
  int kind;
  int refs;
  int calls;
};
typedef struct ComLiteObject_T *ComLiteObject;

int com_create(int kind, ComLiteObject *out) {
  if (!out) return -1;                 // E_POINTER-ish
  struct ComLiteObject_T *d =
      (struct ComLiteObject_T *)malloc(sizeof(struct ComLiteObject_T));
  if (!d) {
    *out = 0;
    return -3;                        // E_OUTOFMEMORY-ish
  }
  d->kind = kind;
  d->refs = 1;                        // CreateInstance returns one reference
  d->calls = 0;
  *out = d;
  return 0;                           // S_OK
}

int com_addref(ComLiteObject self) {
  if (!self) return -1;
  self->refs++;
  return self->refs;
}

int com_query_interface(ComLiteObject self, int iid, ComLiteObject *out) {
  if (!self || !out) return -1;        // E_POINTER
  // This single-object shim exposes two interface ids.
  if (iid != 0 && iid != 1) {
    *out = 0;
    return -2;                        // E_NOINTERFACE
  }
  // COM QI returns the same object pointer with an added reference.
  self->refs++;
  *out = self;
  return 0;                           // S_OK
}

int com_device_method(ComLiteObject self, int x) {
  if (!self) return -1;
  self->calls++;
  return self->kind * 100 + x + self->calls;
}

int com_release(ComLiteObject self) {
  if (!self) return 0;
  self->refs--;
  if (self->refs <= 0) {
    free(self);
    return 0;                         // final release: object destroyed
  }
  return self->refs;
}
